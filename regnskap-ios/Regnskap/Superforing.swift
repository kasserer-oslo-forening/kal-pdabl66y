import SwiftUI

/// En banklinje i Superføring
struct Banklinje: Identifiable, Hashable {
    let id: Int
    let tittel: String
    let tekst: String
    let dato: String
    let belop: Double
    let ignorert: Bool
    let mottaker: String?
    let linjetype: String

    init(_ j: J) {
        id = j["id"].i ?? 0
        tittel = j["tittel"].s ?? ""
        tekst = j["tekst"].s ?? ""
        dato = j["besteDato"].s ?? j["dato"].s ?? ""
        belop = j["besteBelop"].d ?? j["linjeBelop"].d ?? 0
        ignorert = j["ignorert"].b
        mottaker = j["motpartInfo"]["tekst"].s
        linjetype = j["linjetype"].s ?? "overforing"
    }
}

struct Bankkontovalg: Identifiable, Hashable {
    let id: Int
    let navn: String
    let kontokode: String
    let nye: Int
}

/// Det ene trykket som fører en klar linje
enum Klarhandling: Hashable {
    /// «Legg til»: koble linjen til registrerte posteringslinjer
    case leggTil(ider: [Int])
    /// Registrer betaling av et kjøp som allerede er ført
    case betaling(handelId: Int, rest: Double, antallBetalinger: Int)
}

/// Hva appen mener om en linje, ut fra Fikens forslag
enum Linjestatus {
    case henter
    /// Fiken har funnet et registrert kjøp med samme beløp (og dato/leverandør): bare ett trykk
    case klar(navn: String, handling: Klarhandling)
    /// Fiken foreslår et registrert kjøp, men noe avviker – se over først
    case kobleSjekk(navn: String, ider: [Int], hvorfor: String)
    /// Fiken har funnet bilaget i innboksen
    case bilag(dokument: J, hvorfor: String)
    /// Betaling av et kjøp som allerede er registrert, men noe avviker
    case betaling(navn: String, handling: Klarhandling, hvorfor: String)
    /// Ingen forslag – trenger Tor
    case trenger

    var erKlar: Bool { if case .klar = self { return true }; return false }
    var harBilag: Bool { if case .bilag = self { return true }; return false }
    var erBetaling: Bool { if case .betaling = self { return true }; return false }

    static func fra(_ d: J, linje: Banklinje) -> Linjestatus {
        let a = d["aktivtForslag"]
        switch a["_t"].s ?? "" {
        case "forslagTilEksisterendePosteringslinje":
            let e = a["eksisterendePosteringslinjeForslag"]
            let ider = e["bkbfPosteringLinjer"].a.compactMap { $0["id"].i }
            let navn = e["evtKontakt"]["navn"].s ?? d["motpartInfo"]["tekst"].s ?? "registrert kjøp"
            let likBelop = abs((e["sumLinjer"].d ?? 0) - linje.belop) < 0.005
            let likDato = a["datoTreff"].s == "PERFEKT_LIKHET"
            if likBelop && likDato && !ider.isEmpty { return .klar(navn: navn, handling: .leggTil(ider: ider)) }
            return .kobleSjekk(navn: navn, ider: ider, hvorfor: likBelop ? "Annen dato" : "Annet beløp")
        case "nyBetalingForNyHandel" where a["innboksDel"].finnes:
            let f = ["belopSammenligning", "datoSammenligning"].compactMap { a[$0]["kortForklaring"].s }.joined(separator: " · ")
            return .bilag(dokument: a["innboksDel"]["dokument"], hvorfor: f)
        case "nyBetalingTilEksisterendeHandel":
            let h = a["handel"]
            guard let id = h["id"].i else { return .trenger }
            let navn = a["motpartSammenligning"]["forslagMotpart"]["tekst"].s ?? d["motpartInfo"]["tekst"].s ?? "registrert kjøp"
            let handling = Klarhandling.betaling(handelId: id, rest: h["restbelopNok"].d ?? 0,
                                                 antallBetalinger: h["ikkeAnnullerteBetalingerMotSammeKonto"].a.count)
            let belopOk = a["belopSammenligning"]["treff"].s == "PERFEKT_LIKHET" && abs((h["restbelopNok"].d ?? 0) - abs(linje.belop)) < 0.005
            let motpartOk = (a["motpartSammenligning"]["treff"].s ?? "").hasPrefix("PERFEKT")
            if belopOk && motpartOk { return .klar(navn: navn, handling: handling) }
            let hvorfor = ["belopSammenligning", "motpartSammenligning", "datoSammenligning"]
                .compactMap { a[$0]["kortForklaring"].s }.joined(separator: " · ")
            return .betaling(navn: navn, handling: handling, hvorfor: hvorfor)
        default:
            return .trenger
        }
    }
}

/// Henter og husker Superføring-data, så listen er rask å gå inn og ut av
@MainActor
final class SuperforingModell: ObservableObject {
    @Published var kontoer: [Bankkontovalg] = []
    @Published var valgt: Bankkontovalg?
    @Published var linjer: [Banklinje] = []
    @Published var detaljer: [Int: J] = [:]
    @Published var laster = false
    @Published var feil: String?
    private var henter = Set<Int>()

    let web = FikenWeb.delt

    func status(_ l: Banklinje) -> Linjestatus {
        guard let d = detaljer[l.id] else { return .henter }
        return Linjestatus.fra(d, linje: l)
    }

    func last(samleNye: Bool = false) async {
        guard web.innlogget == true, !laster else { return }
        laster = true
        defer { laster = false }
        feil = nil
        do {
            if kontoer.isEmpty {
                let k = try await web.get("bank/bkbf/kontoer")
                kontoer = k.a.compactMap { j in
                    guard let id = j["bankkontoId"].i, !j["bankkontoInfo"]["inaktiv"].b else { return nil }
                    return Bankkontovalg(id: id, navn: j["kontonavn"].s ?? j["bankkontoInfo"]["navn"].s ?? "Konto",
                                         kontokode: j["kontokode"].s ?? j["bankkontoInfo"]["kontokode"].s ?? "",
                                         nye: j["antallNyeLinjer"].i ?? 0)
                }
                if valgt == nil { valgt = kontoer.first { $0.kontokode == "1920:10001" } ?? kontoer.first }
            }
            guard let konto = valgt else { return }
            if samleNye { _ = try? await web.post("bank/bkbf/samleNyeKontoutskriftlinjer?bankkonto=\(konto.id)") }
            var alle: [Banklinje] = []
            var side = 0
            while side < 20 {
                let s = try await web.get("bank/bkbf/linjer?bankkonto=\(konto.id)&inkluderBehandlet=false&inkluderIgnorert=true&nyesteForst=false&pageNumber=\(side)")
                let nye = s["data"].a.map(Banklinje.init)
                alle += nye
                if nye.isEmpty || alle.count >= (s["totalResults"].i ?? 0) { break }
                side += 1
            }
            linjer = alle
        } catch {
            feil = error.localizedDescription
        }
        Task { await hentForslag() }
    }

    /// Henter Fikens forslag for alle linjene, fire om gangen
    func hentForslag() async {
        let mangler = linjer.filter { !$0.ignorert && detaljer[$0.id] == nil && !henter.contains($0.id) }.map(\.id)
        henter.formUnion(mangler)
        await withTaskGroup(of: (Int, J?).self) { g in
            var i = 0
            func neste() {
                guard i < mangler.count else { return }
                let id = mangler[i]
                i += 1
                g.addTask { [web] in (id, try? await web.get("bank/bkbf/linjer/\(id)")) }
            }
            for _ in 0..<4 { neste() }
            for await (id, d) in g {
                if let d { detaljer[id] = d }
                henter.remove(id)
                neste()
            }
        }
    }

    func glem(_ id: Int) { detaljer[id] = nil }

    /// Fører en klar linje med ett trykk: «Legg til» eller betaling av registrert kjøp
    func utfor(_ l: Banklinje, _ h: Klarhandling) async throws {
        switch h {
        case .leggTil(let ider):
            let pl = ider.map(String.init).joined(separator: ",")
            try await web.post("bank/bkbf/kontoutskrift?cmd=knyttKontoutskriftlinjeTilFlerePosteringslinjer&kal=\(l.id)&posteringslinjer=\(pl)&sjekkAtAlleErISammePostering=true")
        case .betaling(let handelId, let rest, let antall):
            guard let konto = valgt else { return }
            let belop = abs(l.belop)
            try await web.post("handel/\(handelId)?cmd=nyBetaling", [
                "avrunde": false,
                "totaltAntallBetalingerKontroll": antall,
                "delbetaling": [
                    "kontoutskriftAnalysertLinje": l.id,
                    "kontokode": konto.kontokode,
                    "dato": l.dato,
                    "dekkerHeleBelopet": belop >= rest - 0.005,
                    "handelValutaBelop": belop,
                ] as [String: Any],
            ])
        }
        linjer.removeAll { $0.id == l.id }
        detaljer[l.id] = nil
    }

    func ignorer(_ l: Banklinje, _ ja: Bool) async throws {
        try await web.post("bank/bkbf/kontoutskriftAnalysertLinje/\(l.id)?ignorert=\(ja)")
        await last()
    }
}

/// Superføring – som i Fiken, men på telefonen: linjene sortert etter hvor lite jobb de er.
struct SuperforingView: View {
    @EnvironmentObject var web: FikenWeb
    @EnvironmentObject var store: Store
    @EnvironmentObject var m: SuperforingModell
    @State private var visInnlogging = false
    @State private var visLeggTilAlle = false
    @State private var sok = ""

    private func passer(_ l: Banklinje) -> Bool {
        sok.isEmpty || "\(l.tittel) \(l.tekst) \(belopTekst(abs(l.belop)))".localizedCaseInsensitiveContains(sok)
    }
    private var alleAktive: [Banklinje] { m.linjer.filter { !$0.ignorert && passer($0) } }
    /// Overføringer til klubbene (kontingent) samles per dag og føres mot månedsarket
    private func erKontingent(_ l: Banklinje) -> Bool {
        l.belop < 0 && !m.status(l).erKlar &&
            (l.tekst.lowercased().contains("til: klubb") || l.tittel.lowercased().contains("klubb"))
    }
    private var kontingent: [KontingentValg] {
        Dictionary(grouping: alleAktive.filter(erKontingent), by: \.dato)
            .map { KontingentValg(dato: $0.key, linjer: $0.value) }
            .sorted { $0.dato > $1.dato }
    }
    private var aktive: [Banklinje] { alleAktive.filter { !erKontingent($0) } }
    private var klare: [Banklinje] { aktive.filter { m.status($0).erKlar } }
    private var medBilag: [Banklinje] { aktive.filter { m.status($0).harBilag } }
    private var andre: [Banklinje] { aktive.filter { !m.status($0).erKlar && !m.status($0).harBilag } }
    private var ignorerte: [Banklinje] { m.linjer.filter { $0.ignorert && passer($0) } }

    var body: some View {
        NavigationStack {
            List {
                if web.innlogget != true {
                    Section {
                        Button { visInnlogging = true } label: {
                            Label("Logg inn på Fiken", systemImage: "person.crop.circle.badge.checkmark")
                        }
                    } footer: {
                        Text("Superføring hentes fra Fiken med din vanlige Fiken-innlogging. Bruk e-post og passord (Google-innlogging virker ikke inne i apper), og kryss av for «Husk meg».")
                    }
                } else {
                    if let f = m.feil { Section { Text(f).foregroundStyle(.red) } }
                    if m.linjer.isEmpty && !m.laster && m.feil == nil {
                        ContentUnavailableView("Alt er ført", systemImage: "checkmark.circle").listRowBackground(Color.clear)
                    }
                    if !kontingent.isEmpty {
                        Section {
                            ForEach(kontingent) { k in
                                NavigationLink(value: k) {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text("Kontingent \(datoTekst(k.dato))")
                                            Text("\(k.linjer.count) klubber").font(.subheadline).foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Text(kr(k.linjer.reduce(0) { $0 + $1.belop })).monospacedDigit()
                                    }
                                }
                            }
                        } header: {
                            Text("Kontingent til klubbene (\(kontingent.count))")
                        } footer: {
                            Text("Føres mot månedsarket på Google Disk, med arket som bilag.")
                        }
                    }
                    if !klare.isEmpty {
                        Section {
                            ForEach(klare) { rad($0) }
                        } header: {
                            Text("Klare – bare legg til (\(klare.count))")
                        } footer: {
                            Text("Fiken har funnet et registrert kjøp med samme beløp. Ett trykk fører linjen.")
                        }
                    }
                    if !medBilag.isEmpty {
                        Section("Bilag funnet (\(medBilag.count))") { ForEach(medBilag) { rad($0) } }
                    }
                    if !andre.isEmpty {
                        Section("Trenger deg (\(andre.count))") { ForEach(andre) { rad($0) } }
                    }
                    if !ignorerte.isEmpty {
                        Section("Ignorert") {
                            ForEach(ignorerte) { l in
                                NavigationLink(value: l) { LinjeRad(l: l, status: .trenger).opacity(0.5) }
                                    .swipeActions(edge: .trailing) {
                                        Button { Task { try? await m.ignorer(l, false) } } label: { Label("Vis igjen", systemImage: "eye") }
                                    }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Superføring")
            .navigationSubtitle(m.laster ? "Henter fra Fiken …" : (m.valgt?.navn ?? ""))
            .navigationDestination(for: Banklinje.self) { BanklinjeView(linje: $0) }
            .navigationDestination(for: KontingentValg.self) { KontingentView(dato: $0.dato, linjer: $0.linjer) }
            .searchable(text: $sok, prompt: "Tekst eller beløp")
            .refreshable { await m.last(samleNye: true) }
            .toolbar {
                if web.innlogget == true {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            if m.kontoer.count > 1 {
                                Picker("Bankkonto", selection: $m.valgt) {
                                    ForEach(m.kontoer) { k in
                                        Text(k.nye > 0 ? "\(k.navn) (\(k.nye))" : k.navn).tag(Bankkontovalg?.some(k))
                                    }
                                }
                                Divider()
                            }
                            Button("Logg ut av Fiken", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                                Task { await web.loggUt() }
                            }
                        } label: {
                            Label("Bankkonto", systemImage: "building.columns")
                        }
                    }
                    if !klare.isEmpty {
                        ToolbarItem(placement: .bottomBar) {
                            Button("Legg til alle klare (\(klare.count))", systemImage: "checkmark.circle") { visLeggTilAlle = true }
                                .buttonStyle(.borderedProminent)
                        }
                    }
                }
            }
            .sheet(isPresented: $visInnlogging) { FikenInnlogging { Task { await m.last(samleNye: true) } } }
            .sheet(isPresented: $visLeggTilAlle) { LeggTilAlleView(linjer: klare) }
            .task {
                if web.innlogget == nil { await web.sjekk() }
                if web.innlogget == true, m.linjer.isEmpty { await m.last(samleNye: true) }
            }
            .onChange(of: m.valgt) { gammel, _ in if gammel != nil { m.detaljer = [:]; Task { await m.last() } } }
            .onChange(of: web.innlogget) { _, ny in if ny == true, m.linjer.isEmpty { Task { await m.last(samleNye: true) } } }
        }
    }

    @ViewBuilder private func rad(_ l: Banklinje) -> some View {
        NavigationLink(value: l) { LinjeRad(l: l, status: m.status(l)) }
            .swipeActions(edge: .trailing) {
                Button { Task { try? await m.ignorer(l, true) } } label: { Label("Ignorer", systemImage: "eye.slash") }
                    .tint(.gray)
            }
            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                if case .klar(_, let h) = m.status(l) {
                    Button { Task { try? await m.utfor(l, h) } } label: {
                        Label(h.etikett, systemImage: "checkmark")
                    }
                    .tint(.green)
                }
            }
    }
}

struct LinjeRad: View {
    let l: Banklinje
    let status: Linjestatus

    private var hint: (String, Color)? {
        switch status {
        case .henter: nil
        case .klar(let navn, let h): ("\(h.etikett): \(navn)", .green)
        case .kobleSjekk(let navn, _, let hvorfor): ("\(navn)? \(hvorfor)", .orange)
        case .bilag(let d, _): ("Bilag: \(d["beskrivelse"].s.flatMap { $0.isEmpty ? nil : $0 } ?? d["navn"].s ?? "")", .blue)
        case .betaling(let navn, _, let h): ("Betaling til \(navn)? \(h)", .orange)
        case .trenger: nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text(l.tittel).lineLimit(1)
                Spacer()
                Text(kr(l.belop)).monospacedDigit().foregroundStyle(l.belop > 0 ? .green : .primary)
            }
            HStack {
                if let h = hint {
                    Text(h.0).foregroundStyle(h.1).lineLimit(1)
                } else {
                    Text(l.tekst).lineLimit(1)
                }
                Spacer()
                Text(datoTekst(l.dato))
            }
            .font(.subheadline).foregroundStyle(.secondary)
        }
    }
}

/// «Legg til alle klare»: viser hva som kobles, så Tor kan ta bort det han vil se på selv
struct LeggTilAlleView: View {
    let linjer: [Banklinje]
    @EnvironmentObject var m: SuperforingModell
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var lukk
    @State private var valgt = Set<Int>()
    @State private var bekreft = false
    @State private var jobber = false
    @State private var ferdig = 0
    @State private var feil: [String] = []

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(linjer) { l in
                        if case .klar(let navn, _) = m.status(l) {
                            Button {
                                if valgt.contains(l.id) { valgt.remove(l.id) } else { valgt.insert(l.id) }
                            } label: {
                                HStack {
                                    Image(systemName: valgt.contains(l.id) ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(valgt.contains(l.id) ? Color.accentColor : .secondary)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(navn).foregroundStyle(.primary)
                                        Text("\(datoTekst(l.dato)) · \(l.tekst)").font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                    Spacer()
                                    Text(kr(l.belop)).monospacedDigit().foregroundStyle(.primary)
                                }
                            }
                        }
                    }
                } footer: {
                    Text("Hver linje føres mot det registrerte kjøpet Fiken har funnet, med samme beløp – «Legg til» eller betaling av kjøpet, som i Fiken.")
                }
                if jobber { Section { ProgressView(value: Double(ferdig), total: Double(max(valgt.count, 1))) } }
                if !feil.isEmpty { Section("Feilet") { ForEach(feil, id: \.self) { Text($0).foregroundStyle(.red) } } }
            }
            .navigationTitle("Legg til alle klare")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Lukk") { lukk() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Legg til \(valgt.count)") { bekreft = true }.disabled(valgt.isEmpty || jobber)
                }
            }
            .confirmationDialog("Legge til \(valgt.count) linjer?", isPresented: $bekreft, titleVisibility: .visible) {
                Button("Legg til \(valgt.count)") { Task { await kjor() } }
                Button("Avbryt", role: .cancel) {}
            }
            .onAppear { valgt = Set(linjer.map(\.id)) }
            .interactiveDismissDisabled(jobber)
        }
    }

    private func kjor() async {
        jobber = true
        defer { jobber = false }
        ferdig = 0
        feil = []
        for l in linjer where valgt.contains(l.id) {
            guard case .klar(let navn, let h) = m.status(l) else { continue }
            do { try await m.utfor(l, h) } catch { feil.append("\(navn) \(kr(l.belop)): \(error.localizedDescription)") }
            ferdig += 1
        }
        let ok = ferdig - feil.count
        store.melding = feil.isEmpty ? "\(ok) linjer lagt til og kvittert ut." : "\(ok) lagt til, \(feil.count) feilet."
        if feil.isEmpty { lukk() }
    }
}

extension Klarhandling {
    var etikett: String {
        switch self {
        case .leggTil: "Legg til"
        case .betaling: "Betaling"
        }
    }
}

struct KontingentValg: Identifiable, Hashable {
    let dato: String
    let linjer: [Banklinje]
    var id: String { dato }
}
