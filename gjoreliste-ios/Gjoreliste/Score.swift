import Foundation

// MARK: - Innstillinger for lista (lagres i config-raden «gjoreliste-innstillinger», felles med nettsiden)

struct ListSettings: Codable, Equatable {
    var antall: Int = 5
    var tody_samlet: Bool = false
    var standard: [String: Int] = [:]
    var vekt: [String: Double] = [:]
    /// Toppen av lista: «tavle» (A, Poengtavla, standard) eller «strekning» (B, Dagens strekning). Tor 30.11.2026.
    var topp: String = "tavle"
    /// Første gjøremål vises stort med hele teksten («Neste»), som forslag C. Tor 1.12.2026.
    var forste_stor: Bool = false
    /// Spill og eksperimenter: «auto», «pa» eller «av» per eksperiment (Spill.swift). Tor 3.12.2026.
    var spill: [String: String] = [:]

    init() {}
    // Tåler at nøkler mangler (eldre innstillinger fra appen eller nettsiden)
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        antall = try c.decodeIfPresent(Int.self, forKey: .antall) ?? 5
        tody_samlet = try c.decodeIfPresent(Bool.self, forKey: .tody_samlet) ?? false
        standard = try c.decodeIfPresent([String: Int].self, forKey: .standard) ?? [:]
        vekt = try c.decodeIfPresent([String: Double].self, forKey: .vekt) ?? [:]
        topp = try c.decodeIfPresent(String.self, forKey: .topp) ?? "tavle"
        forste_stor = try c.decodeIfPresent(Bool.self, forKey: .forste_stor) ?? false
        spill = try c.decodeIfPresent([String: String].self, forKey: .spill) ?? [:]
    }

    static let kilder: [(key: String, name: String)] = [
        ("egen", "Egne (app, nettside, Påminnelser)"), ("epost", "E-post"), ("signal", "Signal"),
        ("whatsapp", "WhatsApp"), ("claude", "Chat med Claude"), ("dokument", "Dokumenter"),
        ("tody", "Husarbeid (Tody)"), ("annet", "Annet"),
    ]
    static let deler: [(key: String, name: String)] = [
        ("frist", "Frist"), ("hast", "Claudes vurdering av hast"), ("venting", "Hvor lenge den har ventet"),
    ]
    func std(_ kilde: String) -> Int { standard[kilde] ?? 3 }
    func w(_ del: String) -> Double { vekt[del] ?? 1 }
}

// MARK: - Score

/// Én del av den indre scoren, med forklaring.
struct ScorePart: Identifiable {
    let key: String          // viktighet, frist, hast, venting
    let title: String
    let detail: String
    let raw: Double          // poeng før vekt og justering
    let weight: Double       // fra innstillingene
    let adjust: Double       // Tors justering på denne oppgaven: 1, 0.5 eller 0
    var id: String { key }
    var points: Int { Int((raw * weight * adjust).rounded()) }
    var adjustable: Bool { key != "viktighet" }
}

extension Store {
    /// Husarbeid: Tody-oppgaver og stegene i kjedene (oppvask, klesvask, søppel).
    func isChore(_ t: TaskRow) -> Bool { t.id.hasPrefix("tody-") || t.id.hasPrefix("kjede-") }

    /// Hvor oppgaven kommer fra, brukt til standard viktighet.
    func kilde(_ t: TaskRow) -> String {
        if isChore(t) { return "tody" }
        if ["ios", "web", "paaminnelser"].contains(t.origin ?? "") { return "egen" }
        let k = (t.src?.first?.k ?? "").lowercased()
        if k.contains("e-post") || k.contains("epost") { return "epost" }
        if k.contains("signal") { return "signal" }
        if k.contains("whatsapp") { return "whatsapp" }
        if k.contains("chat") || k.contains("claude") { return "claude" }
        if k.contains("dokument") { return "dokument" }
        if k.contains("egen") { return "egen" }
        return "annet"
    }
    func kildeNavn(_ k: String) -> String { ListSettings.kilder.first { $0.key == k }?.name ?? k }

    /// Viktighet 1–5 (5 viktigst). Uten eget valg brukes standarden for kilden.
    func imp(_ t: TaskRow) -> Int { t.imp ?? settings.std(kilde(t)) }
    func prioritet(_ t: TaskRow) -> Prioritet { Prioritet(imp: imp(t)) }
    /// Ett klikk: hev (eller tilbake til normal hvis den alt er hevet).
    func hev(_ t: TaskRow) async { await setImp(t, prioritet(t) == .hevet ? 3 : 5) }
    /// Ett klikk: demp (eller tilbake til normal hvis den alt er dempet).
    func demp(_ t: TaskRow) async { await setImp(t, prioritet(t) == .dempet ? 3 : 1) }

    func scoreParts(_ t: TaskRow) -> [ScorePart] {
        let adj = t.score_juster ?? [:]
        var parts: [ScorePart] = []
        let i = imp(t)
        parts.append(ScorePart(key: "viktighet", title: "Prioritet: \(Prioritet(imp: i).navn)",
                               detail: t.imp != nil ? "Satt av deg." : "Standard for \(kildeNavn(kilde(t)).lowercased()).",
                               raw: Double(i * 10), weight: 1, adjust: 1))
        // Frist: ekte frist, eller forfallsdagen for husarbeid.
        if let f = isChore(t) ? dueOf(t) : t.frist {
            let k = Day.diff(f, today)
            let raw: Double = k <= 0 ? 20 : (k <= 2 ? 14 : (k <= 7 ? 7 : 0))
            let txt = k < 0 ? "Fristen har gått ut." : (k == 0 ? "Frist i dag." : "Frist \(Day.label(f, today: today).lowercased()).")
            parts.append(ScorePart(key: "frist", title: "Frist", detail: txt, raw: raw,
                                   weight: settings.w("frist"), adjust: adj["frist"] ?? 1))
        }
        if !isChore(t) {
            let h = min(20, max(0, t.hast ?? (t.i == 2 ? 15 : (t.i == 1 ? 8 : 0))))
            let raw = Double(h)
            let txt = "\(h) av 20. " + (h >= 14 ? "Jeg mener den haster." : (h >= 7 ? "Jeg mener den haster litt." : "Jeg mener den ikke haster."))
            parts.append(ScorePart(key: "hast", title: "Claudes vurdering av hast", detail: txt, raw: raw,
                                   weight: settings.w("hast"), adjust: adj["hast"] ?? 1))
            let start = String((t.created_at ?? today).prefix(10))
            let days = max(0, Day.diff(today, start))
            parts.append(ScorePart(key: "venting", title: "Har ventet", detail: days == 1 ? "1 dag." : "\(days) dager.",
                                   raw: min(10, Double(days) / 2), weight: settings.w("venting"), adjust: adj["venting"] ?? 1))
        }
        return parts
    }
    func score(_ t: TaskRow) -> Int { scoreParts(t).reduce(0) { $0 + $1.points } }

    /// Sorterer etter score. Rett etter at du har endret viktighet holdes rekkefølgen litt, så lista ikke hopper under fingeren.
    func ranked(_ list: [TaskRow]) -> [TaskRow] {
        // Scoren regnes ut én gang per oppgave, ikke i hver sammenligning – ellers hang lista (4.12.2026)
        let s = list.map { (t: $0, s: score($0)) }.sorted { x, y in
            if x.s != y.s { return x.s > y.s }
            return (x.t.created_at ?? "") < (y.t.created_at ?? "")
        }.map(\.t)
        guard let frozen = frozenOrder else { return s }
        let pos = Dictionary(frozen.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        return s.enumerated().sorted { (pos[$0.element.id] ?? 10_000 + $0.offset) < (pos[$1.element.id] ?? 10_000 + $1.offset) }.map(\.element)
    }
    func todoList() -> [TaskRow] {
        let open = openList()
        return ranked(settings.tody_samlet ? open : open.filter { !isChore($0) })
    }
    func choreList() -> [TaskRow] { settings.tody_samlet ? [] : ranked(openList().filter(isChore)) }

    // MARK: Listene i sidepanelet på den indre skjermen (Tor 1.12.2026)
    /// Utsatt til i morgen.
    func tomorrowList() -> [TaskRow] {
        let t1 = Day.add(today, 1)
        return tasks.filter { !isHist($0) && $0.done != true && $0.dropped != true && $0.snooze == t1 }
    }
    /// Utsatt lenger enn til i morgen, eller med startdato fram i tid.
    func laterList() -> [TaskRow] {
        let t1 = Day.add(today, 1)
        return tasks.filter { t in
            guard !isHist(t), t.done != true, t.dropped != true, (t.deleg ?? "").isEmpty else { return false }
            if let z = t.snooze, z > t1 { return true }
            if t.snooze == nil, let s = t.s, s > today { return true }
            return false
        }.sorted { dueOf($0) < dueOf($1) }
    }
    /// Det du har gjort i dag, nyeste først.
    func doneToday() -> [TaskRow] {
        tasks.filter { t in
            guard t.done == true, let at = t.done_at, let d = ISO8601DateFormatter.flex(at) else { return false }
            return Day.iso(d) == today
        }.sorted { ($0.done_at ?? "") > ($1.done_at ?? "") }
    }
    func projectList(_ k: String) -> [TaskRow] { ranked(openList().filter { ($0.p ?? "inn") == k && !isChore($0) }) }
    /// Kort kildetekst og symbol til radene på den brede skjermen.
    func kildeKort(_ t: TaskRow) -> (String, String)? {
        switch kilde(t) {
        case "epost": return ("E-post", "envelope")
        case "signal", "whatsapp": return (kilde(t) == "signal" ? "Signal" : "WhatsApp", "message")
        case "claude": return ("Claude", "sparkles")
        case "dokument": return ("Dokument", "doc.text")
        case "tody": return ("Tody", "house")
        case "egen": return ("Deg", "person")
        default: return nil
        }
    }

}


extension ISO8601DateFormatter {
    /// Leser tidspunkt fra Supabase, med eller uten brøkdeler av sekunder.
    /// Tor 5.12.2026: «Gjort» tok sekunder og lista hakket. Før ble en ny tolker laget for hver dato,
    /// tusenvis av ganger per opptegning (dagsmål, ajour-dato, merket). Nå gjenbrukes tolkerne og svarene.
    private static let medBrok: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f
    }()
    private static let utenBrok: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]; return f
    }()
    private static let flexLas = NSLock()
    private static var flexMinne: [String: Date?] = [:]
    static func flex(_ s: String) -> Date? {
        flexLas.lock(); defer { flexLas.unlock() }
        if let d = flexMinne[s] { return d }
        let d = medBrok.date(from: s) ?? utenBrok.date(from: s)
        if flexMinne.count > 20000 { flexMinne.removeAll() }
        flexMinne[s] = d
        return d
    }
}

/// Tors prioritet (Tor 3.12.2026): bare tre nivåer, hev eller demp med ett klikk.
/// Lagres i tasks.imp: dempet 1, normal 3, hevet 5 (gamle 2 og 4 leses som dempet og hevet).
enum Prioritet: Int, CaseIterable, Identifiable {
    case hevet = 5, normal = 3, dempet = 1
    var id: Int { rawValue }
    init(imp: Int) { self = imp >= 4 ? .hevet : (imp <= 2 ? .dempet : .normal) }
    var navn: String {
        switch self { case .hevet: return "Hevet"; case .normal: return "Normal"; case .dempet: return "Dempet" }
    }
    var symbol: String {
        switch self { case .hevet: return "arrow.up"; case .normal: return "minus"; case .dempet: return "arrow.down" }
    }
}
