import Foundation
import SwiftUI
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif
import WidgetKit
import UserNotifications

// MARK: - Modeller (samme kolonner som i Supabase)

/// Haptikk på iPhone, styreflaten på Mac. Delt mellom iPhone- og Mac-appen.
enum Haptikk {
    static func valg() {
        #if os(iOS)
        UISelectionFeedbackGenerator().selectionChanged()
        #else
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        #endif
    }
    static func suksess() {
        #if os(iOS)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        #else
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        #endif
    }
}

struct Src: Codable, Hashable {
    var k: String?; var at: String?; var who: String?; var q: String?; var t: String?; var url: String?
}
struct Doc: Codable, Hashable { var t: String?; var url: String? }

/// Mini-ukekalender som kontekst for et forslag (kolonnen tasks.weeks).
struct WeekItem: Codable, Hashable { var t: String; var k: String? }
struct WeekDay: Codable, Hashable { var d: String; var mark: Bool?; var items: [WeekItem]? }
struct WeekProp: Codable, Hashable { var title: String?; var note: String?; var days: [WeekDay]? }

struct TaskRow: Codable, Identifiable, Hashable {
    var id: String
    var t: String
    var w: String?
    var p: String?
    var c: String?
    var m: Int?
    var i: Int?
    var d: String?
    var s: String?
    var e: Int?
    var mt: String?
    var after: String?
    var docs: [Doc]?
    var src: [Src]?
    var done: Bool?
    var done_at: String?
    var dropped: Bool?
    var snooze: String?
    var star: Int?
    var deleg: String?
    var log: [String]?
    var next: String?
    var needs_triage: Bool?
    var sorteres: Bool?      // venter på sorteringsrunden (Tor 3.12.2026)
    var reminder_id: String?
    var created_at: String?
    var weeks: [WeekProp]?
    var kl: String?          // "HH:MM": vises ikke før dette klokkeslettet den dagen den skal gjøres
    var origin: String?
    var imp: Int?            // Tors viktighet 1–5 (5 viktigst). nil = standard for kilden
    var frist: String?       // ekte frist (ikke planlagt dag)
    var score_juster: [String: Double]?   // Tors justering av scoredelene: 1, 0.5 eller 0
    var hast: Int?           // Claudes vurdering av hast 0–20
    var sted: Sted?          // steds-påminnelse: varsler i Påminnelser når Tor kommer fram (Tor 1.12.2026)
}
struct Sted: Codable, Hashable { var navn: String?; var lat: Double; var lon: Double; var radius: Double? }
struct WaitRow: Codable, Identifiable { var id: String; var log: [String]? }
struct Win: Codable, Identifiable { var id: String; var d: String; var pts: Int? }
struct Meeting: Codable, Identifiable { var id: String; var d: String; var time: String?; var end: String?; var brief: Bool? }
struct Project: Codable { var k: String; var n: String }

struct ChoreEntry: Codable, Identifiable, Hashable {
    var id: String
    var chore: String
    var at: String
    var task_id: String?
    var log_day: String
    var run: String? = nil      // runde i en kjede (oppvask, klesvask, søppel)
    var kind: String? = nil     // done, clean (var allerede ren), elisabeth, na (ikke aktuelt), bonus
    var pts: Int? = nil
    var label: String? = nil
}

struct UndoItem: Identifiable {
    let id = UUID()
    let text: String
    let prev: TaskRow?
    var choreId: String? = nil
    /// Bonuspoeng fra spillet (gull, kombo) som skal fjernes hvis Tor angrer.
    var bonusWin: String? = nil
    /// Egen angre-handling for ting som ikke bare er en endret oppgave (for eksempel en ny oppgave).
    var action: (@MainActor () async -> Void)? = nil
}

// MARK: - Datoer (som "YYYY-MM-DD", lokal tid)

enum Day {
    private static let f: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
    static func iso(_ d: Date) -> String { f.string(from: d) }
    // Hurtigminne (Tor 4.12.2026: lista hang ved rulling). Sorteringen spør om «i dag» og tolker de samme
    // datoene titusener av ganger per opptegning; DateFormatter er treg, så svarene gjenbrukes.
    private static let las = NSLock()
    private static var tolket: [String: Date] = [:]
    private static var idag: (dag: String, til: Date)?

    static func parse(_ s: String) -> Date {
        let k = String(s.prefix(10))
        las.lock(); defer { las.unlock() }
        if let d = tolket[k] { return d }
        guard let d = f.date(from: k) else { return Date() }   // ugyldig: som før, ikke husket
        if tolket.count > 5000 { tolket.removeAll() }
        tolket[k] = d
        return d
    }
    static var today: String {
        let na = Date()
        las.lock(); defer { las.unlock() }
        if let t = idag, na < t.til { return t.dag }
        let dag = f.string(from: na)
        let midnatt = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: na)) ?? na
        idag = (dag, midnatt)
        return dag
    }
    /// Som iso(), men husker svaret (lokalDag spør om de samme tidspunktene om og om igjen).
    private static var isoMinne: [Date: String] = [:]
    static func isoHusket(_ d: Date) -> String {
        las.lock(); defer { las.unlock() }
        if let s = isoMinne[d] { return s }
        let s = f.string(from: d)
        if isoMinne.count > 20000 { isoMinne.removeAll() }
        isoMinne[d] = s
        return s
    }
    private static var addMinne: [String: String] = [:]
    static func add(_ s: String, _ n: Int) -> String {
        let k = String(s.prefix(10)) + "|" + String(n)
        las.lock()
        if let r = addMinne[k] { las.unlock(); return r }
        las.unlock()
        let r = iso(Calendar.current.date(byAdding: .day, value: n, to: parse(s)) ?? Date())
        las.lock(); if addMinne.count > 5000 { addMinne.removeAll() }; addMinne[k] = r; las.unlock()
        return r
    }
    static func diff(_ a: String, _ b: String) -> Int {
        Calendar.current.dateComponents([.day], from: parse(b), to: parse(a)).day ?? 0
    }
    static func nextMonday(_ today: String) -> String {
        let day = Calendar.current.component(.weekday, from: parse(today)) - 1   // 0 = søndag
        var k = (8 - day) % 7
        if k == 0 { k = 7 }
        return add(today, k)
    }
    static func label(_ s: String, today: String) -> String {
        let k = diff(s, today)
        if k <= 0 { return "i dag" }
        if k == 1 { return "i morgen" }
        let d = parse(s)
        let wd = ["søn", "man", "tir", "ons", "tor", "fre", "lør"][Calendar.current.component(.weekday, from: d) - 1]
        return "\(wd) \(Calendar.current.component(.day, from: d)).\(Calendar.current.component(.month, from: d))"
    }
    static func nowISO() -> String { ISO8601DateFormatter().string(from: Date()) }
}

private func nn<T>(_ x: T?) -> Any {
    if let x { return x }
    return NSNull()
}

// MARK: - Lokal kopi (vises med en gang når appen åpnes)

struct CacheFile: Codable {
    var tasks: [TaskRow]
    var waiting: [WaitRow]
    var wins: [Win]
    var meetings: [Meeting]
    var projects: [String: String]
    var chores: [ChoreEntry]
    var pending: [String]          // eldre: oppgaver med endringer som ikke har nådd databasen
    var savedAt: String
    var ko: [VentendeOp]?          // fra 30.11.2026: alle endringer som venter på nett, i rekkefølge
}

enum LocalCache {
    static var url: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("gjoreliste-cache.json")
    }
    static func read() -> CacheFile? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(CacheFile.self, from: data)
    }
    /// Skrives i rekkefølge i bakgrunnen, så avkryssing og rulling aldri venter på disken (Tor 5.12.2026).
    private static let ko = DispatchQueue(label: "no.sparhell.gjoreliste.cache", qos: .utility)
    static func write(_ c: CacheFile) {
        ko.async {
            if let data = try? JSONEncoder().encode(c) { try? data.write(to: url, options: .atomic) }
        }
    }
    /// Venter til alt som er sendt til skriving er på disken.
    static func flush() { ko.sync {} }
    static func clear() { ko.sync { try? FileManager.default.removeItem(at: url) } }
}

// MARK: - Store

@MainActor
final class Store: ObservableObject {
    /// Én felles Store for appen og Siri/Snarveier (så de ikke skriver over hverandres lokale kø).
    static let shared = Store()
    @Published var tasks: [TaskRow] = []
    @Published var waiting: [WaitRow] = []
    @Published var wins: [Win] = []
    /// Når Tor sist krysset av noe selv. Toppen viser «+N» bare rett etter dette, ikke når data lastes inn.
    var lastAction = Date.distantPast
    @Published var now = Date()
    @Published var meetings: [Meeting] = []
    @Published var projects: [String: String] = [:]
    @Published var loggedIn = API.shared.isLoggedIn
    @Published var error: String?
    @Published var undoItem: UndoItem?
    /// Spill og eksperimenter (Spill.swift)
    @Published var spillLogg: [SpillHendelse] = []
    /// Dagens plan for dagsmålet, regnet ut i Supabase (config «dagsmal-plan», Tor 4.12.2026).
    @Published var dagsmalPlan: DagsmalPlan? = DagsmalPlan.lagret()
    @Published var sporsmal: Sporsmal?
    var lukketTider: [Date] = []
    @Published var openTaskId: String?
    @Published var chores: [ChoreEntry] = []
    /// true mens appen henter nytt fra databasen i bakgrunnen.
    @Published var syncing = false
    /// Innstillingene for lista, felles med nettsiden.
    @Published var settings: ListSettings = {
        if let d = UserDefaults.standard.data(forKey: "listSettings"), let s = try? JSONDecoder().decode(ListSettings.self, from: d) { return s }
        return ListSettings()
    }()
    /// Rekkefølgen holdes litt etter at du har endret viktighet, før lista stokkes om.
    @Published var frozenOrder: [String]?
    private var unfreezeTask: Task<Void, Never>?
    /// Endringer som ikke har nådd databasen ennå (uten nett), i rekkefølge. Lagres på disk og sendes når nettet er tilbake.
    @Published var ko: [VentendeOp] = []
    var sender = false

    init() {
        if let c = LocalCache.read() {
            tasks = c.tasks; waiting = c.waiting; wins = c.wins; meetings = c.meetings
            projects = c.projects; chores = c.chores; ko = c.ko ?? []
            // Eldre versjoner husket bare hvilke oppgaver som var endret: send hele tilstanden én gang
            for id in c.pending { if let t = tasks.first(where: { $0.id == id }) { ko.append(.oppdater("tasks", id, stateFields(t))) } }
        }
    }

    /// Lagrer lista lokalt, så den kan vises med en gang neste gang appen åpnes.
    func saveCache() {
        LocalCache.write(CacheFile(tasks: tasks, waiting: waiting, wins: wins, meetings: meetings,
                                   projects: projects, chores: chores, pending: [],
                                   savedAt: Day.nowISO(), ko: ko))
    }

    /// Hurtigknappene og Tody-oppgaven hver av dem krysser av.
    static let choreTask = ["oppvask": "tody-kitchen-do-the-dishes", "soppel": "tody-kitchen-take-out-garbage"]
    /// Ikon, navn i historikken og tekst etter trykk for hver hurtigknapp.
    static let choreInfo: [String: (symbol: String, name: String, done: String)] = [
        "oppvask": ("fork.knife", "Oppvask", "Oppvasken er tatt."),
        "soppel": ("trash.fill", "Søpla ut", "Søpla er ute."),
        "vask": ("washer.fill", "Klesvask satt på", "Klesvasken er satt på."),
        "tork": ("wind", "Hengt til tørk / tørketrommel", "Klærne er til tørk."),
        "brett": ("tshirt.fill", "Brettet og lagt på plass", "Klærne er brettet og lagt på plass."),
    ]
    @Published var syncReminders: Bool = (UserDefaults.standard.object(forKey: "syncReminders") as? Bool) ?? true {
        didSet {
            UserDefaults.standard.set(syncReminders, forKey: "syncReminders")
            if syncReminders { scheduleSync() }
        }
    }

    let goal = 100
    var today: String { Day.today }
    private var syncTask: Task<Void, Never>?
    /// Sendingen av køen som går i bakgrunnen (se Ko.swift)
    var koTask: Task<Void, Never>?
    private let praise = ["Én mindre.", "Unnagjort.", "Bra jobba.", "Det var den.", "Godt. Neste?", "Ferdig med den.", "Sånn ja."]

    // MARK: Lasting

    /// Lastingen som pågår nå. Kommer et nytt kall mens den går (f.eks. dra-for-å-oppdatere rett etter at appen
    /// ble aktiv), venter det på den i stedet for å gi opp, så hjulet viser når lista faktisk er oppdatert.
    /// Den går i en egen Task, så SwiftUI ikke avbryter nettkallene når dra-hjulet forsvinner.
    private static var lasting: Task<Void, Never>?

    func load() async {
        if let pagar = Store.lasting { await pagar.value; return }
        let jobb = Task { [weak self] () -> Void in await self?.lastInnhold() }
        Store.lasting = jobb
        await jobb.value
        Store.lasting = nil
        // Ting lista ikke trenger for å vises, gjøres etterpå, uten at dra-hjulet venter (Tor 4.12.2026: refresh hang)
        Task { [weak self] in await self?.etterLasting() }
    }

    private func lastInnhold() async {
        syncing = true
        defer { syncing = false }
        let since = Day.add(today, -7)
        // Endringer gjort uten nett sendes før vi henter nytt
        await ventPaKo()
        await sendKo()
        if !loggedIn { return }
        do {
            async let t: [TaskRow] = API.shared.selectAlle("tasks")
            async let w: [WaitRow] = API.shared.select("waiting")
            async let wi: [Win] = API.shared.select("wins", [URLQueryItem(name: "d", value: "gte.\(since)")])
            async let m: [Meeting] = API.shared.select("meetings")
            async let p: [Project] = API.shared.select("projects")
            async let ch: [ChoreEntry] = API.shared.select("chore_log", [URLQueryItem(name: "order", value: "at.desc"),
                                                                        URLQueryItem(name: "limit", value: "500")])
            async let innst: Void = loadSettings()
            let (tt, ww, wiwi, mm, pp, chch) = try await (t, w, wi, m, p, ch)
            _ = await innst
            // Behold koblinger til påminnelser som ennå ikke har nådd databasen
            let localLinks = Dictionary(tasks.compactMap { t in t.reminder_id.map { (t.id, $0) } }, uniquingKeysWith: { a, _ in a })
            tasks = medKo(tt.map { r in
                var r = r
                if r.reminder_id == nil, let rid = localLinks[r.id] { r.reminder_id = rid }
                return r
            })
            waiting = ww; wins = wiwi; meetings = mm
            chores = medKoChores(chch)
            projects = Dictionary(pp.map { ($0.k, $0.n) }, uniquingKeysWith: { a, _ in a })
            error = nil
            publishWidget()
        } catch APIError.notLoggedIn {
            loggedIn = false
        } catch is URLError {
            self.error = "Uten nett – viser sist lagrede liste. Endringer sendes når appen får kontakt."
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Det som kan vente til lista er vist: kontonavnet, avkrysninger fra widgeten, spill-loggen og Påminnelser.
    private func etterLasting() async {
        guard loggedIn else { return }
        await API.shared.syncEmail()
        account = API.shared.email
        // Avkrysninger gjort i en widget mens appen var lukket
        for id in Shared.takePending() {
            if let t = tasks.first(where: { $0.id == id }), isOpen(t) {
                await complete(t, fromReminders: true)
            }
        }
        if let sl: [SpillHendelse] = try? await API.shared.select("spill_logg", [URLQueryItem(name: "dag", value: "gte.\(Day.add(today, -30))")]) {
            spillLogg = sl
        }
        if syncReminders { await RemindersSync.shared.run(store: self) }
    }

    @Published var account: String? = API.shared.email

    private struct ConfigRow: Decodable { var id: String; var tekst: String? }
    func loadSettings() async {
        guard let rows: [ConfigRow] = try? await API.shared.select("config", [URLQueryItem(name: "id", value: "in.(gjoreliste-innstillinger,dagsmal-plan)")]) else { return }
        if let pt = rows.first(where: { $0.id == "dagsmal-plan" })?.tekst, let pd = pt.data(using: .utf8),
           let plan = try? JSONDecoder().decode(DagsmalPlan.self, from: pd) {
            if plan != dagsmalPlan { dagsmalPlan = plan }
            UserDefaults.standard.set(pd, forKey: "dagsmalPlan")
        }
        guard let txt = rows.first(where: { $0.id == "gjoreliste-innstillinger" })?.tekst, let data = txt.data(using: .utf8),
              let s = try? JSONDecoder().decode(ListSettings.self, from: data) else { return }
        if s != settings { settings = s }
        UserDefaults.standard.set(data, forKey: "listSettings")
    }
    func saveSettings(_ s: ListSettings) {
        settings = s
        guard let data = try? JSONEncoder().encode(s), let txt = String(data: data, encoding: .utf8) else { return }
        UserDefaults.standard.set(data, forKey: "listSettings")
        publishWidget()
        Task { await iKo(.oppdater("config", "gjoreliste-innstillinger", ["tekst": txt, "oppdatert": Day.nowISO()], stempel: false)) }
    }

    /// Holder rekkefølgen i 1,2 sekunder, så stokkes lista om med en animasjon.
    private func freezeOrder() {
        if frozenOrder == nil {
            frozenOrder = todoList().map(\.id) + choreList().map(\.id)
        }
        unfreezeTask?.cancel()
        unfreezeTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            if Task.isCancelled { return }
            self?.frozenOrder = nil
        }
    }
    func setImp(_ t: TaskRow, _ v: Int) async {
        guard let cur = tasks.first(where: { $0.id == t.id }), imp(cur) != v else { return }
        freezeOrder()
        var n = cur; n.imp = v
        Haptikk.valg()
        await apply(n, undoText: "Viktighet \(v).", prev: cur)
    }
    /// Full (1), halv (0.5) eller av (0) for en del av scoren på denne oppgaven.
    func setAdjust(_ t: TaskRow, _ key: String, _ v: Double) async {
        guard let cur = tasks.first(where: { $0.id == t.id }) else { return }
        freezeOrder()
        var n = cur
        var a = cur.score_juster ?? [:]
        if v == 1 { a.removeValue(forKey: key) } else { a[key] = v }
        n.score_juster = a.isEmpty ? nil : a
        let name = ListSettings.deler.first { $0.key == key }?.name ?? key
        await apply(n, undoText: "\(name): " + (v == 1 ? "full." : v == 0 ? "av." : "halv."), prev: cur)
    }

    /// Bytter konto: tømmer den lagrede lista og henter på nytt for den nye kontoen.
    func switchAccount(_ email: String) async {
        API.shared.switchTo(email)
        account = API.shared.email
        resetLocal()
        await load()
    }
    /// Kalles etter at en ny konto er logget inn.
    func accountAdded() async {
        account = API.shared.email
        loggedIn = true
        resetLocal()
        await load()
    }
    private func resetLocal() {
        tasks = []; waiting = []; wins = []; meetings = []; chores = []; ko = []
        LocalCache.clear()
    }

    func logout() {
        API.shared.signOut()
        account = API.shared.email
        if API.shared.isLoggedIn {
            resetLocal()
            Task { await load() }
            return
        }
        loggedIn = false
        tasks = []
        ko = []
        LocalCache.clear()
        Shared.saveSnapshot(.empty)
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// Skriver toppen av lista til widgetene.
    func publishWidget() {
        saveCache()
        // Med oppgaver som venter på klokkeslettet sitt, så widgeten kan vise dem når tiden er inne.
        let all = openList(ignoringTime: true)
        let order = settings.tody_samlet ? ranked(all) : ranked(all.filter { !isChore($0) }) + ranked(all.filter(isChore))
        let items = order.prefix(12).map { t in
            WidgetItem(id: t.id, t: t.t, dueDate: dueOf(t), star: t.star == 1,
                       minutes: t.m ?? 0, context: t.c ?? "", pts: pts(t), kl: t.kl)
        }
        let st = todayStats()
        let dm = aktiv(.dagsmal)
        Shared.saveSnapshot(WidgetSnapshot(points: st.p, goal: goal, doneToday: st.n,
                                           urgentLeft: urgentCount(openList(ignoringTime: true)), items: Array(items),
                                           day: today, loggedIn: true,
                                           lukket: dm ? lukket(on: today) : nil, mal: dm ? dagsmal : nil,
                                           ajour: aktiv(.ajour) ? ajourTekst() : nil))
        WidgetCenter.shared.reloadAllTimelines()
        oppdaterMerke()
        // Klokka (4.12.2026): samme øyeblikksbilde til Supabase og rett til klokka.
        if let d = try? JSONEncoder().encode(Shared.loadSnapshot()) {
            API.shared.lastOppKlokke(d)
            #if os(iOS)
            Klokke.shared.send(d)
            #endif
        }
    }

    /// gjoreliste://task/<id> åpner oppgaven, gjoreliste://open bare appen.
    func handle(_ url: URL) {
        guard url.scheme == "gjoreliste" else { return }
        if url.host == "task", let id = url.pathComponents.dropFirst().first {
            openTaskId = id
        }
    }

    func scheduleSync() {
        guard syncReminders, loggedIn else { return }
        syncTask?.cancel()
        syncTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            if Task.isCancelled { return }
            guard let self else { return }
            await RemindersSync.shared.run(store: self)
        }
    }

    // MARK: Regler (samme som nettsiden)

    func isHist(_ t: TaskRow) -> Bool {
        (t.done == true || t.dropped == true) && t.d == nil && t.c == nil && t.needs_triage != true
    }
    private func meeting(_ id: String) -> Meeting? { meetings.first { $0.id == id } }
    private func meetOver(_ m: Meeting) -> Bool {
        let hm = (m.end ?? m.time ?? "23:59").split(separator: ":").compactMap { Int($0) }
        var c = Calendar.current.dateComponents([.year, .month, .day], from: Day.parse(m.d))
        c.hour = hm.first ?? 23
        c.minute = hm.count > 1 ? hm[1] : 59
        return Date() > (Calendar.current.date(from: c) ?? Date())
    }
    /// Når oppgaven tidligst skal vises i dag, hvis den har et klokkeslett som ikke er nådd ennå.
    func notBefore(_ t: TaskRow) -> Date? {
        guard let kl = t.kl, dueOf(t) == today else { return nil }
        let hm = kl.split(separator: ":").compactMap { Int($0) }
        guard hm.count == 2 else { return nil }
        let d = Calendar.current.date(bySettingHour: hm[0], minute: hm[1], second: 0, of: Date())
        return d.flatMap { $0 > Date() ? $0 : nil }
    }
    func isOpen(_ t: TaskRow) -> Bool {
        isOpenIgnoringTime(t) && notBefore(t) == nil
    }
    /// Oppgaver som er klare i dag, men venter på klokkeslettet sitt.
    func laterToday() -> [TaskRow] {
        tasks.filter { isOpenIgnoringTime($0) && notBefore($0) != nil }
            .sorted { (notBefore($0) ?? .distantFuture) < (notBefore($1) ?? .distantFuture) }
    }
    func isOpenIgnoringTime(_ t: TaskRow) -> Bool {
        if isHist(t) || t.done == true || t.dropped == true { return false }
        if let dl = t.deleg, !dl.isEmpty { return false }
        if let mt = t.mt, let m = meeting(mt), m.brief == true || !meetOver(m) { return false }
        if let a = t.after, let m = meeting(a), !meetOver(m) { return false }
        if let s = t.s, s > today { return false }
        if let z = t.snooze, z > today { return false }
        return true
    }
    func dueOf(_ t: TaskRow) -> String {
        var d: String? = (t.e != nil && t.next != nil) ? t.next : t.d
        if let z = t.snooze, d == nil || z > d! { d = z }
        return d ?? String((t.s ?? t.created_at ?? today).prefix(10))
    }
    func bucket(_ t: TaskRow) -> Int {
        let d = dueOf(t)
        if t.star == -1 { return 6 }
        if d <= today { return 0 }
        if t.star == 1 { return 1 }
        if Day.diff(d, today) <= 2 { return 2 }
        if t.i == 2 { return 3 }
        return 4
    }
    func openList(ignoringTime: Bool = false) -> [TaskRow] {
        // Bøtte og forfallsdag regnes ut én gang per oppgave, ikke i hver sammenligning (4.12.2026)
        tasks.filter(ignoringTime ? isOpenIgnoringTime : isOpen)
            .map { (t: $0, b: bucket($0), d: dueOf($0)) }
            .sorted { x, y in
                if x.b != y.b { return x.b < y.b }
                if x.d != y.d { return x.d < y.d }
                let a = x.t, b = y.t
                if (a.i ?? 0) != (b.i ?? 0) { return (a.i ?? 0) > (b.i ?? 0) }
                return (a.m ?? 0) < (b.m ?? 0)
            }
            .map(\.t)
    }
    func urgentCount(_ list: [TaskRow]) -> Int { list.filter { bucket($0) == 0 }.count }
    func topCount(_ list: [TaskRow]) -> Int { min(list.count, max(5, min(urgentCount(list), 7))) }
    func topList() -> [TaskRow] { let l = openList(); return Array(l.prefix(topCount(l))) }

    func pts(_ t: TaskRow) -> Int {
        if isHist(t) { return 10 }
        let base = [0: 10, 1: 20, 2: 30][t.i ?? 0] ?? 10
        return base + min(30, Int((Double(t.m ?? 0) / 3).rounded()))
    }
    func todayStats() -> (n: Int, p: Int) { stats(on: today) }

    /// Antall gjort og poeng en gitt dag (yyyy-MM-dd).
    func stats(on day: String) -> (n: Int, p: Int) {
        var n = 0, p = 0
        for t in tasks {
            let log = t.log ?? []
            var k = log.filter { $0 == day }.count
            if t.done == true, let da = t.done_at, da.prefix(10) == day, !log.contains(day) { k += 1 }
            n += k; p += k * pts(t)
        }
        for w in waiting { let k = (w.log ?? []).filter { $0 == day }.count; n += k; p += k * 10 }
        for w in wins where w.d == day { if !Self.bareBonus(w.id) { n += 1 }; p += w.pts ?? 15 }
        return (n, p)
    }

    /// Dager på rad med noe gjort. Teller i dag med når noe er gjort i dag, ellers fra i går (så rekken ikke «brytes» om morgenen).
    func streak() -> Int {
        var d = stats(on: today).n > 0 ? today : Day.add(today, -1)
        var k = 0
        while k < 365, stats(on: d).n > 0 { k += 1; d = Day.add(d, -1) }
        return k
    }

    /// Beste dag de siste sju dagene før i dag (poeng).
    func weekBest() -> Int {
        (1...7).map { stats(on: Day.add(today, -$0)).p }.max() ?? 0
    }

    // MARK: Handlinger

    func stateFields(_ t: TaskRow) -> [String: Any] {
        ["done": t.done ?? false, "done_at": nn(t.done_at), "dropped": t.dropped ?? false,
         "snooze": nn(t.snooze), "star": nn(t.star), "log": t.log ?? [], "next": nn(t.next), "kl": nn(t.kl),
         "imp": nn(t.imp), "score_juster": nn(t.score_juster), "p": nn(t.p),
         "t": t.t, "w": nn(t.w), "sorteres": t.sorteres ?? false]
    }
    /// Endrer teksten på en oppgave: tittel og notat (2.12.2026, likt på nettsiden). Kan angres.
    func endreTekst(_ t: TaskRow, tittel: String, notat: String) async {
        guard let cur = tasks.first(where: { $0.id == t.id }) else { return }
        let ny = tittel.trimmingCharacters(in: .whitespacesAndNewlines)
        let w = notat.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !ny.isEmpty, ny != cur.t || w != (cur.w ?? "") else { return }
        var n = cur; n.t = ny; n.w = w.isEmpty ? nil : w
        await apply(n, undoText: "Teksten er endret.", prev: cur)
    }
    /// Søk i alle oppgavene (tittel og notat): åpne først, så gjort og strøket (2.12.2026, likt på nettsiden)
    func sok(_ q: String) -> [TaskRow] {
        let q = q.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        return tasks.filter { ($0.t + " " + ($0.w ?? "")).localizedCaseInsensitiveContains(q) }
            .sorted {
                let a = ($0.done ?? false) || ($0.dropped ?? false), b = ($1.done ?? false) || ($1.dropped ?? false)
                return a != b ? !a : ($0.created_at ?? "") > ($1.created_at ?? "")
            }
            .prefix(60).map { $0 }
    }
    /// Flytter oppgaven til et annet prosjekt (dra og slipp på den indre skjermen).
    func setProject(_ t: TaskRow, _ k: String) async {
        guard let cur = tasks.first(where: { $0.id == t.id }), cur.p != k else { return }
        var n = cur; n.p = k
        await apply(n, undoText: "Flyttet til \(projects[k] ?? k).", prev: cur)
    }
    /// Henter en utsatt oppgave tilbake til lista nå.
    func bringBack(_ t: TaskRow) async {
        guard let cur = tasks.first(where: { $0.id == t.id }), cur.snooze != nil else { return }
        var n = cur; n.snooze = nil
        await apply(n, undoText: "Tilbake i lista.", prev: cur)
    }
    private func apply(_ n: TaskRow, undoText: String?, prev: TaskRow) async {
        guard let idx = tasks.firstIndex(where: { $0.id == n.id }) else { return }
        let for_ = tasks[idx]
        tasks[idx] = n
        if let undoText { showUndo(undoText, prev) }
        // Bare feltene som faktisk er endret sendes, så endringer Claude har gjort i andre felt ikke overskrives.
        let ny = stateFields(n), gammel = stateFields(for_)
        let endret = ny.filter { k, v in !Self.lik(v, gammel[k]) }
        if !endret.isEmpty { await iKo(.oppdater("tasks", n.id, endret)) }
        publishWidget()
        scheduleSync()
    }
    /// Angre-boblen nederst. Den står i tre sekunder, som i e-postappene.
    private func showUndo(_ text: String, _ prev: TaskRow?, choreId: String? = nil,
                          action: (@MainActor () async -> Void)? = nil) {
        let item = UndoItem(text: text, prev: prev, choreId: choreId, action: action)
        undoItem = item
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if self?.undoItem?.id == item.id { self?.undoItem = nil }
        }
    }

    /// Setter eller fjerner klokkeslettet oppgaven tidligst skal vises.
    func setTime(_ t: TaskRow, _ kl: String?) async {
        guard let cur = tasks.first(where: { $0.id == t.id }) else { return }
        var n = cur
        n.kl = kl
        await apply(n, undoText: kl.map { "Vises fra kl. \($0)." } ?? "Klokkeslettet er fjernet.", prev: cur)
    }

    /// Kalles hvert minutt, så oppgaver dukker opp når klokkeslettet deres er nådd.
    func tick() { now = Date() }

    func complete(_ t: TaskRow, fromReminders: Bool = false) async {
        if !fromReminders { lastAction = Date() }
        if let sid = Chains.stepId(fromTask: t.id) { await logStep(sid); return }
        guard let cur = tasks.first(where: { $0.id == t.id }) else { return }
        var n = cur
        if let e = n.e {
            let nx = Day.add(today, e)
            n.next = nx; n.snooze = nx; n.log = (n.log ?? []) + [today]
        } else {
            n.done = true; n.done_at = Day.nowISO()
        }
        if !fromReminders { Haptikk.suksess() }
        let left = openList().filter { $0.id != t.id && bucket($0) == 0 }.count
        let msg = (left == 0 && bucket(cur) == 0) ? "Alt som hastet i dag er gjort." : (praise.randomElement() ?? "Bra.")
        var spill: (bonus: Int, tekst: String?, winId: String?) = (0, nil, nil)
        if !fromReminders { spill = await spillVedLukk(cur, gjort: true) }
        let tekst = spill.tekst.map { "\($0)! +\(pts(cur)) poeng" } ?? "\(msg) +\(pts(cur)) poeng"
        await apply(n, undoText: fromReminders ? nil : tekst, prev: cur)
        if let w = spill.winId, undoItem != nil { undoItem?.bonusWin = w }
    }
    func snooze(_ t: TaskRow, to: String) async {
        guard let cur = tasks.first(where: { $0.id == t.id }) else { return }
        var n = cur; n.snooze = to
        await apply(n, undoText: "Utsatt til \(Day.label(to, today: today)).", prev: cur)
    }
    func drop(_ t: TaskRow) async {
        if let sid = Chains.stepId(fromTask: t.id) { await logStep(sid, kind: "na"); return }
        guard let cur = tasks.first(where: { $0.id == t.id }) else { return }
        var n = cur; n.dropped = true; n.done_at = Day.nowISO(); n.sorteres = false
        lastAction = Date()
        let spill = await spillVedLukk(cur, gjort: false)
        await apply(n, undoText: spill.tekst.map { "Strøket. \($0)!" } ?? "Strøket.", prev: cur)
        if let w = spill.winId, undoItem != nil { undoItem?.bonusWin = w }
    }
    func star(_ t: TaskRow, _ v: Int) async {
        guard let cur = tasks.first(where: { $0.id == t.id }) else { return }
        var n = cur; n.star = (cur.star == v) ? nil : v
        let text = n.star == 1 ? "Merket som viktig." : (n.star == -1 ? "Merket som kan vente." : "Merkingen er fjernet.")
        await apply(n, undoText: text, prev: cur)
    }
    func undo(_ item: UndoItem) async {
        undoItem = nil
        Haptikk.valg()
        if let w = item.bonusWin {
            wins.removeAll { $0.id == w }
            lukketTider = Array(lukketTider.dropLast())
            await iKo(.slett("wins", w))
        }
        if let a = item.action { await a(); return }
        if let cid = item.choreId { await removeChore(cid); return }
        if let prev = item.prev { await apply(prev, undoText: nil, prev: prev) }
    }

    // MARK: Hurtigknapper

    func choreCount(_ chore: String) -> Int { chores.filter { $0.chore == chore }.count }
    func choreToday(_ chore: String) -> Int { chores.filter { $0.chore == chore && $0.log_day == today }.count }

    func logChore(_ chore: String) async {
        lastAction = Date()
        let id = UUID().uuidString.lowercased()
        let taskId = Self.choreTask[chore]
        chores.insert(ChoreEntry(id: id, chore: chore, at: Day.nowISO(), task_id: taskId, log_day: today), at: 0)
        Haptikk.suksess()
        await iKo(.settInn("chore_log", id, ["id": id, "chore": chore, "task_id": nn(taskId), "log_day": today]))
        let text = Self.choreInfo[chore]?.done ?? "Registrert."
        if let tid = taskId, let t = tasks.first(where: { $0.id == tid }) {
            var n = t
            if let e = n.e { let nx = Day.add(today, e); n.next = nx; n.snooze = nx }
            n.log = (n.log ?? []) + [today]
            await apply(n, undoText: nil, prev: t)
            showUndo("\(text) +\(pts(t)) poeng", nil, choreId: id)
        } else {
            // Databasen gjør trykket om til en ekstra ting gjort til 10 poeng (wins-raden «chore-<id>»).
            wins.append(Win(id: "chore-" + id, d: today, pts: 10))
            publishWidget()
            showUndo("\(text) +10 poeng", nil, choreId: id)
        }
    }

    /// Fjerner et feiltrykk: sletter raden og tar bort dagen fra Tody-oppgavens logg.
    func removeChore(_ id: String) async {
        guard let entry = chores.first(where: { $0.id == id }) else { return }
        chores.removeAll { $0.id == id }
        await iKo(.slett("chore_log", id))
        wins.removeAll { $0.id == "chore-" + id }
        if let run = entry.run, entry.kind != "bonus" {
            // Kjeden er ikke lenger fullført: fjern bonusen og legg tilbake påminnelsen om neste steg
            for b in chores where b.run == run && b.kind == "bonus" {
                chores.removeAll { $0.id == b.id }
                wins.removeAll { $0.id == "chore-" + b.id }
                await iKo(.slett("chore_log", b.id))
            }
            if let c = Chains.chain(of: entry.chore) {
                if chores.contains(where: { $0.run == run }) { await scheduleFollowUp(c, run: run) }
                else { await clearFollowUps(run: run) }
            }
        }
        guard let tid = entry.task_id, let t = tasks.first(where: { $0.id == tid }) else { publishWidget(); return }
        var n = t
        var log = n.log ?? []
        if let i = log.lastIndex(of: entry.log_day) { log.remove(at: i) }
        n.log = log
        if let e = n.e {
            let next = log.max().map { Day.add($0, e) } ?? today
            n.next = next
            n.snooze = next > today ? next : nil
        } else if n.done == true, n.done_at?.prefix(10) == today.prefix(10) {
            n.done = false; n.done_at = nil
        }
        await apply(n, undoText: nil, prev: t)
    }

    /// Legger til og huker av med en gang (noe du allerede har gjort).
    func addDone(_ text: String) async {
        guard let id = await add(text, undo: false), let t = tasks.first(where: { $0.id == id }) else { return }
        await complete(t)
        if let u = undoItem { showUndo(u.text, nil) { [weak self] in await self?.removeTask(id) } }
    }

    /// Fjerner en oppgave helt (brukes når du angrer en ny oppgave).
    func removeTask(_ id: String) async {
        tasks.removeAll { $0.id == id }
        await iKo(.slett("tasks", id))
        publishWidget()
    }

    @discardableResult
    func add(_ text: String, undo: Bool = true) async -> String? {
        let id = "i" + String(Int(Date().timeIntervalSince1970 * 1000), radix: 36)
        let row: [String: Any] = ["id": id, "t": text, "p": "inn", "i": 1, "m": 0, "needs_triage": true, "origin": "ios"]
        // Vises med en gang og lagres på telefonen; sendes når det er nett
        tasks.append(TaskRow(id: id, t: text, p: "inn", i: 1, done: false, dropped: false, log: [],
                             needs_triage: true, created_at: Day.nowISO()))
        await iKo(.settInn("tasks", id, row))
        publishWidget()
        scheduleSync()
        if undo { showUndo("Lagt til.", nil) { [weak self] in await self?.removeTask(id) } }
        return id
    }

    /// En påminnelse som er laget direkte i Påminnelser-appen blir en ny oppgave Claude sorterer.
    /// Sier teksten at noe allerede er gjort? «Minn meg på at jeg har kjøpt tannbørste» → «Kjøpt tannbørste».
    /// «Minn meg på å kjøpe tannbørste» → nil (en vanlig oppgave). Tor 1.12.2026.
    static func alleredeGjort(_ title: String) -> String? {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = t.lowercased()
        // «Gjort: …» / «Ferdig med …»
        for p in ["gjort:", "gjort -", "ferdig:", "ferdig med "] where lower.hasPrefix(p) {
            let rest = t.dropFirst(p.count).trimmingCharacters(in: .whitespaces)
            return rest.isEmpty ? nil : Self.storForbokstav(rest)
        }
        // «(at) (jeg) har/hadde (nettopp/allerede/endelig) <perfektum partisipp> …»
        let pattern = #"^(?:at\s+)?(?:jeg\s+)?(?:har|hadde)\s+(?:nettopp\s+|allerede\s+|endelig\s+|nå\s+)?(\p{L}+)(.*)$"#
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let m = re.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)),
              let r1 = Range(m.range(at: 1), in: t), let r2 = Range(m.range(at: 2), in: t) else {
            // Siri kan korte ned til bare «Kjøpt tannbørste». Godta det når første ord er et vanlig «har gjort»-ord.
            let first = lower.split(separator: " ").first.map(String.init) ?? ""
            return Self.vanligePartisipp.contains(first) && lower.contains(" ") ? Self.storForbokstav(t) : nil
        }
        let ord = t[r1].lowercased()
        let ikkePartisipp: Set<String> = ["lyst", "rett", "tid", "møte", "time", "vakt", "fri", "plass", "behov", "ansvar", "glemt"]
        guard !ikkePartisipp.contains(ord), ord.hasSuffix("t") || ord.hasSuffix("dd") else { return nil }
        return Self.storForbokstav(String(t[r1]) + String(t[r2]))
    }
    private static let vanligePartisipp: Set<String> = [
        "kjøpt", "sendt", "betalt", "ringt", "gjort", "levert", "tømt", "hengt", "lagt", "fått", "ordnet", "vasket",
        "ryddet", "brettet", "fikset", "handlet", "svart", "skrevet", "booket", "bestilt", "avlyst", "signert",
        "godkjent", "bokført", "fakturert", "kastet", "hentet", "tatt", "spist", "trent", "løpt", "gått", "sjekket",
        "lest", "meldt", "møtt", "overført", "sagt", "støvsugd", "støvsuget", "byttet", "fulgt", "avtalt", "purret",
    ]
    private static func storForbokstav(_ s: String) -> String {
        guard let f = s.first else { return s }
        return f.uppercased() + s.dropFirst()
    }

    func addFromReminder(title: String, reminderId: String, due: DateComponents?, sted: Sted? = nil) async {
        // Noe du allerede har gjort (sagt til Siri på klokka): legges inn og krysses av med vanlige poeng.
        if let gjort = Self.alleredeGjort(title) {
            let id = "r" + String(Int(Date().timeIntervalSince1970 * 1000), radix: 36) + String(Int.random(in: 0..<1296), radix: 36)
            let row: [String: Any] = ["id": id, "t": gjort, "p": "inn", "i": 1, "m": 0,
                                      "needs_triage": false, "origin": "paaminnelser", "reminder_id": reminderId]
            let t = TaskRow(id: id, t: gjort, p: "inn", i: 1, d: today, done: false, dropped: false,
                            log: [], needs_triage: false, reminder_id: reminderId, created_at: Day.nowISO())
            tasks.append(t)
            await iKo(.settInn("tasks", id, row))
            await complete(t)
            return
        }
        let id = "r" + String(Int(Date().timeIntervalSince1970 * 1000), radix: 36) + String(Int.random(in: 0..<1296), radix: 36)
        var row: [String: Any] = ["id": id, "t": title.isEmpty ? "(uten tittel)" : title, "p": "inn", "i": 1, "m": 0,
                                  "needs_triage": true, "origin": "paaminnelser", "reminder_id": reminderId]
        var d: String?
        if let due, let date = Calendar.current.date(from: due) { d = Day.iso(date); row["d"] = d }
        if let sted {
            var j: [String: Any] = ["lat": sted.lat, "lon": sted.lon]
            if let n = sted.navn { j["navn"] = n }
            if let r = sted.radius { j["radius"] = r }
            row["sted"] = j
        }
        var ny = TaskRow(id: id, t: row["t"] as? String ?? title, p: "inn", i: 1, d: d, done: false, dropped: false,
                         log: [], needs_triage: true, reminder_id: reminderId, created_at: Day.nowISO())
        ny.sted = sted
        tasks.append(ny)
        await iKo(.settInn("tasks", id, row))
    }

    func setReminderId(_ taskId: String, _ rid: String?) async {
        guard let idx = tasks.firstIndex(where: { $0.id == taskId }), tasks[idx].reminder_id != rid else { return }
        tasks[idx].reminder_id = rid
        await iKo(.oppdater("tasks", taskId, ["reminder_id": nn(rid)]))
    }
}


// MARK: - Kjeder (oppvask, klesvask, søppel)

struct ChainStep {
    let id: String
    let title: String
    let task: String          // teksten på påminnelsen hvis steget blir liggende
    let symbol: String
    let pts: Int
    let delay: Int            // minutter etter forrige steg før påminnelsen dukker opp
    var tody: String? = nil   // Tody-oppgaven steget krysser av
    var canBeClean = false
}
struct Chain { let id: String; let group: String; let steps: [ChainStep]; let bonus: Int }
struct ChainGroup { let id: String; let name: String; let symbol: String }

enum Chains {
    static let groups = [
        ChainGroup(id: "oppvask", name: "Oppvask", symbol: "fork.knife"),
        ChainGroup(id: "klesvask", name: "Klesvask", symbol: "washer.fill"),
        ChainGroup(id: "soppel", name: "Søppel", symbol: "trash.fill"),
    ]
    static let all: [Chain] = [
        Chain(id: "oppvask", group: "oppvask", steps: [
            ChainStep(id: "oppvask-ut", title: "Ta ut", task: "Ta ut av oppvaskmaskinen", symbol: "tray.and.arrow.up.fill", pts: 5, delay: 0),
            ChainStep(id: "oppvask-inn", title: "Sett inn", task: "Sett inn i oppvaskmaskinen", symbol: "tray.and.arrow.down.fill", pts: 5, delay: 15, tody: "tody-kitchen-do-the-dishes"),
            ChainStep(id: "oppvask-benk", title: "Benken", task: "Tørk av kjøkkenbenken", symbol: "sparkles", pts: 5, delay: 10, tody: "tody-kitchen-wipe-counters", canBeClean: true),
            ChainStep(id: "oppvask-vask", title: "Vasken", task: "Rengjør kjøkkenvasken", symbol: "drop.fill", pts: 5, delay: 10, canBeClean: true),
        ], bonus: 15),
        Chain(id: "klesvask", group: "klesvask", steps: [
            ChainStep(id: "vask-pa", title: "Vask på", task: "Sett på en klesvask", symbol: "washer.fill", pts: 5, delay: 0),
            ChainStep(id: "vask-tork", title: "Til tørk", task: "Heng klesvasken til tørk eller legg den i tørketrommelen", symbol: "wind", pts: 5, delay: 60),
            ChainStep(id: "vask-brett", title: "Brettet", task: "Brett klærne og legg dem på plass", symbol: "tshirt.fill", pts: 10, delay: 120),
        ], bonus: 15),
        Chain(id: "rest", group: "soppel", steps: [
            ChainStep(id: "rest-ut", title: "Restavfall", task: "Ta ut restavfallet", symbol: "trash.fill", pts: 5, delay: 0, tody: "tody-kitchen-take-out-garbage"),
            ChainStep(id: "rest-pose", title: "Ny pose", task: "Sett ny pose i restavfallet", symbol: "bag.fill", pts: 3, delay: 5),
        ], bonus: 5),
        Chain(id: "mat", group: "soppel", steps: [
            ChainStep(id: "mat-ut", title: "Matavfall", task: "Ta ut matavfallet", symbol: "leaf.fill", pts: 5, delay: 0),
        ], bonus: 0),
        Chain(id: "papp", group: "soppel", steps: [
            ChainStep(id: "papp-ut", title: "Papp", task: "Ta ut pappen", symbol: "shippingbox.fill", pts: 5, delay: 0),
        ], bonus: 0),
    ]
    static let kindLabel = ["clean": "var allerede ren", "elisabeth": "Elisabeth tok den", "na": "ikke aktuelt"]
    static func chain(of step: String) -> Chain? { all.first { c in c.steps.contains { $0.id == step } } }
    static func step(_ id: String) -> ChainStep? { all.flatMap { $0.steps }.first { $0.id == id } }
    static func chains(in group: String) -> [Chain] { all.filter { $0.group == group } }
    /// Påminnelsene heter «kjede-<runde>-<steg>».
    static func taskId(run: String, step: String) -> String { "kjede-\(run.prefix(8))-\(step)" }
    static func stepId(fromTask id: String) -> String? {
        guard id.hasPrefix("kjede-") else { return nil }
        let rest = id.dropFirst(6)
        guard rest.count > 9 else { return nil }
        let sid = String(rest.dropFirst(9))
        return step(sid) == nil ? nil : sid
    }
}

extension Store {
    static func isoDate(_ s: String) -> Date? {
        let clean = s.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
        return isoInn.date(from: clean)
    }
    private static let isoInn = ISO8601DateFormatter()   // lages én gang (4.12.2026)
    static func hm(_ d: Date) -> String {
        let c = Calendar.current.dateComponents([.hour, .minute], from: d)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }

    func stepKind(_ step: String, run: String?) -> String? {
        guard let run else { return nil }
        return chores.first { $0.run == run && $0.chore == step }.map { $0.kind ?? "done" }
    }
    func isRunClosed(_ c: Chain, _ run: String) -> Bool {
        c.steps.allSatisfy { stepKind($0.id, run: run) != nil }
    }
    /// Runden som vises: en åpen runde fra siste 18 timer, eller en fullført runde fra siste halvtime.
    func displayRun(_ c: Chain) -> String? {
        let ids = Set(c.steps.map { $0.id })
        guard let last = chores.first(where: { ids.contains($0.chore) && $0.run != nil }), let run = last.run,
              let d = Self.isoDate(last.at) else { return nil }
        let age = Date().timeIntervalSince(d)
        return isRunClosed(c, run) ? (age < 30 * 60 ? run : nil) : (age < 18 * 3600 ? run : nil)
    }
    func openRun(_ c: Chain) -> String? {
        guard let r = displayRun(c), !isRunClosed(c, r) else { return nil }
        return r
    }
    func groupHasOpenRun(_ g: String) -> Bool {
        Chains.chains(in: g).contains { c in
            guard let r = openRun(c) else { return false }
            return c.steps.count > 1 && chores.contains { $0.run == r }
        }
    }
    /// Antall steg i gruppen gjort i dag (tallet på knappen i sidemenyen).
    func groupStepsToday(_ g: String) -> Int {
        let ids = Set(Chains.chains(in: g).flatMap { $0.steps.map { $0.id } })
        return chores.filter { ids.contains($0.chore) && $0.log_day == today && ($0.kind == "done" || $0.kind == "clean") }.count
    }
    func bonusEarned(_ c: Chain, run: String?) -> Bool {
        guard let run else { return false }
        return chores.contains { $0.run == run && $0.kind == "bonus" }
    }
    /// Tody-oppgaven steget krysser av, hvis den finnes og kan krysses av nå.
    private func todyTask(_ step: ChainStep) -> TaskRow? {
        guard let tid = step.tody, let t = tasks.first(where: { $0.id == tid }) else { return nil }
        return (t.e != nil || isOpenIgnoringTime(t)) ? t : nil
    }
    func stepPoints(_ step: ChainStep) -> Int { todyTask(step).map { pts($0) } ?? step.pts }

    /// Registrerer et steg i en kjede. kind: done, clean, elisabeth eller na.
    func logStep(_ stepId: String, kind: String = "done") async {
        guard let c = Chains.chain(of: stepId), let step = Chains.step(stepId) else { return }
        var run = openRun(c)
        if let r = run, stepKind(stepId, run: r) != nil { run = nil }   // steget er alt gjort: ny runde
        if run == nil { await clearOldFollowUps(c) }
        let runId = run ?? UUID().uuidString.lowercased()
        let tody = kind == "done" ? todyTask(step) : nil
        let p = tody != nil ? 0 : (kind == "done" ? step.pts : (kind == "clean" ? max(1, step.pts - 2) : 0))
        let id = UUID().uuidString.lowercased()
        let entry = ChoreEntry(id: id, chore: stepId, at: Day.nowISO(), task_id: tody?.id, log_day: today,
                               run: runId, kind: kind, pts: p, label: step.task + (kind == "clean" ? " (var allerede ren)" : ""))
        guard await saveChore(entry) else { return }
        if kind == "done" || kind == "clean" { Haptikk.suksess() }
        var gained = p
        if let t = tody {
            var n = t
            if let e = n.e { let nx = Day.add(today, e); n.next = nx; n.snooze = nx; n.log = (n.log ?? []) + [today] }
            else { n.done = true; n.done_at = Day.nowISO() }
            await apply(n, undoText: nil, prev: t)
            gained += pts(t)
        }
        var text: String
        switch kind {
        case "elisabeth": text = "\(step.title): Elisabeth tok den."
        case "na": text = "\(step.title): ikke aktuelt."
        default: text = "\(step.title) ✓ +\(gained) poeng"
        }
        if isRunClosed(c, runId) {
            await clearFollowUps(run: runId)
            let mine = c.steps.allSatisfy { ["done", "clean"].contains(stepKind($0.id, run: runId) ?? "") }
            if c.bonus > 0 && mine {
                let b = ChoreEntry(id: UUID().uuidString.lowercased(), chore: c.id + "-bonus", at: Day.nowISO(), task_id: nil,
                                   log_day: today, run: runId, kind: "bonus", pts: c.bonus,
                                   label: "Hele kjeden: " + (Chains.groups.first { $0.id == c.group }?.name ?? c.id).lowercased())
                if await saveChore(b) { text += " · Kjeden fullført! +\(c.bonus) bonus" }
            }
        } else {
            await scheduleFollowUp(c, run: runId)
        }
        publishWidget()
        showUndo(text, nil, choreId: id)
    }

    /// Lagrer en rad i chore_log. Databasen gjør poengene om til en wins-rad («chore-<id>»).
    private func saveChore(_ e: ChoreEntry) async -> Bool {
        chores.insert(e, at: 0)
        await iKo(.settInn("chore_log", e.id, ["id": e.id, "chore": e.chore, "task_id": nn(e.task_id),
                                               "log_day": e.log_day, "run": nn(e.run), "kind": e.kind ?? "done",
                                               "pts": e.pts ?? 0, "label": nn(e.label)]))
        if e.task_id == nil, let p = e.pts, p > 0 { wins.append(Win(id: "chore-" + e.id, d: e.log_day, pts: p)) }
        return true
    }

    /// Legger inn resten av kjeden som oppgaver, hver synlig etter sin ventetid (lagt sammen).
    /// Oppgaver for steg som alt er gjort, fjernes. Tor krysser av eller stryker dem i lista.
    func scheduleFollowUp(_ c: Chain, run: String) async {
        let closed = c.steps.filter { stepKind($0.id, run: run) != nil }.map { Chains.taskId(run: run, step: $0.id) }
        await removeFollowUps(tasks.filter { closed.contains($0.id) }.map { $0.id })
        var at = Date()
        for step in c.steps where stepKind(step.id, run: run) == nil {
            at = at.addingTimeInterval(TimeInterval(max(step.delay, 1) * 60))
            let tid = Chains.taskId(run: run, step: step.id)
            if tasks.contains(where: { $0.id == tid }) { continue }
            let day = Day.iso(at), kl = Self.hm(at)
            let fields: [String: Any] = ["id": tid, "t": step.task, "w": "Del av kjeden. Gjør du hele kjeden, får du bonus.",
                                         "p": "hjem", "c": "Hjemme", "m": 5, "i": 1, "d": day, "kl": kl,
                                         "origin": "kjede", "needs_triage": false]
            tasks.append(TaskRow(id: tid, t: step.task, p: "hjem", c: "Hjemme", m: 5, i: 1, d: day,
                                 done: false, dropped: false, log: [], needs_triage: false,
                                 created_at: Day.nowISO(), kl: kl))
            await iKo(.settInn("tasks", tid, fields))
            let content = UNMutableNotificationContent()
            content.title = step.task
            content.body = "Neste steg i kjeden."
            content.sound = .default
            content.categoryIdentifier = VarselKnapper.oppgave
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(60, at.timeIntervalSinceNow), repeats: false)
            try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: tid, content: content, trigger: trigger))
        }
    }

    /// Fjerner påminnelsene for en runde (oppgavene og varslene).
    func clearFollowUps(run: String) async {
        let prefix = "kjede-\(run.prefix(8))-"
        let ids = tasks.filter { $0.id.hasPrefix(prefix) }.map { $0.id }
        await removeFollowUps(ids)
    }
    /// Når en ny runde starter, fjernes påminnelser fra tidligere runder av samme kjede.
    private func clearOldFollowUps(_ c: Chain) async {
        let ids = tasks.filter { t in
            guard let sid = Chains.stepId(fromTask: t.id) else { return false }
            return c.steps.contains { $0.id == sid } && t.done != true && t.dropped != true
        }.map { $0.id }
        await removeFollowUps(ids)
    }
    private func removeFollowUps(_ ids: [String]) async {
        guard !ids.isEmpty else { return }
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ids)
        tasks.removeAll { ids.contains($0.id) }
        for id in ids { await iKo(.slett("tasks", id)) }
    }
}
