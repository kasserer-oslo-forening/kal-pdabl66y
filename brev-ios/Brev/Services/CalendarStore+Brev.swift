import Foundation

/// Brevs egne kalenderfunksjoner oppå den felles kalenderen i felles/Kalender (3.12.2026):
/// egne kalendere, kalenderforslag fra e-post og invitasjoner.
extension CalendarStore {
    /// Dine egne kalendere: hovedkalenderen i hver av kontoene dine. Kalendere andre har delt med deg
    /// (for eksempel «Leder Foreningen») er ikke dine, selv om du ser dem (Tor 2.12.2026).
    var ownCalendarIDs: Set<String> { Set(calendars.filter(\.primary).map(\.id)) }
    func isOwn(_ calendarKey: String) -> Bool { ownCalendarIDs.contains(calendarKey) }


    /// Kalenderen de neste fire månedene som korte linjer til Claude («2026-12-10 17:30 SV FSmøte»)
    func utdrag() -> [String] {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm"
        let nå = CalendarMath.cal.startOfDay(for: Date())
        let slutt = CalendarMath.add(.month, 4, to: nå)
        return byDay.filter { $0.key >= nå && $0.key < slutt }
            .flatMap(\.value)
            .filter { isOwn($0.calendarKey) }
            .sorted { $0.start < $1.start }
            .map { e in
                let s = f.string(from: e.start)
                return (e.allDay ? String(s.prefix(10)) + " hele dagen" : s) + " " + e.title
            }
    }

    /// Hendelsen i kalenderen som er det samme som forslaget: samme dag og under en halvtime fra
    /// hverandre, eller samme eller lignende navn (Tor 3.12.2026)
    func samme(som s: EventSuggestion) -> CalEvent? {
        let dag = events(on: s.start).filter { isOwn($0.calendarKey) }
        if let navn = s.iKalenderen?.lowercased(), let e = dag.first(where: { $0.title.lowercased() == navn }) { return e }
        let ord = Self.ord(s.title)
        return dag.first { e in
            (!s.allDay && !e.allDay && abs(e.start.timeIntervalSince(s.start)) < 30 * 60)
                || e.title.lowercased() == s.title.lowercased()
                || !ord.isDisjoint(with: Self.ord(e.title))
        }
    }

    /// Ord som sier noe (minst 5 bokstaver, ikke «møte» o.l.)
    fileprivate static func ord(_ t: String) -> Set<String> {
        let vanlige: Set<String> = ["møte", "møtet", "invitasjon", "innkalling", "påminnelse"]
        return Set(t.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init)
            .filter { $0.count >= 5 && !vanlige.contains($0) })
    }

    /// Henter måneden forslaget gjelder, og gir tittelen på hendelsen hvis møtet alt står der
    func finnes(_ s: EventSuggestion) async -> String? {
        await ensureLoaded(around: s.start)
        return samme(som: s)?.title
    }

    // MARK: Invitasjoner

    enum InvitationResult {
        case added(String)          // lagt i kalenderen (navn)
        case alreadyThere(String)   // fantes fra før (f.eks. lagt inn av Google selv)
        case removed(String)
        case nothing
    }

    /// Henter kalenderen på nytt før Brev sier «nytt» eller legger noe inn, så møter du har lagt inn
    /// et annet sted (en annen e-post, Almanakk, Google) synes og ikke blir lagt inn dobbelt (Tor 4.12.2026).
    /// Høyst én gang per 20 sekunder.
    func oppdaterFersk(around dato: Date) async {
        if Date().timeIntervalSince(Self.sistFersk) > 20 {
            Self.sistFersk = Date()
            await reloadEvents()
        }
        await ensureLoaded(around: dato)
    }
    private static var sistFersk = Date.distantPast

    /// Ja/Kanskje: legg møtet i standardkalenderen (én gang). Nei: ta bort det Brev la inn.
    func applyInvitation(_ inv: Invitation, response: Invitation.Response, sourceItemID: String,
                         accountID: UUID, attendee: String) async throws -> InvitationResult {
        let key = "brev.rsvp.event." + (inv.uid ?? inv.title + "\(inv.start.timeIntervalSince1970)")
        let stored = UserDefaults.standard.string(forKey: key)

        if response == .declined {
            guard let stored else { return .nothing }
            let parts = stored.components(separatedBy: "||")
            guard parts.count == 2, let target = calendar(parts[0]) else { return .nothing }
            try? await GoogleCalendarAPI.delete(parts[1], in: target, send: false)
            UserDefaults.standard.removeObject(forKey: key)
            await reloadEvents()
            return .removed(target.name)
        }

        if let stored, let target = calendar(stored.components(separatedBy: "||").first ?? ""), isOwn(target.id) {
            return .alreadyThere(target.name)
        }
        await loadCalendarsIfNeeded()
        Self.sistFersk = .distantPast
        await oppdaterFersk(around: inv.start)
        // Står møtet der allerede (samme start og tittel)? Gmail legger ofte invitasjoner inn selv.
        // Bare i dine egne kalendere – ikke i kalendere andre har delt med deg
        if let existing = allEvents.values.first(where: {
            isOwn($0.calendarKey)
                && abs($0.start.timeIntervalSince(inv.start)) < 60
                && $0.title.trimmingCharacters(in: .whitespaces).lowercased() == inv.title.trimmingCharacters(in: .whitespaces).lowercased()
        }) {
            return .alreadyThere(calendar(existing.calendarKey)?.name ?? "kalenderen")
        }
        // Samme kalender som invitasjonen kom til (Tor 30.11): kalenderen med invitert adresse som id
        // (Googles hovedkalender heter det samme som e-postadressen), ellers hovedkalenderen til
        // kontoen e-posten kom til, og først til sist standardkalenderen.
        let address = attendee.lowercased()
        let target = writableCalendars.first { isOwn($0.id) && $0.calendarID.lowercased() == address }
            ?? writableCalendars.first { $0.accountID == accountID && $0.primary }
            ?? writableCalendars.first { $0.accountID == accountID }
            ?? defaultCalendar
        guard let target else { throw CalendarAPIError.server("ingen kalender å legge møtet i") }
        let end = inv.allDay ? max(inv.start, inv.end.addingTimeInterval(-86400)) : inv.end
        let draft = EventDraft(title: inv.title, start: inv.start, end: end, allDay: inv.allDay,
                               location: inv.location ?? "", notes: inv.notes ?? "", sourceItemID: sourceItemID)
        let fields = GoogleCalendarAPI.fields(for: draft, start: draft.start, end: draft.end)
        let created: CalEvent
        do {
            created = try await GoogleCalendarAPI.create(fields, in: target, send: false)
        } catch let feil as URLError where [.networkConnectionLost, .timedOut, .notConnectedToInternet].contains(feil.code) {
            // Forbindelsen brøt (Tor 4.12.2026): kom møtet inn likevel? Ellers prøv én gang til.
            try? await Task.sleep(for: .seconds(1.5))
            await reloadEvents()
            if let kom = allEvents.values.first(where: {
                $0.calendarKey == target.id && abs($0.start.timeIntervalSince(inv.start)) < 60
                    && $0.title.trimmingCharacters(in: .whitespaces).lowercased() == inv.title.trimmingCharacters(in: .whitespaces).lowercased()
            }) {
                created = kom
            } else {
                created = try await GoogleCalendarAPI.create(fields, in: target, send: false)
            }
        }
        allEvents[created.id] = created
        rebuild()
        UserDefaults.standard.set(target.id + "||" + created.eventID, forKey: key)
        return .added(target.name)
    }
}
