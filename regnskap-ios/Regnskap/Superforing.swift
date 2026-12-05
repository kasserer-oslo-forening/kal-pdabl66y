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
    /// Poeng i samme system som Gjøreliste (wins)
    @Published var poeng = RegnskapPoeng()
    @Published var dagsmalNaadd = false
    /// Måneden som nettopp ble à jour («yyyy-MM»), for feiring
    @Published var maanedFerdig: String?
    /// Kjøpet (med bilag) som klare linjer føres mot, fra fiken.kjop
    @Published var kjop: [Int: KjopInfo] = [:]
    private var henter = Set<Int>()
    /// Overføringer til klubbene som kontingentarket viste ikke er kontingent (annet beløp) – føres som vanlige linjer
    @Published var ikkeKontingent = Set<Int>()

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
        if !mangler.isEmpty { await lagreMangler() }
    }

    /// Utbetalinger uten bilag lagres i Supabase, så den daglige gjennomgangen kan lete etter kvitteringen
    /// i kasserer-e-posten og i meldingene (regnskap_mangler). Bare dataene om linja – ingen innlogging.
    func lagreMangler() async {
        guard let konto = valgt?.kontokode else { return }
        let liste: [[String: Any]] = linjer.filter { l in
            guard !l.ignorert, l.belop < 0, detaljer[l.id] != nil else { return false }
            if case .trenger = status(l) { return true }
            return false
        }.map { ["id": $0.id, "dato": $0.dato, "belop": $0.belop, "tekst": $0.tekst, "mottaker": $0.mottaker ?? $0.tittel] }
        _ = try? await API.rpc("regnskap_mangler_lagre", ["p_konto": konto, "p_linjer": liste])
    }

    func glem(_ id: Int) { detaljer[id] = nil }

    /// Fører en klar linje med ett trykk: «Legg til» eller betaling av registrert kjøp
    func utfor(_ l: Banklinje, _ h: Klarhandling) async throws {
        let pts = poengFor(l)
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
        gi(l, pts: pts)
        linjer.removeAll { $0.id == l.id }
        detaljer[l.id] = nil
    }

    func ignorer(_ l: Banklinje, _ ja: Bool) async throws {
        try await web.post("bank/bkbf/kontoutskriftAnalysertLinje/\(l.id)?ignorert=\(ja)")
        await last()
    }
}

/// Superføring: forsiden har måneden i fokus (designskissen, Tor 5.12.2026). Øverst neste måned å bli ferdig med
/// og året, så månedens linjer delt i økter (letteste først), og «Fortsett med <måned>» der tommelen hviler.
/// Alle linjene ligger bak «Alle linjer».
struct SuperforingView: View {
    @EnvironmentObject var web: FikenWeb
    @EnvironmentObject var store: Store
    @EnvironmentObject var m: SuperforingModell
    @State private var visInnlogging = false
    @State private var sti = NavigationPath()

    private var alleAktive: [Banklinje] { m.linjer.filter { !$0.ignorert } }
    /// Handlingene for hele året, letteste først (Tor 5.12.2026: store knapper som får meg i gang, ikke en statusrapport)
    private var handlinger: [OktStart] { Okttype.allCases.map { m.oktAlle($0) }.filter { !$0.tom } }
    private var henter: Int { alleAktive.filter { if case .henter = m.status($0) { return true }; return false }.count }
    /// «Start» åpner den letteste handlingen
    private var start: (() -> Void)? {
        guard let o = m.forsteHandling else { return nil }
        return { sti.append(o) }
    }

    var body: some View {
        NavigationStack(path: $sti) {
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

                    if !handlinger.isEmpty {
                        Section {
                            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                                ForEach(handlinger, id: \.type) { o in
                                    Button { sti.append(o) } label: {
                                        HandlingFlis(type: o.type, antall: m.antall(o))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .listRowBackground(Color.clear)
                            .listRowInsets(EdgeInsets())
                        } footer: {
                            if henter > 0 { Text("Henter Fikens forslag for \(henter) linjer …") }
                        }
                    } else if !m.laster && m.feil == nil && alleAktive.isEmpty && !m.kontoer.isEmpty {
                        ContentUnavailableView("Alt er ført", systemImage: "checkmark.circle",
                                               description: Text("Regnskapet er à jour."))
                            .listRowBackground(Color.clear)
                    }

                    if !m.linjer.isEmpty {
                        Section { AaretTopp() }

                        Section {
                            // Verdi-lenker, ikke lenker med innhold: stien er bundet til «sti», og en lenke med innhold
                            // ble kastet ut når en linje inni ble åpnet (Tor 5.12.2026: «flasher og tilbake til start»)
                            NavigationLink(value: SuperforingSide.bankavstemming) {
                                Label("Kontroll mot banksaldo", systemImage: "checkmark.seal")
                            }
                            NavigationLink(value: SuperforingSide.kurs) {
                                Label("Fakturer kurs og viderefakturering", systemImage: "paperplane")
                            }
                            NavigationLink(value: SuperforingSide.alleLinjer) {
                                LabeledContent {
                                    Text("\(alleAktive.count)")
                                } label: {
                                    Label("Alle linjer", systemImage: "list.bullet")
                                }
                            }
                        } header: {
                            Text("Før året kan lukkes")
                        } footer: {
                            Text("Regnskapet kan lukkes når alle linjene er ført, saldoen stemmer med banken og kursene er fakturert.")
                        }
                    }
                }
            }
            .navigationTitle("Superføring")
            .navigationSubtitle(m.laster ? "Henter fra Fiken …" : (m.valgt?.navn ?? ""))
            .navigationDestination(for: Banklinje.self) { BanklinjeView(linje: $0) }
            .navigationDestination(for: KontingentValg.self) { KontingentView(dato: $0.dato, linjer: $0.linjer) }
            .navigationDestination(for: SuperforingSide.self) { side in
                switch side {
                case .alleLinjer: AlleLinjerView(erKontingent: m.erKontingent)
                case .bankavstemming: BankavstemmingView()
                case .kurs: KursOversikt()
                }
            }
            .navigationDestination(for: OktStart.self) { s in
                OktView(start: s) { neste in
                    sti = NavigationPath()
                    if let neste { sti.append(neste) }
                }
            }
            .refreshable { await m.last(samleNye: true); await m.hentPoeng() }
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
                    if let start {
                        ToolbarItem(placement: .bottomBar) {
                            Button("Start", systemImage: "play.fill") { start() }
                                .buttonStyle(.borderedProminent)
                        }
                    }
                }
            }
            .sheet(isPresented: $visInnlogging) { FikenInnlogging { Task { await m.last(samleNye: true) } } }
            .sheet(isPresented: Binding(get: { m.maanedFerdig != nil && sti.isEmpty }, set: { if !$0 { m.maanedFerdig = nil } })) {
                if let f = m.maanedFerdig {
                    NavigationStack {
                        List {
                            MaanedFortInnhold(ym: f, linjer: m.poeng.linjerIDag) { neste in
                                m.maanedFerdig = nil
                                sti.append(neste)
                            }
                        }
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Ferdig") { m.maanedFerdig = nil } } }
                    }
                    .presentationDetents([.medium, .large])
                }
            }
            .task {
                if web.innlogget == nil { await web.sjekk(forny: true) }
                if web.innlogget == true, m.linjer.isEmpty { await m.last(samleNye: true) }
                await m.hentPoeng()
            }
            .onChange(of: m.valgt) { gammel, _ in if gammel != nil { m.detaljer = [:]; Task { await m.last() } } }
            .onChange(of: web.innlogget) { _, ny in if ny == true, m.linjer.isEmpty { Task { await m.last(samleNye: true) } } }
        }
    }

}

/// En stor handlingsknapp på forsiden, som smartlistene øverst i Påminnelser: symbol, antall, hva og hvordan
struct HandlingFlis: View {
    let type: Okttype
    let antall: Int
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top) {
                Image(systemName: type.symbol)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(type.farge, in: Circle())
                Spacer()
                Text("\(antall)").font(.title.bold()).monospacedDigit()
                    .contentTransition(.numericText(value: Double(antall)))
            }
            Text(type.tittel).font(.headline).lineLimit(2).multilineTextAlignment(.leading)
            Text(type.hva).font(.footnote).foregroundStyle(.secondary).lineLimit(3).multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
        .contentShape(RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .combine)
        .accessibilityHint("Starter med én linje om gangen")
    }
}

/// Alle linjene, som før: sortert etter hvor lite jobb de er, med søk, sveip og «Legg til alle klare»
struct AlleLinjerView: View {
    let erKontingent: (Banklinje) -> Bool
    @EnvironmentObject var m: SuperforingModell
    @State private var visLeggTilAlle = false
    @State private var sok = ""

    private func passer(_ l: Banklinje) -> Bool {
        sok.isEmpty || "\(l.tittel) \(l.tekst) \(belopTekst(abs(l.belop)))".localizedCaseInsensitiveContains(sok)
    }
    private var aktive: [Banklinje] { m.linjer.filter { !$0.ignorert && passer($0) && !erKontingent($0) } }
    private var klare: [Banklinje] { aktive.filter { m.status($0).erKlar } }
    private var medBilag: [Banklinje] { aktive.filter { m.status($0).harBilag } }
    private var andre: [Banklinje] { aktive.filter { !m.status($0).erKlar && !m.status($0).harBilag } }
    private var kontingentLinjer: [Banklinje] { m.linjer.filter { !$0.ignorert && passer($0) && erKontingent($0) } }
    private var ignorerte: [Banklinje] { m.linjer.filter { $0.ignorert && passer($0) } }

    var body: some View {
        List {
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
            if !kontingentLinjer.isEmpty {
                Section("Kontingent til klubbene (\(kontingentLinjer.count))") {
                    ForEach(kontingentLinjer) { l in NavigationLink(value: l) { LinjeRad(l: l, status: m.status(l)) } }
                }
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
        .navigationTitle("Alle linjer")
        .searchable(text: $sok, prompt: "Tekst eller beløp")
        .refreshable { await m.last(samleNye: true) }
        .toolbar {
            if !klare.isEmpty {
                ToolbarItem(placement: .bottomBar) {
                    Button("Legg til alle klare (\(klare.count))", systemImage: "checkmark.circle") { visLeggTilAlle = true }
                }
            }
        }
        .sheet(isPresented: $visLeggTilAlle) { LeggTilAlleView(kandidater: aktive) }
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

/// Det appen kobler en klar linje mot, så Tor kan se at det stemmer
struct Kobling {
    let navn: String
    /// «Kjøp» eller «Betaling av kjøp»
    let hva: String
    let dato: String?
    let belop: Double?
    let tekst: String
    /// Hva som stemmer (grønt) og hva som avviker (oransje)
    let sjekker: [(tekst: String, ok: Bool)]
}

extension SuperforingModell {
    func kobling(_ l: Banklinje) -> Kobling? {
        guard case .klar(let navn, let h) = status(l), let d = detaljer[l.id] else { return nil }
        let a = d["aktivtForslag"]
        switch h {
        case .leggTil:
            let e = a["eksisterendePosteringslinjeForslag"]
            let pl = e["bkbfPosteringLinjer"].a
            let sum = e["sumLinjer"].d
            let dato = pl.first?["dato"].s
            let tekst = pl.compactMap { $0["posteringTekst"].s }.filter { !$0.isEmpty }.joined(separator: " · ")
            return Kobling(navn: navn, hva: "Registrert kjøp", dato: dato, belop: sum, tekst: tekst, sjekker: [
                (abs((sum ?? 0) - l.belop) < 0.005 ? "Samme beløp" : "Annet beløp", abs((sum ?? 0) - l.belop) < 0.005),
                (dato == l.dato ? "Samme dato" : "Annen dato", dato == l.dato),
            ])
        case .betaling(_, let rest, _):
            let hd = a["handel"]
            let tekst = hd["linjer"].a.compactMap { $0["beskrivelse"].s }.filter { !$0.isEmpty }.joined(separator: " · ")
            let restOk = abs(rest - abs(l.belop)) < 0.005
            return Kobling(navn: navn, hva: "Ubetalt kjøp", dato: hd["dato"].s, belop: hd["totalBruttoNok"].d, tekst: tekst, sjekker: [
                (restOk ? "Beløpet dekker det som gjenstår" : "Gjenstår \(kr(rest))", restOk),
                (a["motpartSammenligning"]["kortForklaring"].s ?? "Samme mottaker", true),
            ])
        }
    }
}

/// «Legg til alle klare»: hver rad viser banklinjen og kjøpet den kobles mot, side om side,
/// så Tor kan kontrollere forslaget. Alle klare er med til Tor tar dem bort – også de som blir
/// klare mens arket er åpent (før ble de stående uten hake).
struct LeggTilAlleView: View {
    /// Linjene som kan bli klare (alt unntatt kontingent og ignorerte)
    let kandidater: [Banklinje]
    @EnvironmentObject var m: SuperforingModell
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var lukk
    @State private var fravalgt = Set<Int>()
    @State private var bekreft = false
    @State private var jobber = false
    @State private var ferdig = 0
    @State private var antall = 0
    @State private var feil: [String] = []

    private var klare: [Banklinje] { kandidater.filter { m.status($0).erKlar } }
    private var henter: Int { kandidater.filter { if case .henter = m.status($0) { return true }; return false }.count }
    private var valgte: [Banklinje] { klare.filter { !fravalgt.contains($0.id) } }

    var body: some View {
        NavigationStack {
            List {
                if henter > 0 {
                    Section {
                        HStack { ProgressView(); Text("Henter Fikens forslag for \(henter) linjer til …").foregroundStyle(.secondary) }
                    } footer: {
                        Text("Blir noen av dem klare, kommer de med i lista – avkrysset.")
                    }
                }
                Section {
                    ForEach(klare) { l in rad(l) }
                } header: {
                    Text("\(valgte.count) av \(klare.count) blir lagt til")
                } footer: {
                    Text("Øverst står banklinjen, under den kjøpet i Fiken den kobles mot. Trykk på sirkelen for å ta en linje ut, eller på linjen for å se hele forslaget med bilag.")
                }
                if jobber { Section { ProgressView(value: Double(ferdig), total: Double(max(antall, 1))) } }
                if !feil.isEmpty { Section("Feilet") { ForEach(feil, id: \.self) { Text($0).foregroundStyle(.red) } } }
            }
            .navigationTitle("Legg til alle klare")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: Banklinje.self) { BanklinjeView(linje: $0) }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Lukk") { lukk() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Legg til \(valgte.count)") { bekreft = true }.disabled(valgte.isEmpty || jobber)
                }
            }
            .confirmationDialog("Legge til \(valgte.count) linjer?", isPresented: $bekreft, titleVisibility: .visible) {
                Button("Legg til \(valgte.count)") { Task { await kjor() } }
                Button("Avbryt", role: .cancel) {}
            }
            .interactiveDismissDisabled(jobber)
        }
    }

    @ViewBuilder private func rad(_ l: Banklinje) -> some View {
        let med = !fravalgt.contains(l.id)
        HStack(alignment: .top, spacing: 12) {
            Button {
                if med { fravalgt.insert(l.id) } else { fravalgt.remove(l.id) }
            } label: {
                Image(systemName: med ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(med ? Color.accentColor : .secondary)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(med ? "Tas med – trykk for å ta ut" : "Tas ikke med – trykk for å ta med")
            .sensoryFeedback(.selection, trigger: med)

            NavigationLink(value: l) { KoblingVisning(l: l, k: m.kobling(l)) }
        }
        .opacity(med ? 1 : 0.55)
    }

    private func kjor() async {
        let liste = valgte
        jobber = true
        defer { jobber = false }
        ferdig = 0
        antall = liste.count
        feil = []
        for l in liste {
            guard case .klar(let navn, let h) = m.status(l) else { continue }
            do { try await m.utfor(l, h) } catch { feil.append("\(navn) \(kr(l.belop)): \(error.localizedDescription)") }
            ferdig += 1
        }
        let ok = ferdig - feil.count
        store.melding = feil.isEmpty ? "\(ok) linjer lagt til og kvittert ut." : "\(ok) lagt til, \(feil.count) feilet."
        if feil.isEmpty { lukk() }
    }
}

/// Banklinjen over kjøpet den kobles mot
struct KoblingVisning: View {
    let l: Banklinje
    let k: Kobling?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Label("Banken", systemImage: "building.columns").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Text(datoTekst(l.dato)).font(.caption).foregroundStyle(.secondary)
                }
                HStack(alignment: .firstTextBaseline) {
                    Text(l.tittel).lineLimit(2)
                    Spacer()
                    Text(kr(l.belop)).monospacedDigit()
                }
                if !l.tekst.isEmpty {
                    Text(l.tekst).font(.footnote).foregroundStyle(.secondary).lineLimit(3)
                }
            }
            if let k {
                Divider()
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline) {
                        Label(k.hva, systemImage: "doc.text").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Text(datoTekst(k.dato)).font(.caption).foregroundStyle(.secondary)
                    }
                    HStack(alignment: .firstTextBaseline) {
                        Text(k.navn).lineLimit(2)
                        Spacer()
                        Text(kr(k.belop)).monospacedDigit()
                    }
                    if !k.tekst.isEmpty {
                        Text(k.tekst).font(.footnote).foregroundStyle(.secondary).lineLimit(3)
                    }
                    HStack(spacing: 10) {
                        ForEach(k.sjekker.indices, id: \.self) { i in
                            let s = k.sjekker[i]
                            Label(s.tekst, systemImage: s.ok ? "checkmark" : "exclamationmark.triangle")
                                .foregroundStyle(s.ok ? .green : .orange)
                        }
                    }
                    .font(.caption)
                    .labelStyle(.titleAndIcon)
                }
            }
        }
        .padding(.vertical, 4)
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

/// Undersider i Superføring som åpnes med verdi-lenker (så de blir i stien)
enum SuperforingSide: Hashable { case alleLinjer, bankavstemming, kurs }

struct KontingentValg: Identifiable, Hashable {
    let dato: String
    let linjer: [Banklinje]
    var id: String { dato }
}
