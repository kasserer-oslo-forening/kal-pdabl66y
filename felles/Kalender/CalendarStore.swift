// FELLES KALENDER (felles/Kalender, fra 3.12.2026) – se felles/README.md.
// Appens kroker (navn, feiltekst, widget) ligger i <app>/Services/KalenderApp.swift.
import Foundation
import Combine
import Network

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
    /// Sist skjulte hendelse – viser angre-boblen (Skjul.swift, 3.12.2026)
    @Published var sistSkjult: SkjultHendelse?

    let accounts: AccountStore
    let settings: SettingsStore

    /// Ikke private: appenes egne utvidelser (f.eks. Brevs invitasjoner) bruker dem
    var allEvents: [String: CalEvent] = [:]
    private var loadedMonths: Set<String> = []
    private var loadingMonths: Set<String> = []
    private var calendarsLoaded = false
    private var lastMonth = CalendarMath.startOfMonth(Date())
    private var masterCache: [String: [String]] = [:]

    private var bag = Set<AnyCancellable>()

    init(accounts: AccountStore, settings: SettingsStore) {
        self.accounts = accounts
        self.settings = settings
        // Visningen tegnes på nytt når innstillingene endres (f.eks. skjul bursdager)
        settings.objectWillChange
            .sink { [weak self] _ in
                self?.objectWillChange.send()
                KalenderApp.oppdatert()
            }
            .store(in: &bag)
        KalenderApp.koble(self)
        // Vis det som sist ble hentet med en gang, også uten nett (fra 30.11.2026)
        if let c = Self.lesCache() {
            calendars = c.calendars
            for e in c.events { allEvents[e.id] = e }
            rebuild()
        }
        if !ko.isEmpty { startNettvakt() }
    }

    // MARK: Kø uten nett (01.12.2026)
    // Nye, endrede og slettede hendelser uten nett vises med en gang og legges i en kø på telefonen
    // (`almanakk-ko.json`). Køen sendes til Google når nettet er tilbake, når appen åpnes og ved oppdatering.

    struct KoOp: Codable, Identifiable {
        var id = UUID()
        var slett = false
        var title = "", start = Date(), end = Date(), allDay = false, location = "", notes = ""
        var existing: CalEvent?
        var recurrence: RecurrenceRule?
        var attendees: [Attendee] = []
        var alertMinutes: Int?
        var targetKey = ""
        var scope = "this"
        var send = false
        var tempId: String?
        var event: CalEvent?
        var vedlegg: [Vedlegg]?

        var draft: EventDraft {
            var d = EventDraft(title: title, start: start, end: end, allDay: allDay, location: location, notes: notes,
                               existing: existing, recurrence: recurrence, attendees: attendees, alertMinutes: alertMinutes)
            d.sourceItemID = nil
            d.vedlegg = vedlegg
            return d
        }
        var editScope: EditScope { scope == "all" ? .all : scope == "following" ? .following : .this }
        static func navn(_ s: EditScope) -> String { switch s { case .all: "all"; case .following: "following"; case .this: "this" } }
    }

    @Published private(set) var ko: [KoOp] = CalendarStore.lesKo()
    private var sender = false
    private var nett: NWPathMonitor?

    nonisolated private static var koURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("almanakk-ko.json")   // navnet beholdes (ligger i hver apps egen mappe)
    }
    nonisolated private static func lesKo() -> [KoOp] {
        guard let d = try? Data(contentsOf: koURL) else { return [] }
        return (try? JSONDecoder().decode([KoOp].self, from: d)) ?? []
    }
    private func lagreKo() {
        if let d = try? JSONEncoder().encode(ko) { try? d.write(to: Self.koURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]) }
    }

    private static func erNettfeil(_ e: Error) -> Bool {
        if e is URLError { return true }
        let n = e as NSError
        return n.domain == NSURLErrorDomain
    }

    /// Lagrer en hendelse. Uten nett legges den i køen og vises med en gang.
    func save(_ draft: EventDraft, in target: GCalendar, scope: EditScope, send: Bool) async throws -> String? {
        await sendKo()
        do {
            guard ko.isEmpty else { throw URLError(.notConnectedToInternet) }   // eldre endringer må først
            return try await saveNett(draft, in: target, scope: scope, send: send)
        } catch let error where Self.erNettfeil(error) {
            let id = leggIKo(draft, in: target, scope: scope, send: send)
            startNettvakt()
            return id
        }
    }

    /// Lagrer uten å vente (Tor 2.12.2026): endringen vises med en gang, skjemaet kan lukkes,
    /// og den sendes til Google i bakgrunnen gjennom køen (som tåler at appen lukkes og at nettet er borte).
    /// Feiler Google, vises det som feilmelding (`error`).
    @discardableResult
    func lagreIBakgrunnen(_ draft: EventDraft, in target: GCalendar, scope: EditScope, send: Bool) -> String {
        let id = leggIKo(draft, in: target, scope: scope, send: send)
        Task {
            await sendKo()
            if !ko.isEmpty { startNettvakt() }
        }
        return id
    }

    /// Legger endringen i køen og viser den med en gang
    private func leggIKo(_ draft: EventDraft, in target: GCalendar, scope: EditScope, send: Bool) -> String {
        var op = KoOp(title: draft.title, start: draft.start, end: draft.end, allDay: draft.allDay, location: draft.location,
                      notes: draft.notes, existing: draft.existing, recurrence: draft.recurrence, attendees: draft.attendees,
                      alertMinutes: draft.alertMinutes, targetKey: target.id, scope: KoOp.navn(scope), send: send)
        op.vedlegg = draft.vedlegg
        let id = draft.existing?.id ?? "lokal-" + op.id.uuidString
        if draft.existing == nil { op.tempId = id }
        var vist = CalEvent(id: id, calendarKey: target.id, eventID: draft.existing?.eventID ?? id, title: draft.title,
                            start: draft.start, end: draft.allDay ? CalendarMath.add(.day, 1, to: CalendarMath.cal.startOfDay(for: draft.end)) : draft.end,
                            allDay: draft.allDay, location: draft.location.isEmpty ? nil : draft.location,
                            notes: draft.notes.isEmpty ? nil : draft.notes, recurringEventID: draft.existing?.recurringEventID,
                            attendees: draft.attendees, alertMinutes: draft.alertMinutes,
                            videoURL: CalEvent.videoLenke([draft.location, draft.notes]))
        vist.vedlegg = draft.vedlegg ?? draft.existing?.vedlegg
        // Flyttet til en annen kalender: den gamle forsvinner med en gang
        if let gammel = draft.existing, gammel.calendarKey != target.id { allEvents[gammel.id] = nil }
        allEvents[id] = vist
        ko.append(op); lagreKo(); rebuild()
        return id
    }

    /// Sletter en hendelse. Uten nett forsvinner den med en gang og slettes hos Google når nettet er tilbake.
    func delete(_ event: CalEvent, scope: EditScope, send: Bool) async throws {
        await sendKo()
        if event.id.hasPrefix("lokal-") {
            // Laget uten nett og aldri sendt: fjern den fra køen
            ko.removeAll { $0.tempId == event.id }; lagreKo()
            allEvents[event.id] = nil; rebuild(); return
        }
        do {
            guard ko.isEmpty else { throw URLError(.notConnectedToInternet) }
            try await deleteNett(event, scope: scope, send: send)
        } catch let error where Self.erNettfeil(error) {
            ko.append(KoOp(slett: true, scope: KoOp.navn(scope), send: send, event: event)); lagreKo()
            allEvents[event.id] = nil; rebuild(); startNettvakt()
        }
    }

    /// Sletter uten å vente (Tor 4.12.2026, samme som «Lagre» 2.12): hendelsen forsvinner og kortet kan lukkes
    /// med en gang, og slettingen sendes til Google i bakgrunnen gjennom køen (tåler at nettet er borte).
    /// Feiler Google, vises det som feilmelding og hendelsen hentes tilbake.
    func slettIBakgrunnen(_ event: CalEvent, scope: EditScope, send: Bool) {
        if event.id.hasPrefix("lokal-") {
            ko.removeAll { $0.tempId == event.id }; lagreKo()
            allEvents[event.id] = nil; rebuild(); return
        }
        ko.append(KoOp(slett: true, scope: KoOp.navn(scope), send: send, event: event)); lagreKo()
        allEvents[event.id] = nil
        // Serier: fjern også de andre forekomstene som blir borte, så kalenderen ser riktig ut med en gang
        if let rid = event.recurringEventID, scope != .this {
            for (id, e) in allEvents where e.recurringEventID == rid && (scope == .all || e.start >= event.start) {
                allEvents[id] = nil
            }
        }
        rebuild()
        Task {
            await sendKo()
            if !ko.isEmpty { startNettvakt() }
        }
    }

    /// Sender køen i rekkefølge. Stopper ved nettfeil; andre feil hoppes over (vises som feilmelding).
    func sendKo() async {
        guard !sender, !ko.isEmpty else { return }
        sender = true
        defer { sender = false }
        while let op = ko.first {
            do {
                if op.slett, let e = op.event {
                    try await deleteNett(e, scope: op.editScope, send: op.send)
                } else if let target = calendar(op.targetKey) {
                    if let t = op.tempId { allEvents[t] = nil }
                    _ = try await saveNett(op.draft, in: target, scope: op.editScope, send: op.send)
                }
                ko.removeAll { $0.id == op.id }; lagreKo()
            } catch let error where Self.erNettfeil(error) {
                return
            } catch {
                ko.removeAll { $0.id == op.id }; lagreKo()
                self.error = "En endring i kalenderen kunne ikke lagres: " + KalenderApp.beskriv(error)
                // Det som ble vist med en gang, stemmer ikke: hent fra Google på nytt
                if let t = op.tempId { allEvents[t] = nil; rebuild() }
                await reloadEvents()
            }
        }
        rebuild()
    }

    private func startNettvakt() {
        guard nett == nil else { return }
        let m = NWPathMonitor()
        m.pathUpdateHandler = { [weak self] p in
            guard p.status == .satisfied else { return }
            Task { @MainActor in await self?.sendKo() }
        }
        m.start(queue: DispatchQueue(label: "almanakk.nett"))
        nett = m
    }

    // MARK: Hurtigbuffer på disk

    private struct Cache: Codable, Sendable { var calendars: [GCalendar]; var events: [CalEvent]; var saved: Date }

    nonisolated private static var cacheURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("almanakk-cache.json")   // navnet beholdes (ligger i hver apps egen mappe)
    }

    nonisolated private static func lesCache() -> Cache? {
        guard let d = try? Data(contentsOf: cacheURL) else { return nil }
        return try? JSONDecoder().decode(Cache.self, from: d)
    }

    /// Hendelser som er endret uten nett og ikke må overskrives når kalenderen hentes på nytt
    private var ventendeIds: Set<String> { Set(ko.compactMap { $0.slett ? nil : ($0.existing?.id ?? $0.tempId) }) }

    private var lagreOppgave: Task<Void, Never>?
    private func lagreCache() {
        lagreOppgave?.cancel()
        let c = Cache(calendars: calendars, events: Array(allEvents.values), saved: Date())
        lagreOppgave = Task.detached(priority: .utility) {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, let d = try? JSONEncoder().encode(c) else { return }
            try? d.write(to: Self.cacheURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }

    var googleAccounts: [Account] { accounts.accounts.filter(\.usesGoogleLogin) }

    func calendar(_ key: String) -> GCalendar? { calendars.first { $0.id == key } }

    var writableCalendars: [GCalendar] { calendars.filter(\.writable) }

    var defaultCalendar: GCalendar? {
        if let key = settings.defaultCalendar, let c = calendar(key), c.writable { return c }
        return writableCalendars.first(where: \.primary) ?? writableCalendars.first
    }

    // MARK: Kalendersett

    var activeSet: CalendarSet? {
        settings.calendarSets.first { $0.id == settings.activeCalendarSet }
    }

    var activeSetName: String { activeSet?.name ?? "Alle kalendere" }

    func events(on day: Date) -> [CalEvent] {
        (byDay[CalendarMath.cal.startOfDay(for: day)] ?? []).filter(isVisible)
    }

    /// Om en hendelse vises: kalendersettet og «Skjul bursdager» gjelder
    func isVisible(_ event: CalEvent) -> Bool {
        if settings.hideBirthdays && event.isBirthday { return false }
        if erSkjult(event) { return false }
        guard let set = activeSet else { return true }
        return set.calendarKeys.contains(event.calendarKey)
    }

    // MARK: Søk

    /// Treff blant hendelsene som allerede er hentet (vises med en gang mens du skriver)
    func localMatches(_ text: String) -> [CalEvent] {
        let words = Self.words(text)
        guard !words.isEmpty else { return [] }
        return allEvents.values.filter { isVisible($0) && Self.matches($0, words) }
    }

    /// Søker hos Google i alle kalenderne som vises: fem år tilbake og to år fram.
    /// Treffene legges i hurtiglageret, så hendelseskortet kan åpne dem.
    func search(_ text: String) async throws -> [CalEvent] {
        let words = Self.words(text)
        guard !words.isEmpty else { return [] }
        await loadCalendarsIfNeeded()
        let now = Date()
        let past = CalendarMath.add(.year, -5, to: now)
        let future = CalendarMath.add(.year, 2, to: now)
        let list = calendars.filter { cal in activeSet.map { $0.calendarKeys.contains(cal.id) } ?? true }
        var found: [CalEvent] = []
        var failures = 0
        await withTaskGroup(of: [CalEvent]?.self) { group in
            for c in list {
                group.addTask {
                    // Fram i tid og bakover hver for seg, så en ukentlig serie ikke fyller opp alle plassene
                    async let ahead = GoogleCalendarAPI.search(text, in: c, from: now, to: future, limit: 250)
                    async let behind = GoogleCalendarAPI.search(text, in: c, from: past, to: now, limit: 2500)
                    guard let a = try? await ahead, let b = try? await behind else { return nil }
                    return a + b.suffix(250)
                }
            }
            for await events in group {
                if let events { found += events } else { failures += 1 }
            }
        }
        if failures > 0 && failures == list.count { throw CalendarAPIError.server("søket feilet") }
        // Google søker også i deltakere; behold bare treff der alle ordene finnes et sted
        let hits = found.filter { isVisible($0) && Self.matches($0, words, includeAttendees: true) }
        var added = false
        for e in hits where allEvents[e.id] == nil {
            allEvents[e.id] = e
            added = true
        }
        if added { rebuild() }
        return hits
    }

    private static func words(_ text: String) -> [String] {
        text.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    private static func matches(_ e: CalEvent, _ words: [String], includeAttendees: Bool = false) -> Bool {
        var fields = [e.title, e.location ?? "", e.notes ?? ""]
        if includeAttendees { fields += e.attendees.flatMap { [$0.email, $0.name ?? ""] } }
        let haystack = fields.joined(separator: " ")
        return words.allSatisfy { haystack.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }

    func event(_ id: String) -> CalEvent? { allEvents[id] }

    /// Forrige og neste hendelse i tid, blant det som vises (kalendersett og bursdagsvalg gjelder)
    func neighbors(of event: CalEvent) -> (previous: CalEvent?, next: CalEvent?) {
        var seen = Set<String>()
        var list: [CalEvent] = []
        for day in byDay.keys {
            for e in events(on: day) where seen.insert(e.id).inserted { list.append(e) }
        }
        list.sort { ($0.start, $0.allDay ? 0 : 1, $0.title) < ($1.start, $1.allDay ? 0 : 1, $1.title) }
        guard let i = list.firstIndex(where: { $0.id == event.id }) else { return (nil, nil) }
        return (i > 0 ? list[i - 1] : nil, i + 1 < list.count ? list[i + 1] : nil)
    }

    // MARK: Hente

    func loadCalendarsIfNeeded() async {
        if !calendarsLoaded { await loadCalendars() }
    }

    func loadCalendars() async {
        var result: [GCalendar] = []
        var allOK = true
        for account in googleAccounts {
            do {
                result += try await GoogleCalendarAPI.calendars(for: account.id)
                needsAccess.remove(account.id)
            } catch CalendarAPIError.needsCalendarAccess {
                needsAccess.insert(account.id)
            } catch {
                // Uten nett: behold kalenderne vi hadde for denne kontoen
                result += calendars.filter { $0.accountID == account.id }
                allOK = false
                if !(error is URLError) { self.error = KalenderApp.beskriv(error) }
            }
        }
        calendars = result
        calendarsLoaded = allOK
        if allOK {
            // Hendelser fra kalendere som ikke finnes lenger (konto fjernet), fjernes fra hurtigbufferen
            let keys = Set(result.map(\.id))
            allEvents = allEvents.filter { keys.contains($0.value.calendarKey) }
        }
    }

    /// Sørger for at måneden før, denne og to fram er hentet.
    func ensureLoaded(around month: Date) async {
        if !ko.isEmpty { await sendKo() }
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
        await withTaskGroup(of: (String, [CalEvent]?).self) { group in
            for c in list {
                group.addTask { (c.id, try? await GoogleCalendarAPI.events(in: c, from: from, to: to)) }
            }
            for await (key, events) in group {
                if let events {
                    // Erstatt det som lå lagret for denne kalenderen i perioden (fjerner slettede hendelser)
                    allEvents = allEvents.filter { $0.value.calendarKey != key || $0.value.end <= from || $0.value.start >= to || $0.key.hasPrefix("lokal-") || ventendeIds.contains($0.key) }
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
        // Det som vises, blir stående til det nye er hentet (og hvis det er uten nett)
        loadedMonths = []
        masterCache = [:]
        calendarsLoaded = false
        await ensureLoaded(around: month)
    }

    /// Hent på nytt etter endringer i en serie (forekomstene kan ha endret seg)
    func reloadEvents() async {
        loadedMonths = []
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
    private func saveNett(_ draft: EventDraft, in target: GCalendar, scope: EditScope, send: Bool) async throws -> String? {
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

    private func deleteNett(_ event: CalEvent, scope: EditScope, send: Bool) async throws {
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
            self.error = KalenderApp.beskriv(error)
        }
    }

    // MARK: Indeks per dag

    func rebuild() {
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
        lagreCache()
        KalenderApp.oppdatert()
        if settings.eventAlerts { Task { await scheduleAlerts() } }
    }

    /// Planlegger kalendervarsler for kalenderne i settet som vises
    func scheduleAlerts() async {
        let visible = activeSet.map { Set($0.calendarKeys) }
        let events = allEvents.values.filter { (visible?.contains($0.calendarKey) ?? true) && !erSkjult($0) }
        await NotificationManager.shared.scheduleEventAlerts(Array(events),
                                                             minutesBefore: settings.eventAlertMinutes,
                                                             enabled: settings.eventAlerts)
    }
}
