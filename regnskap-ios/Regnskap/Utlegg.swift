import SwiftUI

// Utlegg og utbetalinger (0.12, Tor 5.12.2026: «Sjekk før 4. mars da, og sjekk både kortkonto og driftskonto …
// Lag så en egen side i appen for alle disse manglende utbetalingene så jeg kan se det på en mer oversiktlig måte»).
//
// Kravene (utlegg og videresendte fakturaer folk har bedt foreningen betale) ligger i public.regnskap_utlegg,
// fylt fra kasserer-e-posten. Siden henter ALLE banklinjer i år fra driftskontoen og kortkontoen (også ferdig førte)
// med Fiken-innloggingen og sjekker selv hva som er betalt: samme mottaker (navn eller kontonummer) og samme beløp,
// eller flere krav fra samme person betalt samlet. To betalinger av samme beløp til samme mottaker = «Betalt to ganger?».

struct Utlegg: Decodable, Identifiable, Hashable {
    let id: Int
    let person: String
    let mottaker: String
    let konto: String?
    let dato: String
    let belop: Double
    let beskrivelse: String
    let type: String
    let belop_fra: String
    let epost_trad: String?
    let gruppe: String?
    let merknad: String?
    let betalt_dato: String?
    let betalt_belop: Double?
    let markert_betalt: String?
    /// Betales fra en konto som ikke er i Fiken (Tor 5.12.2026: Stigen og Snapa i Klubb Banenor)
    let annen_konto: String?
}

/// Hva siden fant for ett krav
struct UtleggTreff: Hashable {
    enum Tilstand: Hashable { case betalt, betaltToGanger, ikkeBetalt, markertBetalt, annenKonto }
    var tilstand: Tilstand
    var linje: Banklinje?
    var ekstra: Banklinje?
    /// Betalt samlet med andre krav (sum)
    var samlet: Double?
}

enum UtleggSjekk {
    static func sifre(_ s: String?) -> String { (s ?? "").filter(\.isNumber) }

    static func gjelder(_ l: Banklinje, _ u: Utlegg) -> Bool {
        let tekst = "\(l.tittel) \(l.tekst) \(l.mottaker ?? "")".lowercased()
        if tekst.contains(u.mottaker.lowercased()) { return true }
        // Første og siste navn (banken skriver av og til «Grøndal», e-posten «Grondal»)
        let deler = u.mottaker.lowercased().split(separator: " ")
        if deler.count >= 2, let f = deler.first, let e = deler.last, tekst.contains(f), tekst.contains(e) { return true }
        let k = sifre(u.konto)
        return k.count == 11 && sifre(l.tekst).contains(k)
    }

    static func dag(_ s: String) -> Date? { ISO8601DateFormatter.dato.date(from: String(s.prefix(10))) }

    /// Linja kan være betalingen: utgående, og tidligst ti dager før kravet kom (folk sender kvitteringen etterpå)
    static func mulig(_ l: Banklinje, _ u: Utlegg) -> Bool {
        guard l.belop < 0, let ld = dag(l.dato), let ud = dag(u.dato) else { return false }
        return ld >= ud.addingTimeInterval(-10 * 86400) && gjelder(l, u)
    }

    static func sjekk(krav: [Utlegg], linjer: [Banklinje]) -> [Int: UtleggTreff] {
        var brukt = Set<Int>()
        var svar: [Int: UtleggTreff] = [:]
        let sortert = krav.sorted { ($0.dato, $0.id) < ($1.dato, $1.id) }
        let ut = linjer.filter { $0.belop < 0 }.sorted { $0.dato < $1.dato }
        // 1) Samme beløp
        for u in sortert {
            if let l = ut.first(where: { !brukt.contains($0.id) && mulig($0, u) && abs(abs($0.belop) - u.belop) < 0.01 }) {
                brukt.insert(l.id)
                svar[u.id] = .init(tilstand: .betalt, linje: l)
            }
        }
        // 2) Flere krav fra samme mottaker betalt samlet (samme gruppe, ellers alle som gjenstår før linja)
        for u in sortert where svar[u.id] == nil {
            let rest = sortert.filter { svar[$0.id] == nil && $0.mottaker == u.mottaker }
            for l in ut where !brukt.contains(l.id) && mulig(l, u) {
                let kandidater = rest.filter { ($0.gruppe != nil && $0.gruppe == u.gruppe) || (u.gruppe == nil && $0.dato <= l.dato) }
                let sum = kandidater.reduce(0) { $0 + $1.belop }
                if kandidater.count > 1, abs(abs(l.belop) - sum) < 0.01 {
                    brukt.insert(l.id)
                    for k in kandidater { svar[k.id] = .init(tilstand: .betalt, linje: l, samlet: sum) }
                    break
                }
            }
        }
        // 3) Betalt to ganger? Ny utgående linje til samme mottaker med (nesten) samme beløp innen 60 dager
        for u in sortert {
            guard var t = svar[u.id], let l = t.linje, t.samlet == nil, let ld = dag(l.dato) else { continue }
            if let to = ut.first(where: { !brukt.contains($0.id) && $0.id != l.id && gjelder($0, u)
                && abs(abs($0.belop) - u.belop) < 1 && (dag($0.dato).map { abs($0.timeIntervalSince(ld)) < 60 * 86400 } ?? false) }) {
                brukt.insert(to.id)
                t.tilstand = .betaltToGanger
                t.ekstra = to
                svar[u.id] = t
            }
        }
        // 4) Resten: ikke betalt (eller Tor har sagt at det er betalt, eller det betales fra en konto utenfor Fiken)
        for u in sortert where svar[u.id] == nil {
            svar[u.id] = .init(tilstand: u.markert_betalt != nil ? .markertBetalt : u.annen_konto != nil ? .annenKonto : .ikkeBetalt)
        }
        return svar
    }

    /// Uten banklinjer (ikke logget inn i Fiken): bruk gjennomgangen som står i databasen
    static func fraDatabasen(_ krav: [Utlegg]) -> [Int: UtleggTreff] {
        Dictionary(uniqueKeysWithValues: krav.map { u in
            (u.id, UtleggTreff(tilstand: u.markert_betalt != nil ? .markertBetalt
                               : u.betalt_dato == nil && u.annen_konto != nil ? .annenKonto
                               : u.betalt_dato != nil ? (u.merknad?.contains("to ganger") == true ? .betaltToGanger : .betalt) : .ikkeBetalt))
        })
    }
}

extension ISO8601DateFormatter {
    static let dato: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withFullDate]
        return f
    }()
}

@MainActor
final class UtleggModell: ObservableObject {
    @Published var krav: [Utlegg] = []
    @Published var treff: [Int: UtleggTreff] = [:]
    @Published var linjer: [Banklinje] = []
    @Published var sjekketMotBanken = false
    @Published var laster = false
    @Published var feil: String?

    var ikkeBetalt: [Utlegg] { krav.filter { treff[$0.id]?.tilstand == .ikkeBetalt } }
    var toGanger: [Utlegg] { krav.filter { treff[$0.id]?.tilstand == .betaltToGanger } }
    var betalt: [Utlegg] { krav.filter { t in treff[t.id].map { $0.tilstand == .betalt || $0.tilstand == .markertBetalt } ?? false } }
    var annenKonto: [Utlegg] { krav.filter { treff[$0.id]?.tilstand == .annenKonto } }
    var sumIkkeBetalt: Double { ikkeBetalt.reduce(0) { $0 + $1.belop } }

    func last(web: FikenWeb, kontoer: [Bankkontovalg]) async {
        laster = true
        defer { laster = false }
        feil = nil
        do {
            krav = try JSONDecoder().decode([Utlegg].self, from: try await API.rpc("regnskap_utlegg"))
        } catch {
            feil = error.localizedDescription
            return
        }
        treff = UtleggSjekk.fraDatabasen(krav)
        guard web.innlogget == true else { return }
        // Alle linjer i driftskontoen og kortkontoen, også de som er ført
        var alle: [Banklinje] = []
        do {
            var valg = kontoer.filter { ["1920:10001", "1920:10002"].contains($0.kontokode) }
            if valg.isEmpty {
                valg = try await web.get("bank/bkbf/kontoer").a
                    .map { Bankkontovalg(id: $0["bankkontoId"].i ?? 0, navn: $0["bankkontoInfo"]["navn"].s ?? "",
                                         kontokode: $0["bankkontoInfo"]["kontokode"].s ?? "", nye: 0) }
                    .filter { ["1920:10001", "1920:10002"].contains($0.kontokode) }
            }
            for k in valg {
                var side = 0, antall = 0
                while side < 40 {
                    let s = try await web.get("bank/bkbf/linjer?bankkonto=\(k.id)&inkluderBehandlet=true&inkluderIgnorert=true&nyesteForst=false&pageNumber=\(side)")
                    let nye = s["data"].a.map(Banklinje.init)
                    alle += nye
                    antall += nye.count
                    if nye.isEmpty || antall >= (s["totalResults"].i ?? 0) { break }
                    side += 1
                }
            }
            linjer = alle
            treff = UtleggSjekk.sjekk(krav: krav, linjer: alle)
            sjekketMotBanken = true
        } catch {
            feil = "Fikk ikke hentet banklinjene: \(error.localizedDescription). Viser gjennomgangen fra databasen."
        }
    }

    func marker(_ u: Utlegg, betalt: Bool) async {
        _ = try? await API.rpc("regnskap_utlegg_marker", ["p_id": u.id, "p_betalt": betalt])
        if let data = try? await API.rpc("regnskap_utlegg"), let nye = try? JSONDecoder().decode([Utlegg].self, from: data) {
            krav = nye
        }
        treff[u.id] = sjekketMotBanken ? UtleggSjekk.sjekk(krav: krav, linjer: linjer)[u.id] : UtleggSjekk.fraDatabasen(krav)[u.id]
    }
}

/// Raden i Oversikt
struct UtleggOversiktRad: View {
    @ObservedObject var m: UtleggModell
    var body: some View {
        let n = m.ikkeBetalt.count, d = m.toGanger.count
        RadInnhold(prikk: n + d > 0 ? .orange : (m.krav.isEmpty ? .gray : .green),
                   tittel: "Utlegg og utbetalinger",
                   under: m.krav.isEmpty ? (m.laster ? "Sjekker …" : "Ingen utlegg registrert")
                       : n + d == 0 ? "Alle \(m.krav.count) er betalt"
                       : [n > 0 ? "\(n) ikke betalt" : nil, d > 0 ? "\(d) betalt to ganger?" : nil].compactMap { $0 }.joined(separator: " · "),
                   underFarge: n + d > 0 ? .orange : .secondary,
                   belop: n > 0 ? m.sumIkkeBetalt : nil)
    }
}

/// Siden
struct UtleggView: View {
    @EnvironmentObject var web: FikenWeb
    @EnvironmentObject var sm: SuperforingModell
    @EnvironmentObject var store: Store
    @ObservedObject var m: UtleggModell

    private var personer: [(navn: String, krav: [Utlegg])] {
        Dictionary(grouping: m.betalt, by: \.person).map { ($0.key, $0.value.sorted { $0.dato < $1.dato }) }.sorted { $0.navn < $1.navn }
    }

    var body: some View {
        List {
            if web.innlogget != true {
                Section {
                    Label("Logg inn på Fiken i Superføring for å sjekke mot banken nå", systemImage: "person.crop.circle.badge.exclamationmark")
                } footer: {
                    Text("Til da vises gjennomgangen fra 5. desember.")
                }
            }
            if let f = m.feil { Section { Text(f).foregroundStyle(.red) } }

            if !m.ikkeBetalt.isEmpty {
                Section {
                    ForEach(m.ikkeBetalt) { u in
                        NavigationLink(value: u) {
                            RadInnhold(prikk: .orange, tittel: u.person,
                                       under: "\(u.beskrivelse) · bedt om \(kortDato(u.dato))", underFarge: .orange, belop: u.belop)
                        }
                        .swipeActions(edge: .leading, allowsFullSwipe: true) {
                            Button("Betalt", systemImage: "checkmark") { marker(u) }.tint(.green)
                        }
                    }
                } header: {
                    Text("Ikke betalt · \(kr(m.sumIkkeBetalt))")
                } footer: {
                    Text("Fant ingen utbetaling til mottakeren med dette beløpet i driftskontoen eller kortkontoen. Sveip til høyre hvis den er betalt på en annen måte.")
                }
            }

            if !m.toGanger.isEmpty {
                Section {
                    ForEach(m.toGanger) { u in
                        NavigationLink(value: u) {
                            let t = m.treff[u.id]
                            RadInnhold(prikk: .orange, tittel: u.mottaker,
                                       under: "\(u.beskrivelse) · betalt \(kortDato(t?.linje?.dato ?? u.betalt_dato)) og \(t?.ekstra.map { kortDato($0.dato) } ?? "senere")",
                                       underFarge: .orange, belop: u.belop)
                        }
                    }
                } header: {
                    Text("Betalt to ganger?")
                } footer: {
                    Text("To utbetalinger av samme beløp til samme mottaker. Sjekk om det er samme regning, og be om pengene tilbake.")
                }
            }

            if !m.annenKonto.isEmpty {
                Section {
                    ForEach(m.annenKonto) { u in
                        NavigationLink(value: u) {
                            RadInnhold(prikk: .gray, tittel: u.person,
                                       under: "\(u.beskrivelse) · bedt om \(kortDato(u.dato))", belop: u.belop)
                        }
                    }
                } header: {
                    Text("Betales fra en annen konto")
                } footer: {
                    Text("Kontoen er ikke i Fiken, så appen kan ikke se betalingen.")
                }
            }

            if !personer.isEmpty {
                Section {
                    ForEach(personer, id: \.navn) { p in
                        NavigationLink {
                            UtleggPersonView(navn: p.navn, krav: p.krav, m: m)
                        } label: {
                            RadInnhold(prikk: .green, tittel: p.navn,
                                       under: "\(p.krav.count) utlegg · siste betalt \(kortDato(p.krav.compactMap { m.treff[$0.id]?.linje?.dato ?? $0.betalt_dato }.max()))",
                                       belop: p.krav.reduce(0) { $0 + $1.belop })
                        }
                    }
                } header: {
                    Text("Betalt i år")
                }
            }
        }
        .navigationTitle("Utlegg")
        .navigationSubtitle(undertittel)
        .navigationDestination(for: Utlegg.self) { UtleggDetaljView(u: $0, m: m) }
        .refreshable { await m.last(web: web, kontoer: sm.kontoer) }
        .overlay {
            if m.krav.isEmpty && m.laster { ProgressView("Sjekker banklinjene …") }
        }
        .task { if m.krav.isEmpty || !m.sjekketMotBanken { await m.last(web: web, kontoer: sm.kontoer) } }
    }

    private var undertittel: String {
        if m.laster { return "Sjekker banklinjene …" }
        let bedt = m.krav.reduce(0) { $0 + $1.belop }
        return "Bedt om \(kr(bedt)) i år · \(m.sjekketMotBanken ? "sjekket mot banken nå" : "fra gjennomgangen 5.12.")"
    }

    private func marker(_ u: Utlegg) {
        Task {
            await m.marker(u, betalt: true)
            store.vis(.init(tekst: "Markert som betalt") { await m.marker(u, betalt: false) })
        }
    }
}

/// Alle betalte utlegg for én person
struct UtleggPersonView: View {
    let navn: String
    let krav: [Utlegg]
    @ObservedObject var m: UtleggModell
    var body: some View {
        List {
            Section {
                ForEach(krav) { u in
                    NavigationLink(value: u) {
                        let t = m.treff[u.id]
                        RadInnhold(prikk: .green, tittel: u.beskrivelse,
                                   under: t?.tilstand == .markertBetalt ? "Bedt om \(kortDato(u.dato)) · markert som betalt"
                                       : "Bedt om \(kortDato(u.dato)) · betalt \(kortDato(t?.linje?.dato ?? u.betalt_dato))",
                                   belop: u.belop)
                    }
                }
            } footer: {
                Text("Bedt om \(kr(krav.reduce(0) { $0 + $1.belop })) · betalt \(kr(krav.reduce(0) { $0 + $1.belop }))")
            }
        }
        .navigationTitle(navn)
    }
}

/// Ett krav: hva det gjelder, hva banken viser og hva du kan gjøre
struct UtleggDetaljView: View {
    let u: Utlegg
    @ObservedObject var m: UtleggModell
    @EnvironmentObject var store: Store
    @Environment(\.openURL) private var openURL

    var body: some View {
        let t = m.treff[u.id]
        List {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(kr(u.belop)).font(.largeTitle.weight(.semibold)).monospacedDigit()
                    Text(status(t)).foregroundStyle(farge(t))
                }
                .padding(.vertical, 4)
            }
            Section {
                LabeledContent("Gjelder", value: u.beskrivelse)
                LabeledContent("Bedt om av", value: u.person)
                if u.mottaker != u.person { LabeledContent("Betales til", value: u.mottaker) }
                LabeledContent("Bedt om", value: datoTekst(u.dato))
                if let k = u.konto {
                    LabeledContent("Kontonummer", value: k)
                        .contextMenu { Button("Kopier", systemImage: "doc.on.doc") { UIPasteboard.general.string = UtleggSjekk.sifre(k) } }
                }
                if u.belop_fra == "betaling" {
                    Text("Beløpet er hentet fra utbetalingen, ikke fra kvitteringen.").font(.footnote).foregroundStyle(.secondary)
                }
                if let n = u.merknad { Text(n).font(.footnote).foregroundStyle(.secondary) }
            }
            if let l = t?.linje {
                Section {
                    NavigationLink(value: l) { BanklinjeTreff(linje: l) }
                    if let e = t?.ekstra { NavigationLink(value: e) { BanklinjeTreff(linje: e) } }
                } header: {
                    Text(t?.ekstra != nil ? "Utbetalingene" : "Utbetalingen")
                } footer: {
                    if let s = t?.samlet { Text("Betalt samlet med andre utlegg: \(kr(s)).") }
                }
            }
            Section {
                if let tr = u.epost_trad, let url = URL(string: "https://mail.google.com/mail/?authuser=kasserer@oslo.lokmann.no#all/\(tr)") {
                    Button("Åpne e-posten", systemImage: "envelope") { openURL(url) }
                }
                if let k = u.konto, t?.tilstand == .ikkeBetalt {
                    Button("Kopier kontonummeret", systemImage: "doc.on.doc") { UIPasteboard.general.string = UtleggSjekk.sifre(k) }
                }
                if t?.tilstand == .ikkeBetalt {
                    Button("Marker som betalt", systemImage: "checkmark.circle") {
                        Task {
                            await m.marker(u, betalt: true)
                            store.vis(.init(tekst: "Markert som betalt") { await m.marker(u, betalt: false) })
                        }
                    }
                } else if t?.tilstand == .markertBetalt {
                    Button("Ikke betalt likevel", systemImage: "arrow.uturn.backward") { Task { await m.marker(u, betalt: false) } }
                }
            }
        }
        .navigationTitle(u.person)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func status(_ t: UtleggTreff?) -> String {
        switch t?.tilstand {
        case .betalt: return "Betalt \(datoTekst(t?.linje?.dato ?? u.betalt_dato))"
        case .betaltToGanger: return "Betalt to ganger? \(kortDato(t?.linje?.dato ?? u.betalt_dato)) og \(t?.ekstra.map { kortDato($0.dato) } ?? "senere")"
        case .markertBetalt: return "Markert som betalt av deg"
        case .annenKonto: return u.annen_konto ?? "Betales fra en annen konto"
        default: return "Ikke betalt – ingen utbetaling funnet"
        }
    }

    private func farge(_ t: UtleggTreff?) -> Color {
        switch t?.tilstand {
        case .betalt, .markertBetalt: return .green
        case .annenKonto: return .secondary
        default: return .orange
        }
    }
}
