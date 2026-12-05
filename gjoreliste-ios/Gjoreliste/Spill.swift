import Foundation
import UserNotifications
#if os(macOS)
import AppKit
#endif

// MARK: - Spill og eksperimenter (Tor 3.12.2026)
//
// Tor vil ha mer dopamin av å gjøre gjøremål, og vil teste hva som faktisk virker for ham.
// Hver spillfunksjon er et eksperiment med tommel opp/ned og en objektiv måling:
//  - Svar: en liten boble spør av og til «hjalp dette?» (maks én gang per eksperiment per dag, maks tre om dagen).
//  - Fortsatte: tok han en ny oppgave innen 10 minutter etter at det skjedde? Sammenlignes med vanlig.
//  - Dager med og uten: gull og kombo er på noen dager og av andre (fast per dag, likt på alle enheter),
//    så vi kan se om han lukker flere oppgaver de dagene de er på.
// Alt lagres i tabellen spill_logg. Innstillingene (Auto/På/Av) ligger i config-raden «gjoreliste-innstillinger».

enum Eksperiment: String, CaseIterable, Identifiable {
    case dagsmal, ajour, gull, kombo, sortering, merke
    var id: String { rawValue }

    var navn: String {
        switch self {
        case .dagsmal: return "Dagsmål: mer ut enn inn"
        case .ajour: return "Ajour-dato"
        case .gull: return "Gull ×3"
        case .kombo: return "Kombo"
        case .sortering: return "Sorteringsrunde"
        case .merke: return "Merke på ikonet"
        }
    }
    var symbol: String {
        switch self {
        case .dagsmal: return "arrow.down.right.circle"
        case .ajour: return "target"
        case .gull: return "sparkles"
        case .kombo: return "bolt.fill"
        case .sortering: return "rectangle.stack"
        case .merke: return "app.badge"
        }
    }
    var forklaring: String {
        switch self {
        case .dagsmal: return "Dagsmålet er det som kom inn i dag pluss en porsjon fra bunken, planlagt så du rekker fristene og møtene og blir ajour uten å drukne. Gjort og strøket teller likt. Av: 100 poeng som før."
        case .ajour: return "Datoen du er ajour med alt hvis du når dagsmålet hver dag (eller tidligere, hvis du allerede går fortere). Hver oppgave du gjør eller stryker flytter den nærmere."
        case .gull: return "Av og til (ca. hver åttende) gir en oppgave tredobbelt poeng."
        case .kombo: return "Tre eller flere oppgaver med under 10 minutter mellom gir bonus: +5, +10, +15, +20."
        case .sortering: return "Nye oppgaver fra Claude sorteres som kort: behold, i morgen eller stryk. 20 om gangen."
        case .merke: return "Et lite tall på app-ikonet med hvor mange oppgaver som er igjen til dagsmålet. Det synker for hver oppgave og forsvinner når målet er nådd. Aldri hele bunken. Krever at dagsmålet er på."
        }
    }
    /// Gull og kombo er på noen dager og av andre i Auto, så vi kan sammenligne dagene.
    var tilfeldig: Bool { self == .gull || self == .kombo }
}

/// Planen Supabase regner ut hver natt: hvor mye bunken skal ned i dag, og grensene for målet.
struct DagsmalPlan: Codable, Equatable {
    var dag: String
    var ned: Int
    var min: Int?
    var maks: Int?
    var ajour: String?
    static func lagret() -> DagsmalPlan? {
        guard let d = UserDefaults.standard.data(forKey: "dagsmalPlan") else { return nil }
        return try? JSONDecoder().decode(DagsmalPlan.self, from: d)
    }
}

struct SpillHendelse: Codable, Identifiable, Hashable {
    var id: String
    var at: String?
    var dag: String
    var eksperiment: String
    var hendelse: String          // utlost, spurt, svar, ignorert, runde
    var verdi: Int?
    var task_id: String?
}

/// Spørsmålet i boblen nederst.
struct Sporsmal: Identifiable, Equatable {
    let id = UUID()
    let eks: Eksperiment
    let tekst: String
}

/// Det et eksperiment har målt (for Innstillinger og Claudes søndagsrapport).
struct SpillStat {
    var opp = 0, ned = 0, ignorert = 0, utlost = 0
    var fortsatte: Double?        // andel av gangene det skjedde som ble fulgt av en ny oppgave innen 10 min
    var vanlig: Double?           // samme andel for alle oppgaver (sammenligning)
    var dagerPa = 0, dagerAv = 0
    var snittPa: Double?, snittAv: Double?
    var siste: [Int] = []         // svarene de siste dagene (1/-1), eldst først
}

enum SortValg { case behold, imorgen, stryk }

private func nn<T>(_ x: T?) -> Any { x.map { $0 as Any } ?? NSNull() }

extension Store {
    static let startSpill = "2026-12-03"
    /// Bonuspoeng som ikke er «noe gjort»: spillbonus, arkivert e-post og tom innboks i Brev.
    static func bareBonus(_ id: String) -> Bool { id.hasPrefix("spill-") || id.hasPrefix("brev-arkiv-") || id.hasPrefix("brev-tom-") }

    // MARK: På eller av

    func modus(_ e: Eksperiment) -> String { settings.spill[e.rawValue] ?? "auto" }

    func aktiv(_ e: Eksperiment, dag: String? = nil) -> Bool {
        switch modus(e) {
        case "av": return false
        case "pa": return true
        default:
            guard e.tilfeldig else { return true }
            // Fast for dagen og likt på alle enheter: på ca. 7 av 10 dager
            var h: UInt64 = 5381
            for b in "\(dag ?? today)-\(e.rawValue)".utf8 { h = (h &* 33) &+ UInt64(b) }
            return h % 10 < 7
        }
    }

    // MARK: Dagsmål og ajour

    /// Lokal dag (yyyy-MM-dd) for et tidspunkt fra databasen.
    func lokalDag(_ iso: String?) -> String? {
        guard let iso else { return nil }
        if let d = ISO8601DateFormatter.flex(iso) { return Day.isoHusket(d) }
        return String(iso.prefix(10))
    }
    /// Nye gjøremål en dag. Biter av en oppgave som er delt opp (origin «oppdelt») er ikke nye.
    func innPaDag(_ dag: String) -> Int { tasks.filter { !isChore($0) && $0.origin != "oppdelt" && lokalDag($0.created_at) == dag }.count }
    /// Gjøremål gjort eller strøket en dag (husarbeid er holdt utenfor, som i tilfanget).
    func lukket(on dag: String) -> Int {
        var n = 0
        for t in tasks where !isChore(t) {
            let log = t.log ?? []
            n += log.filter { $0 == dag }.count
            if (t.done == true || t.dropped == true), lokalDag(t.done_at) == dag, !log.contains(dag) { n += 1 }
        }
        // Svar på e-post i Brev teller som «ut» i dagsmålet (Tor 3.12.2026)
        n += wins.filter { $0.d == dag && $0.id.hasPrefix("brev-svar-") }.count
        return n
    }
    /// Dagens plan, hvis den gjelder i dag.
    var planIdag: DagsmalPlan? { dagsmalPlan.flatMap { $0.dag == today ? $0 : nil } }
    var dagsmal: Int {
        guard let p = planIdag else { return min(20, max(8, innPaDag(today) + 5)) }
        return min(p.maks ?? 20, max(p.min ?? 6, innPaDag(today) + p.ned))
    }

    /// Fremdriften mot dagsmålet, slik toppen viser den.
    func malStatus() -> (verdi: Int, mal: Int, tekst: String, nadd: Bool) {
        if aktiv(.dagsmal) {
            let l = lukket(on: today), m = dagsmal
            return (l, m, l >= m ? "Dagsmålet er nådd" : "\(m - l) oppgaver til dagsmålet", l >= m)
        }
        let p = todayStats().p
        return (p, goal, "\(goal - p) til dagsmålet", p >= goal)
    }

    var apneGjoremal: Int { tasks.filter { !isChore($0) && $0.done != true && $0.dropped != true && $0.e == nil }.count }

    /// Når er han ajour, ut fra inn og ut de siste sju dagene? nil = bunken vokser eller står stille.
    func ajourDato() -> String? {
        let dager = (0..<7).map { Day.add(today, -$0) }
        let inn = dager.reduce(0) { $0 + innPaDag($1) }
        let ut = dager.reduce(0) { $0 + lukket(on: $1) }
        // Datoen du er ajour hvis du når dagsmålet hver dag (planens porsjon flere ut enn inn), eller tidligere
        // hvis du allerede går fortere. Aldri «ta flere» – alltid en dato som rykker nærmere for hver oppgave (Tor 3.12.2026).
        let netto = max(Double(planIdag?.ned ?? 5), Double(ut - inn) / 7)
        let apne = apneGjoremal
        if apne == 0 { return today }
        return Day.add(today, Int((Double(apne) / netto).rounded(.up)))
    }
    func ajourTekst() -> String {
        if apneGjoremal == 0 { return "Ajour!" }
        guard let d = ajourDato() else { return "Ajour!" }
        let dt = Day.parse(d)
        let c = Calendar.current
        let mnd = ["jan", "feb", "mar", "apr", "mai", "jun", "jul", "aug", "sep", "okt", "nov", "des"][c.component(.month, from: dt) - 1]
        return "Ajour \(c.component(.day, from: dt)). \(mnd)"
    }

    // MARK: Når en oppgave lukkes: kombo og gull

    /// Kalles når Tor krysser av eller stryker selv. Gir bonuspoeng (lagret som en wins-rad) og tekst til angre-boblen.
    func spillVedLukk(_ t: TaskRow, gjort: Bool) async -> (bonus: Int, tekst: String?, winId: String?) {
        let na = Date()
        lukketTider = lukketTider.filter { na.timeIntervalSince($0) < 3600 } + [na]
        // Lengden på rekken der det er under 10 minutter mellom hver
        var k = 1
        for i in stride(from: lukketTider.count - 1, to: 0, by: -1) {
            if lukketTider[i].timeIntervalSince(lukketTider[i - 1]) <= 600 { k += 1 } else { break }
        }
        var bonus = 0
        var deler: [String] = []
        #if os(iOS)
        // Nedtellingen i Dynamic Island fra andre oppgave på rad (k = 2 gir bonus på neste)
        if k >= 2 && aktiv(.kombo) { KomboAktivitet.oppdater(k: k, poeng: todayStats().p) }
        #endif
        if k >= 3 && aktiv(.kombo) {
            let b = min(20, 5 * (k - 2))
            bonus += b
            deler.append("Kombo ×\(k) +\(b)")
            await loggSpill(.kombo, "utlost", verdi: k, task: t.id)
            if k == 3 { sporSenere(.kombo, "Kombo! Fikk det deg til å ta én til?") }
        }
        if gjort && !isChore(t) && aktiv(.gull) && Double.random(in: 0..<1) < 0.12 {
            let b = pts(t) * 2
            bonus += b
            deler.append("Gull ×3 +\(b)")
            await loggSpill(.gull, "utlost", verdi: b, task: t.id)
            sporSenere(.gull, "Gull ×3 på den! Ga det deg lyst til å ta flere?")
        }
        if aktiv(.dagsmal) && lukket(on: today) + 1 == dagsmal {
            sporSenere(.dagsmal, "Dagsmålet er nådd. Hjalp «mer ut enn inn» deg i dag?", sannsynlighet: 1)
        } else if aktiv(.merke) && aktiv(.dagsmal) && Double.random(in: 0..<1) < 0.3 {
            sporSenere(.merke, "Hjelper tallet på ikonet deg, eller maser det?", sannsynlighet: 1)
        } else if aktiv(.ajour) {
            sporSenere(.ajour, "Gir ajour-datoen deg driv, eller stresser den?", sannsynlighet: 0.25)
        }
        guard bonus > 0 else { return (0, nil, nil) }
        let id = "spill-" + UUID().uuidString.lowercased()
        let tekst = deler.joined(separator: " · ")
        wins.append(Win(id: id, d: today, pts: bonus))
        await iKo(.settInn("wins", id, ["id": id, "t": tekst, "d": today, "pts": bonus, "src": "spill"]))
        return (bonus, tekst, id)
    }

    // MARK: Merke på ikonet (Tor 5.12.2026)

    /// Hvor mange oppgaver som er igjen til dagsmålet. 0 = ikke noe merke (målet nådd, eller merket/dagsmålet er av).
    var merkeTall: Int {
        guard aktiv(.merke), aktiv(.dagsmal) else { return 0 }
        let s = malStatus()
        return max(0, s.mal - s.verdi)
    }

    /// Setter tallet på app-ikonet (iPhone) eller i Dock (Mac). Kalles hver gang lista endres.
    func oppdaterMerke() {
        let n = merkeTall
        #if os(iOS)
        let senter = UNUserNotificationCenter.current()
        if n > 0 && !UserDefaults.standard.bool(forKey: "merkeSpurt") {
            UserDefaults.standard.set(true, forKey: "merkeSpurt")
            senter.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in
                senter.setBadgeCount(n)
            }
        }
        senter.setBadgeCount(n)
        #elseif os(macOS)
        NSApp?.dockTile.badgeLabel = n > 0 ? "\(n)" : nil
        #endif
    }

    /// Når appen åpnes mens det står et tall på ikonet: loggføres, så vi ser om han fortsatte innen 10 min.
    func merkeVedAapning() async {
        let n = merkeTall
        guard n > 0 else { return }
        let sist = UserDefaults.standard.double(forKey: "merkeSistLogget")
        guard Date().timeIntervalSince1970 - sist > 1800 else { return }
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "merkeSistLogget")
        await loggSpill(.merke, "utlost", verdi: n)
    }

    // MARK: Logg og spørsmål

    func loggSpill(_ e: Eksperiment, _ hendelse: String, verdi: Int? = nil, task: String? = nil, data: [String: Any]? = nil) async {
        let id = "s" + UUID().uuidString.lowercased().prefix(18)
        let at = Day.nowISO()
        spillLogg.append(SpillHendelse(id: id, at: at, dag: today, eksperiment: e.rawValue, hendelse: hendelse, verdi: verdi, task_id: task))
        await iKo(.settInn("spill_logg", id, ["id": id, "at": at, "dag": today, "eksperiment": e.rawValue,
                                              "hendelse": hendelse, "verdi": nn(verdi), "task_id": nn(task), "data": nn(data)]))
    }

    /// Spør med en boble etter at angre-boblen er borte. Maks én gang per eksperiment per dag og tre spørsmål om dagen.
    func sporSenere(_ e: Eksperiment, _ tekst: String, sannsynlighet: Double = 0.6) {
        let idag = spillLogg.filter { $0.dag == today }
        guard !idag.contains(where: { $0.eksperiment == e.rawValue && ($0.hendelse == "spurt" || $0.hendelse == "svar") }),
              idag.filter({ $0.hendelse == "spurt" }).count < 3,
              sporsmal == nil,
              Double.random(in: 0..<1) < sannsynlighet else { return }
        let s = Sporsmal(eks: e, tekst: tekst)
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_400_000_000)
            guard let self, self.sporsmal == nil else { return }
            self.sporsmal = s
            await self.loggSpill(e, "spurt")
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            if self.sporsmal?.id == s.id {
                self.sporsmal = nil
                await self.loggSpill(e, "ignorert")
            }
        }
    }

    func svar(_ s: Sporsmal, _ v: Int) async {
        guard sporsmal?.id == s.id else { return }
        sporsmal = nil
        Haptikk.valg()
        await loggSpill(s.eks, "svar", verdi: v)
    }
    func lukkSporsmal() { sporsmal = nil }

    // MARK: Måling

    private func lukkeTider() -> [Date] {
        tasks.compactMap { t -> Date? in
            guard t.done == true || t.dropped == true, let a = t.done_at else { return nil }
            return ISO8601DateFormatter.flex(a)
        }.sorted()
    }

    func spillStat(_ e: Eksperiment) -> SpillStat {
        var s = SpillStat()
        let logg = spillLogg.filter { $0.eksperiment == e.rawValue }
        for h in logg {
            switch h.hendelse {
            case "svar": if (h.verdi ?? 0) > 0 { s.opp += 1 } else { s.ned += 1 }
            case "ignorert": s.ignorert += 1
            case "utlost", "runde": s.utlost += 1
            default: break
            }
        }
        // Svarene per dag de siste ti dagene (siste svar den dagen)
        var perDag: [String: Int] = [:]
        for h in logg where h.hendelse == "svar" { perDag[h.dag] = h.verdi }
        s.siste = perDag.keys.sorted().suffix(10).compactMap { perDag[$0] }
        // Fortsatte han innen 10 minutter?
        let tider = lukkeTider()
        func fulgt(_ d: Date) -> Bool { tider.contains { $0 > d.addingTimeInterval(5) && $0 <= d.addingTimeInterval(600) } }
        let utlost = logg.filter { $0.hendelse == "utlost" || $0.hendelse == "runde" }.compactMap { $0.at.flatMap(ISO8601DateFormatter.flex) }
        if !utlost.isEmpty { s.fortsatte = Double(utlost.filter(fulgt).count) / Double(utlost.count) }
        let start = ISO8601DateFormatter.flex(Self.startSpill + "T00:00:00Z") ?? Date()
        let alle = tider.filter { $0 >= start.addingTimeInterval(-14 * 86400) }
        if !alle.isEmpty { s.vanlig = Double(alle.filter(fulgt).count) / Double(alle.count) }
        // Dager med og uten (bare for de tilfeldige, fra start til i går)
        if e.tilfeldig {
            var pa: [Int] = [], av: [Int] = []
            var d = Self.startSpill
            while d < today {
                if aktiv(e, dag: d) { pa.append(lukket(on: d)) } else { av.append(lukket(on: d)) }
                d = Day.add(d, 1)
            }
            s.dagerPa = pa.count; s.dagerAv = av.count
            if !pa.isEmpty { s.snittPa = Double(pa.reduce(0, +)) / Double(pa.count) }
            if !av.isEmpty { s.snittAv = Double(av.reduce(0, +)) / Double(av.count) }
        }
        return s
    }

    // MARK: Sorteringsrunde

    static let egneKilder: Set<String> = ["ios", "web", "mac", "paaminnelser", "kjede"]

    func sorteringsListe() -> [TaskRow] {
        tasks.filter { t in
            t.sorteres == true && t.done != true && t.dropped != true && !isChore(t)
                && !Self.egneKilder.contains(t.origin ?? "")
        }
        .sorted { ($0.created_at ?? "") < ($1.created_at ?? "") }
    }

    /// Ett kort i sorteringsrunden. Returnerer oppgaven slik den var, så runden kan angre.
    @discardableResult
    func sorter(_ t: TaskRow, _ valg: SortValg) async -> TaskRow? {
        guard let cur = tasks.first(where: { $0.id == t.id }), let idx = tasks.firstIndex(where: { $0.id == t.id }) else { return nil }
        var n = cur
        n.sorteres = false
        var felt: [String: Any] = ["sorteres": false]
        switch valg {
        case .behold: break
        case .imorgen:
            n.snooze = Day.add(today, 1); felt["snooze"] = n.snooze
        case .stryk:
            n.dropped = true; n.done_at = Day.nowISO()
            felt["dropped"] = true; felt["done_at"] = n.done_at
        }
        tasks[idx] = n
        if valg == .stryk { Haptikk.suksess() } else { Haptikk.valg() }
        await iKo(.oppdater("tasks", n.id, felt))
        publishWidget()
        scheduleSync()
        return cur
    }

    /// Setter en oppgave tilbake slik den var før et kort ble sortert.
    func angreSortering(_ prev: TaskRow) async {
        guard let idx = tasks.firstIndex(where: { $0.id == prev.id }) else { return }
        tasks[idx] = prev
        Haptikk.valg()
        await iKo(.oppdater("tasks", prev.id, ["sorteres": true, "snooze": nn(prev.snooze),
                                               "dropped": prev.dropped ?? false, "done_at": nn(prev.done_at)]))
        publishWidget()
        scheduleSync()
    }

    func sorteringFerdig(sortert: Int, strøket: Int) async {
        guard sortert > 0 else { return }
        await loggSpill(.sortering, "runde", verdi: sortert, data: ["stroket": strøket])
        sporSenere(.sortering, "Var sorteringsrunden verdt det?", sannsynlighet: 1)
    }
}
