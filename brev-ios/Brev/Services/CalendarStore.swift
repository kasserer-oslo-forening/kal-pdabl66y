import Foundation

/// Hvor mye av en gjentakende serie en endring eller sletting gjelder.
enum EditScope {
    case this, following, all
}

/// Kalenderdata for månedsvisningen og forslag fra e-post.
@MainActor
final class CalendarStore: ObservableObject {
    @Published private(set) var calendars: [GCalendar] = []
    /// Hendelser per dag (starten av dagen), alle kalendere – filtreres på kalendersett når de vises
    @Published private(set) var byDay: [Date: [CalEvent]] = [:]
    /// Kontoer der Brev må få tilgang til kalenderen (ny Google-innlogging)
    @Published private(set) var needsAccess: Set<UUID> = []
    @Published var error: String?
    @Published private(set) var isLoading = false

    let accounts: AccountStore
    let settings: SettingsStore

    private var allEvents: [String: CalEvent] = [:]
    private var loadedMonths: Set<String> = []
    private var loadingMonths: Set<String> = []
    private var calendarsLoaded = false
    private var lastMonth = CalendarMath.startOfMonth(Date())
    private var masterCache: [String: [String]] = [:]

    init(accounts: AccountStore, settings: SettingsStore) {
        self.accounts = accounts
        self.settings = settings
    }

    var googleAccounts: [Account] { accounts.accounts.filter(\.usesGoogleLogin) }

    func calendar(_ key: String) -> GCalendar? { calendars.first { $0.id == key } }

    var writableCalendars: [GCalendar] { calendars.filter(\.writable) }

    /// Dine egne kalendere: hovedkalenderen i hver av kontoene dine. Kalendere andre har delt med deg
    /// (for eksempel «Leder Foreningen») er ikke dine, selv om du ser dem (Tor 2.12.2026).
    var ownCalendarIDs: Set<String> { Set(calendars.filter(\.primary).map(\.id)) }
    func isOwn(_ calendarKey: String) -> Bool { ownCalendarIDs.contains(calendarKey) }

    var defaultCalendar: GCalendar? {
        if let key = settings.defaultCalendar, let c = calendar(key), c.writable { return c }
        return writableCalendars.first(where: \.primary) ?? writableCalendars.first
    }

    // MARK: Kalendersett

    var activeSet: CalendarSet? {
        settings.calendarSets.first { $0.id == settings.activeCalendarSet }
    }

    var activeSetName: String { activeSet?.name ?? "Alle kalendere" }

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
    private static func ord(_ t: String) -> Set<String> {
        let vanlige: Set<String> = ["møte", "møtet", "invitasjon", "innkalling", "påminnelse"]
        return Set(t.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init)
            .filter { $0.count >= 5 && !vanlige.contains($0) })
    }

    /// Henter måneden forslaget gjelder, og gir tittelen på hendelsen hvis møtet alt står der
    func finnes(_ s: EventSuggestion) async -> String? {
        await ensureLoaded(around: s.start)
        return samme(som: s)?.title
    }

    func events(on day: Date) -> [CalEvent] {
        let list = byDay[CalendarMath.cal.startOfDay(for: day)] ?? []
        guard let set = activeSet else { return list }
        let keys = Set(set.calendarKeys)
        return list.filter { keys.contains($0.calendarKey) }
    }

    func event(_ id: String) -> CalEvent? { allEvents[id] }

    // MARK: Hente

    func loadCalendarsIfNeeded() async {
        if !calendarsLoaded { await loadCalendars() }
    }

    func loadCalendars() async {
        var result: [GCalendar] = []
        for account in googleAccounts {
            do {
                result += try await GoogleCalendarAPI.calendars(for: account.id)
                needsAccess.remove(account.id)
            } catch CalendarAPIError.needsCalendarAccess {
                needsAccess.insert(account.id)
            } catch {
                self.error = MailStore.describe(error)
            }
        }
        calendars = result
        calendarsLoaded = true
    }

    /// Sørger for at måneden før, denne og to fram er hentet.
    func ensureLoaded(around month: Date) async {
        let start = CalendarMath.startOfMonth(month)
        lastMonth = start
        let months = (-1...2).map { CalendarMath.add(.month, $0, to: start) }
        let missing = months.filter {
            let key = CalendarMath.monthKey($0)
            return !loadedMonths.contains(key) && !loadingMonths.contains(key)
        }
        guard let first = missing.min(), let last = missing.max() else { return }
        await loadCalendarsIfNeeded()
        let keys = missing.map(CalendarMath.monthKey)
        keys.forEach { loadingMonths.insert($0) }
        isLoading = true
        defer { isLoading = false }

        let from = first
        let to = CalendarMath.add(.month, 1, to: last)
        let list = calendars
        var failed = false
        await withTaskGroup(of: [CalEvent]?.self) { group in
            for c in list {
                group.addTask { try? await GoogleCalendarAPI.events(in: c, from: from, to: to) }
            }
            for await events in group {
                if let events {
                    for e in events { allEvents[e.id] = e }
                } else {
                    failed = true
                }
            }
        }
        keys.forEach {
            loadingMonths.remove($0)
            if !failed { loadedMonths.insert($0) }
        }
        rebuild()
    }

    /// Hent alt på nytt (dra ned for å oppdatere)
    func reload(around month: Date) async {
        loadedMonths = []
        allEvents = [:]
        masterCache = [:]
        calendarsLoaded = false
        await ensureLoaded(around: month)
    }

    /// Hent på nytt etter endringer i en serie (forekomstene kan ha endret seg)
    private func reloadEvents() async {
        loadedMonths = []
        allEvents = [:]
        masterCache = [:]
        await ensureLoaded(around: lastMonth)
    }

    // MARK: Gjentakelse

    /// Gjentakelsesregelen for serien en hendelse tilhører
    func recurrence(for event: CalEvent) async -> RecurrenceRule? {
        guard let rid = event.recurringEventID, let cal = calendar(event.calendarKey) else { return nil }
        let key = cal.id + "|" + rid
        if let lines = masterCache[key] { return Self.rule(from: lines) }
        guard let master = try? await GoogleCalendarAPI.get(rid, in: cal) else { return nil }
        masterCache[key] = master.recurrence
        return Self.rule(from: master.recurrence)
    }

    private static func rule(from lines: [String]) -> RecurrenceRule? {
        lines.first { $0.uppercased().hasPrefix("RRULE") }.flatMap { RecurrenceRule(rrule: $0) }
    }

    // MARK: Lagre

    /// Lagrer en ny eller endret hendelse. Returnerer hendelsens id, eller nil når serien er hentet på nytt.
    func save(_ draft: EventDraft, in target: GCalendar, scope: EditScope, send: Bool) async throws -> String? {
        let ruleLines = draft.recurrence.map { [$0.rrule(allDay: draft.allDay)] }
        var fields = GoogleCalendarAPI.fields(for: draft, start: draft.start, end: draft.end)

        // Ny hendelse
        guard let existing = draft.existing else {
            if let ruleLines { fields["recurrence"] = ruleLines }
            let created = try await GoogleCalendarAPI.create(fields, in: target, send: send)
            if ruleLines != nil { await reloadEvents(); return nil }
            allEvents[created.id] = created
            rebuild()
            return created.id
        }
        guard let source = calendar(existing.calendarKey) else { throw CalendarAPIError.server("fant ikke kalenderen") }

        // Enkelt hendelse (ikke del av en serie)
        guard let rid = existing.recurringEventID else {
            if let ruleLines { fields["recurrence"] = ruleLines }
            var cal = source
            if source.id != target.id {
                if source.accountID == target.accountID {
                    _ = try await GoogleCalendarAPI.move(existing.eventID, from: source, to: target, send: false)
                    cal = target
                } else {
                    let created = try await GoogleCalendarAPI.create(fields, in: target, send: send)
                    try await GoogleCalendarAPI.delete(existing.eventID, in: source, send: false)
                    allEvents[existing.id] = nil
                    allEvents[created.id] = created
                    rebuild()
                    return created.id
                }
            }
            let updated = try await GoogleCalendarAPI.patch(existing.eventID, in: cal, fields: fields, send: send)
            allEvents[existing.id] = nil
            if ruleLines != nil { await reloadEvents(); return nil }
            allEvents[updated.id] = updated
            rebuild()
            return updated.id
        }

        // Del av en serie
        switch scope {
        case .this:
            let updated = try await GoogleCalendarAPI.patch(existing.eventID, in: source, fields: fields, send: send)
            allEvents[existing.id] = nil
            allEvents[updated.id] = updated
            rebuild()
            return updated.id

        case .all, .following:
            let master = try await GoogleCalendarAPI.get(rid, in: source)
            let isFirst = abs(existing.start.timeIntervalSince(master.event.start)) < 60
            if scope == .all || isFirst {
                var cal = source
                if source.id != target.id && source.accountID == target.accountID {
                    _ = try await GoogleCalendarAPI.move(rid, from: source, to: target, send: false)
                    cal = target
                }
                // Flytt hele serien like mye som denne forekomsten ble flyttet
                let delta = draft.start.timeIntervalSince(existing.start)
                let newStart = master.event.start.addingTimeInterval(delta)
                let newEnd = newStart.addingTimeInterval(draft.end.timeIntervalSince(draft.start))
                var seriesFields = GoogleCalendarAPI.fields(for: draft, start: newStart, end: newEnd)
                seriesFields["recurrence"] = ruleLines ?? master.recurrence
                _ = try await GoogleCalendarAPI.patch(rid, in: cal, fields: seriesFields, send: send)
            } else {
                // Avslutt den gamle serien rett før denne forekomsten …
                guard var old = Self.rule(from: master.recurrence) else {
                    throw CalendarAPIError.server("fant ikke gjentakelsen")
                }
                let hadCount = old.count != nil
                old.count = nil
                old.until = existing.allDay
                    ? CalendarMath.add(.day, -1, to: CalendarMath.cal.startOfDay(for: existing.start))
                    : existing.start.addingTimeInterval(-1)
                let otherLines = master.recurrence.filter { !$0.uppercased().hasPrefix("RRULE") }
                _ = try await GoogleCalendarAPI.patch(rid, in: source,
                                                      fields: ["recurrence": [old.rrule(allDay: existing.allDay)] + otherLines],
                                                      send: send)
                // … og start en ny serie herfra med endringene
                var newRule = draft.recurrence ?? Self.rule(from: master.recurrence)
                if hadCount && draft.recurrence == nil { newRule?.count = nil }
                if let newRule { fields["recurrence"] = [newRule.rrule(allDay: draft.allDay)] }
                _ = try await GoogleCalendarAPI.create(fields, in: target, send: send)
            }
            await reloadEvents()
            return nil
        }
    }

    // MARK: Slette

    func delete(_ event: CalEvent, scope: EditScope, send: Bool) async throws {
        guard let source = calendar(event.calendarKey) else { throw CalendarAPIError.server("fant ikke kalenderen") }
        guard let rid = event.recurringEventID, scope != .this else {
            try await GoogleCalendarAPI.delete(event.eventID, in: source, send: send)
            allEvents[event.id] = nil
            rebuild()
            return
        }
        let master = try await GoogleCalendarAPI.get(rid, in: source)
        let isFirst = abs(event.start.timeIntervalSince(master.event.start)) < 60
        if scope == .all || isFirst {
            try await GoogleCalendarAPI.delete(rid, in: source, send: send)
        } else {
            guard var rule = Self.rule(from: master.recurrence) else { throw CalendarAPIError.server("fant ikke gjentakelsen") }
            rule.count = nil
            rule.until = event.allDay
                ? CalendarMath.add(.day, -1, to: CalendarMath.cal.startOfDay(for: event.start))
                : event.start.addingTimeInterval(-1)
            let otherLines = master.recurrence.filter { !$0.uppercased().hasPrefix("RRULE") }
            _ = try await GoogleCalendarAPI.patch(rid, in: source,
                                                  fields: ["recurrence": [rule.rrule(allDay: event.allDay)] + otherLines],
                                                  send: send)
        }
        await reloadEvents()
    }

    /// Ny Google-innlogging som også gir tilgang til kalenderen
    func grantAccess(_ account: Account) async {
        do {
            let result = try await GoogleAuth.signIn(hint: account.email)
            Keychain.setPassword(result.refreshToken, for: account.id)
            await GoogleAuth.shared.remember(result, for: account.id)
            needsAccess.remove(account.id)
            loadedMonths = []
            await loadCalendars()
        } catch GoogleAuthError.cancelled {
        } catch {
            self.error = MailStore.describe(error)
        }
    }

    // MARK: Indeks per dag

    private func rebuild() {
        let cal = CalendarMath.cal
        var map: [Date: [CalEvent]] = [:]
        for event in allEvents.values {
            let firstDay = cal.startOfDay(for: event.start)
            let endDay = cal.startOfDay(for: event.end)
            var lastDay = (event.allDay || event.end == endDay) ? CalendarMath.add(.day, -1, to: endDay) : endDay
            if lastDay < firstDay { lastDay = firstDay }
            var day = firstDay
            var count = 0
            while day <= lastDay && count < 62 {
                map[day, default: []].append(event)
                day = CalendarMath.add(.day, 1, to: day)
                count += 1
            }
        }
        for key in map.keys {
            map[key]?.sort { ($0.allDay ? 0 : 1, $0.start) < ($1.allDay ? 0 : 1, $1.start) }
        }
        byDay = map
        if settings.eventAlerts { Task { await scheduleAlerts() } }
    }

    /// Planlegger kalendervarsler for kalenderne i settet som vises
    func scheduleAlerts() async {
        let visible = activeSet.map { Set($0.calendarKeys) }
        let events = allEvents.values.filter { visible?.contains($0.calendarKey) ?? true }
        await NotificationManager.shared.scheduleEventAlerts(Array(events),
                                                             minutesBefore: settings.eventAlertMinutes,
                                                             enabled: settings.eventAlerts)
    }

    // MARK: Invitasjoner

    enum InvitationResult {
        case added(String)          // lagt i kalenderen (navn)
        case alreadyThere(String)   // fantes fra før (f.eks. lagt inn av Google selv)
        case removed(String)
        case nothing
    }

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
        let created = try await GoogleCalendarAPI.create(fields, in: target, send: false)
        allEvents[created.id] = created
        rebuild()
        UserDefaults.standard.set(target.id + "||" + created.eventID, forKey: key)
        return .added(target.name)
    }
}
