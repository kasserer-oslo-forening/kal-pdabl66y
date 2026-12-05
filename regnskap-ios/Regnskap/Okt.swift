import SwiftUI

// Superføring som økter (Tor 5.12.2026): forsiden er en arbeidsliste, ikke en dump av alle linjene.
// Én linje om gangen, eldst først, med poeng i samme system som Gjøreliste (wins-tabellen),
// dagsmål, rekke og en milepæl per måned som blir à jour.

/// Typene økter, sortert etter hvor lite jobb linjene er
enum Okttype: String, Hashable, CaseIterable {
    case klare, bilag, inn, trenger

    var tittel: String {
        switch self {
        case .klare: "Godkjenn klare linjer"
        case .bilag: "Før med bilag"
        case .inn: "Innbetalinger"
        case .trenger: "Finn manglende bilag"
        }
    }
    var hva: String {
        switch self {
        case .klare: "Kjøpet finnes – bare se over og godkjenn"
        case .bilag: "Bilaget er funnet, også kontingent – sjekk og registrer"
        case .inn: "Koble til faktura eller før som inntekt"
        case .trenger: "Søk i e-post og meldinger, eller lagre som utkast"
        }
    }
    var symbol: String {
        switch self {
        case .klare: "checkmark"
        case .bilag: "doc.text.fill"
        case .inn: "arrow.down"
        case .trenger: "magnifyingglass"
        }
    }
    var farge: Color {
        switch self {
        case .klare: .green
        case .bilag: .blue
        case .inn: .teal
        case .trenger: .orange
        }
    }
    /// Poeng per linje: vanskeligere linjer gir mer
    var poeng: Int {
        switch self {
        case .klare: 5
        case .bilag, .inn: 10
        case .trenger: 20
        }
    }
    /// Omtrent hvor lang tid en linje tar
    var sekunder: Int {
        switch self {
        case .klare: 10
        case .bilag: 45
        case .inn: 60
        case .trenger: 120
        }
    }
}

extension OktStart {
    var tom: Bool { ider.isEmpty && kontingent.isEmpty }
}

struct OktStart: Hashable {
    let type: Okttype
    let ider: [Int]
    /// Kontingentutbetalinger (datoer) som føres mot månedsarket før linjene – samme bilag for flere klubber
    var kontingent: [String] = []
}

/// Poengene fra databasen (regnskap_poeng)
struct RegnskapPoeng: Decodable, Equatable {
    var poengIDag = 0
    var linjerIDag = 0
    var allePoengIDag = 0
    var linjerTotalt = 0
    var besteDag = 0
    var rekke = 0

    static let dagsmal = 10

    static func send(_ hendelse: String = "status", id: String? = nil, tekst: String? = nil, pts: Int = 0) async throws -> RegnskapPoeng {
        var body: [String: Any] = ["p_hendelse": hendelse, "p_pts": pts]
        if let id { body["p_id"] = id }
        if let tekst { body["p_tekst"] = tekst }
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return try d.decode(RegnskapPoeng.self, from: try await API.rpc("regnskap_poeng", body))
    }
}

/// Dagens dato i Norge, «yyyy-MM-dd»
func idagTekst() -> String {
    let k = Calendar.current.dateComponents([.year, .month, .day], from: Date())
    return String(format: "%04d-%02d-%02d", k.year ?? 0, k.month ?? 0, k.day ?? 0)
}

func maanedTekst(_ ym: String?) -> String {
    guard let ym, let d = dag(ym + "-01") else { return "" }
    return d.formatted(.dateTime.month(.wide).year().locale(Locale(identifier: "nb_NO")))
}

/// Måneden før, som «yyyy-MM»
func forrigeMaaned(_ ym: String) -> String? {
    guard let d = dag(ym + "-01"), let f = Calendar.current.date(byAdding: .month, value: -1, to: d) else { return nil }
    let k = Calendar.current.dateComponents([.year, .month], from: f)
    return String(format: "%04d-%02d", k.year ?? 0, k.month ?? 0)
}

extension SuperforingModell {
    /// Den eldste måneden som ikke er ført («yyyy-MM»)
    var eldsteMaaned: String? { linjer.filter { !$0.ignorert }.map { String($0.dato.prefix(7)) }.min() }
    func igjenI(_ ym: String) -> Int { linjer.filter { !$0.ignorert && $0.dato.hasPrefix(ym) }.count }

    func poengFor(_ l: Banklinje) -> Int {
        switch status(l) {
        case .klar: Okttype.klare.poeng
        case .bilag, .kobleSjekk, .betaling: Okttype.bilag.poeng
        default: Okttype.trenger.poeng
        }
    }

    func hentPoeng() async {
        if let p = try? await RegnskapPoeng.send() { poeng = p }
    }

    /// Gir poeng for en ført linje (vises med en gang, lagres i bakgrunnen), og bonus når en måned blir à jour
    func gi(_ l: Banklinje, pts: Int) {
        poeng.poengIDag += pts
        poeng.allePoengIDag += pts
        poeng.linjerIDag += 1
        poeng.linjerTotalt += 1
        let mnd = String(l.dato.prefix(7))
        let foerDagsmal = poeng.linjerIDag == RegnskapPoeng.dagsmal
        if foerDagsmal { dagsmalNaadd = true }
        Task {
            if let p = try? await RegnskapPoeng.send("linje", id: "\(l.id)", tekst: "Førte \(l.tittel) (\(kr(l.belop))) i Regnskap", pts: pts) {
                poeng = p
            }
            if foerDagsmal, let p = try? await RegnskapPoeng.send("bonus", id: "dagsmal-\(idagTekst())",
                                                                  tekst: "Dagsmålet i Regnskap", pts: 25) { poeng = p }
            // Linjen tas ut av lista rett etter at den er ført
            try? await Task.sleep(for: .milliseconds(300))
            if igjenI(mnd) == 0 {
                maanedFerdig = mnd
                if let p = try? await RegnskapPoeng.send("bonus", id: "mnd-\(mnd)", tekst: "\(maanedTekst(mnd).capitalized) er ført i Regnskap", pts: 50) {
                    poeng = p
                }
            }
        }
    }
}

// MARK: Toppen på forsiden

/// Raden for én økt på forsiden: farget prikk, tittel, forklaring og antall
struct OktRad: View {
    let type: Okttype
    let antall: Int
    var body: some View {
        OktRadInnhold(farge: type.farge, tittel: type.tittel, under: type.hva, antall: antall)
    }
}

struct OktRadInnhold: View {
    let farge: Color
    let tittel: String
    let under: String
    let antall: Int
    var body: some View {
        HStack(spacing: 12) {
            Circle().fill(farge).frame(width: 10, height: 10).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(tittel)
                Text(under).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Text("\(antall)").foregroundStyle(.secondary).monospacedDigit()
        }
    }
}

// MARK: Én linje om gangen

struct OktView: View {
    let start: OktStart
    var fortsett: (OktStart?) -> Void

    @EnvironmentObject var m: SuperforingModell
    @EnvironmentObject var store: Store
    @Environment(\.accessibilityReduceMotion) var redusert
    @Environment(\.horizontalSizeClass) var bredde

    @State private var i = 0
    @State private var fort = 0
    @State private var hoppet = 0
    @State private var optjent = 0
    @State private var jobber = false
    @State private var feil: String?
    @State private var pluss: Int?
    @State private var startMaaned: String?
    @State private var bonusGitt = false
    /// Hvor langt vi er kommet i kontingentutbetalingene (de kommer før linjene)
    @State private var k = 0

    private var ider: [Int] { start.ider }
    private var kSteg: [String] { start.kontingent }
    private var linje: Banklinje? { i < ider.count ? m.linjer.first { $0.id == ider[i] } : nil }
    private var tittel: String {
        let alle = kSteg.count + ider.count
        let her = k < kSteg.count ? k + 1 : kSteg.count + i + 1
        return "\(min(her, alle)) av \(alle)"
    }
    private func kontingentLinjer(_ dato: String) -> [Banklinje] {
        m.linjer.filter { !$0.ignorert && $0.dato == dato && m.erKontingent($0) }
    }

    var body: some View {
        // Indre skjerm: linjene i økta til venstre, linja til høyre (skillet ved bretten)
        if bredde == .regular && k >= kSteg.count && i < ider.count {
            HStack(spacing: 0) {
                oktListe.frame(maxWidth: .infinity)
                Divider()
                side.frame(maxWidth: .infinity)
            }
        } else {
            side
        }
    }

    /// Linjene i økta, med den du står på uthevet. Trykk hopper dit.
    private var oktListe: some View {
        List {
            Section(start.type.tittel) {
                ForEach(Array(ider.enumerated()), id: \.element) { n, id in
                    if let l = m.linjer.first(where: { $0.id == id }) {
                        Button { withAnimation(.snappy) { i = n } } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(l.tittel).lineLimit(1)
                                    Text(datoTekst(l.dato)).font(.footnote).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(kr(l.belop)).monospacedDigit()
                            }
                        }
                        .foregroundStyle(.primary)
                        .listRowBackground(n == i ? Color(.systemGray4) : nil)
                    }
                }
            }
        }
    }

    private var side: some View {
        Group {
            if k < kSteg.count {
                // Kontingent: én utbetaling = flere klubber med samme bilag (månedsarket)
                let dato = kSteg[k]
                KontingentView(dato: dato, linjer: kontingentLinjer(dato)) { n in
                    fort += n
                    withAnimation(redusert ? .default : .snappy) { k += 1 }
                    hoppForbiBorte()
                }
                .id(dato)
                .navigationTitle(tittel)
                .navigationSubtitle("Kontingent \(datoTekst(dato)) · \(fort) ført")
                .toolbar {
                    ToolbarItem(placement: .bottomBar) {
                        Button("Hopp over", systemImage: "forward") {
                            hoppet += 1
                            withAnimation(redusert ? .default : .snappy) { k += 1 }
                            hoppForbiBorte()
                        }
                    }
                }
            } else if let l = linje {
                if case .klar = m.status(l) {
                    klarSide(l)
                } else {
                    BanklinjeView(linje: l, okt: OktKobling(tittel: tittel) { pts in
                        if let pts { belonn(pts) } else { hopp() }
                    })
                    .id(l.id)
                    .toolbar { hoppKnapp }
                }
            } else {
                OktFerdig(type: start.type, fort: fort, hoppet: hoppet, optjent: optjent, startMaaned: startMaaned, fortsett: fortsett)
            }
        }
        .overlay(alignment: .top) {
            if pluss != nil {
                Label("Ført", systemImage: "checkmark")
                    .font(.headline)
                    .foregroundStyle(.green)
                    .padding(.horizontal, 14).padding(.vertical, 6)
                    .background(.regularMaterial, in: Capsule())
                    .transition(redusert ? .opacity : .move(edge: .top).combined(with: .opacity))
                    .padding(.top, 8)
            }
        }
        .toolbar(.hidden, for: .tabBar)   // fokus: fanelinja ut av søylen mens økta pågår
        .sensoryFeedback(.success, trigger: fort)
        .sensoryFeedback(.impact(weight: .light), trigger: hoppet)
        .onAppear {
            if startMaaned == nil { startMaaned = m.eldsteMaaned }
            hoppForbiBorte()
        }
        .onChange(of: m.linjer) { _, _ in hoppForbiBorte() }
    }

    // Klare linjer (designskissen): beløpet stort, bilaget synlig, hva den føres mot og på hvilken konto.
    // Godkjenn øverst i søylen (bekreft-plassen), Hopp over nederst. Ingen «…»-meny.
    @ViewBuilder private func klarSide(_ l: Banklinje) -> some View {
        let k = m.kobling(l)
        let kj = m.kjop[l.id]
        List {
            // Banklinja som fakta (samme mønster som Banklinje-siden, 0.15)
            Section {
                BanklinjeTopp(linje: l, motpart: k?.navn ?? l.mottaker, bank: m.valgt?.navn)
            } header: {
                Text("Banklinja")
            } footer: {
                Text("Fra nettbanken – kan ikke endres.")
            }

            Section("Bilaget") {
                if let url = kj?.url, !url.isEmpty {
                    BilagMiniatyr(sti: url, navn: kj?.filnavn ?? "Bilag")
                } else if let f = m.bilagFil(l) {
                    BilagMiniatyr(sti: f.sti, navn: f.navn)
                } else if kj == nil {
                    HStack { ProgressView(); Text("Henter bilaget …").foregroundStyle(.secondary) }
                } else {
                    Label("Kjøpet har ikke bilag i Fiken", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
            }

            // Det banklinja kobles til: et kjøp som allerede er registrert i Fiken (grå = allerede ført)
            Section {
                FastFelt(etikett: l.belop < 0 ? "Registrert kjøp" : "Registrert salg", verdi: [k?.hva, kj?.dato.map { datoTekst($0) } ?? k?.dato.map { datoTekst($0) }]
                    .compactMap { $0 }.joined(separator: " "))
                if let tekst = kj?.beskrivelse ?? k?.tekst, !tekst.isEmpty {
                    FastFelt(etikett: "Beskrivelse", verdi: tekst)
                }
                if let konto = kj?.konto {
                    LabeledContent {
                        HStack(spacing: 6) {
                            KontoMerke(kode: konto)
                            if let n = kj?.kontonavn { Text(n).foregroundStyle(.secondary) }
                        }
                    } label: { Text("Konto").foregroundStyle(.secondary) }
                    KontoAdvarsel(konto: Konto(kode: konto, navn: kj?.kontonavn), inntekt: l.belop > 0)
                }
                if let k {
                    ForEach(k.sjekker.indices, id: \.self) { n in
                        let s = k.sjekker[n]
                        Label(s.tekst, systemImage: s.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .font(.subheadline)
                            .foregroundStyle(s.ok ? .green : .orange)
                    }
                }
            } header: {
                HStack(spacing: 6) {
                    Image(systemName: "link.circle.fill")
                    Text(l.belop < 0 ? "Kobles til registrert kjøp" : "Kobles til registrert salg")
                }
                .foregroundStyle(.blue).font(.subheadline.weight(.semibold)).textCase(nil)
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Godkjenn kobler banklinja til \(l.belop < 0 ? "kjøpet" : "salget") og kvitterer den ut. Ingenting nytt føres, og \(l.belop < 0 ? "kjøpet" : "salget") endres ikke.")
                    if let g = kj?.ganger, g > 1 { Text("\(kj?.leverandor ?? "Leverandøren") er ført slik \(g) ganger før.") }
                }
            }

            Section {
                Button("Ignorer linjen", systemImage: "eye.slash") {
                    Task { try? await m.ignorer(l, true); hopp(teller: false) }
                }
                .foregroundStyle(.secondary)
            }
            if let feil { Section { Text(feil).foregroundStyle(.red) } }
        }
        .id(l.id)
        .task(id: l.id) { await m.hentKjop(l) }
        .navigationTitle(tittel)
        .navigationSubtitle(undertittel)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button { Task { await godkjenn(l) } } label: {
                    if jobber { ProgressView() } else { Label("Godkjenn", systemImage: "checkmark") }
                }
                .disabled(jobber)
            }
            hoppKnapp
        }
    }

    private var undertittel: String { "\(start.type.tittel) · \(fort) ført" }

    @ToolbarContentBuilder private var hoppKnapp: some ToolbarContent {
        ToolbarItem(placement: .bottomBar) {
            Button("Hopp over", systemImage: "forward") { hopp() }
                .disabled(jobber)
        }
    }

    private func godkjenn(_ l: Banklinje) async {
        guard case .klar(_, let h) = m.status(l) else { return }
        jobber = true
        defer { jobber = false }
        feil = nil
        let pts = m.poengFor(l)
        do {
            try await m.utfor(l, h)   // gir poengene
            belonn(pts)
        } catch {
            feil = error.localizedDescription
        }
    }

    private func belonn(_ pts: Int) {
        fort += 1
        optjent += pts
        withAnimation(redusert ? .default : .spring(response: 0.35, dampingFraction: 0.6)) { pluss = pts }
        Task {
            try? await Task.sleep(for: .seconds(1.1))
            withAnimation { pluss = nil }
        }
        neste()
    }

    private func hopp(teller: Bool = true) {
        if teller { hoppet += 1 }
        neste()
    }

    private func neste() {
        withAnimation(redusert ? .default : .snappy) { i += 1 }
        hoppForbiBorte()
    }

    /// Hopper forbi linjer som er ført et annet sted eller ikke er klare lenger for denne økta
    private func hoppForbiBorte() {
        while k < kSteg.count && kontingentLinjer(kSteg[k]).isEmpty { k += 1 }
        while i < ider.count && m.linjer.first(where: { $0.id == ider[i] && !$0.ignorert }) == nil { i += 1 }
        // Bonus for en hel økt med minst fem førte linjer
        if k >= kSteg.count, i >= ider.count, fort >= 5, !bonusGitt {
            bonusGitt = true
            let id = "okt-\(Int(Date().timeIntervalSince1970))"
            Task { if let p = try? await RegnskapPoeng.send("bonus", id: id, tekst: "Fullførte en økt i Regnskap", pts: 25) { m.poeng = p } }
            optjent += 25
        }
    }
}

/// Når Banklinje-siden brukes i en økt
struct OktKobling {
    let tittel: String
    /// Poengene linjen ga når den er ført, nil = utkast/ignorert/hoppet over
    let ferdig: (Int?) -> Void
}

// MARK: Økta er ferdig

struct OktFerdig: View {
    let type: Okttype
    let fort: Int
    let hoppet: Int
    let optjent: Int
    let startMaaned: String?
    var fortsett: (OktStart?) -> Void

    @EnvironmentObject var m: SuperforingModell
    @Environment(\.accessibilityReduceMotion) var redusert
    @State private var vis = false

    private var maanedFort: Bool {
        guard let s = startMaaned else { return false }
        return (m.eldsteMaaned ?? "9999") > s
    }

    /// Neste økt med linjer igjen
    private var neste: OktStart? {
        for t in Okttype.allCases where t != type || hoppet == 0 {
            let o = m.oktAlle(t)
            if !o.tom { return o }
        }
        return nil
    }

    var body: some View {
        List {
            if maanedFort, let s = startMaaned {
                MaanedFortInnhold(ym: s, linjer: fort) { fortsett($0) }
            } else {
                vanlig
            }
        }
        .navigationTitle(maanedFort ? "Måneden er ført" : "Økta er ferdig")
        .navigationBarTitleDisplayMode(.inline)
        // Konfetti bare når en hel måned er blitt ført i økta
        .overlay { if !redusert && maanedFort { Konfetti().allowsHitTesting(false) } }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button("Ferdig") { fortsett(nil) } }
        }
        .sensoryFeedback(.success, trigger: vis)
        .onAppear { vis = true; m.maanedFerdig = nil }
    }

    @ViewBuilder private var vanlig: some View {
            Section {
                VStack(spacing: 8) {
                    Image(systemName: fort > 0 ? "checkmark.seal.fill" : "flag.checkered")
                        .font(.system(.largeTitle)).foregroundStyle(.green)
                        .symbolEffect(.bounce, value: vis)
                    Text(fort == 1 ? "1 linje ført" : "\(fort) linjer ført")
                        .font(.title.bold()).monospacedDigit()
                    if hoppet > 0 { Text("\(hoppet) hoppet over – de venter på deg").foregroundStyle(.secondary) }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            }
            Section {
                if let s = startMaaned, let e = m.eldsteMaaned, e > s, let f = forrigeMaaned(e) {
                    Label("Nå à jour til \(maanedTekst(f)) – før var det \(maanedTekst(forrigeMaaned(s)))", systemImage: "calendar.badge.checkmark")
                        .foregroundStyle(.green)
                } else if let e = m.eldsteMaaned {
                    Label("\(m.igjenI(e)) linjer igjen i \(maanedTekst(e)) – så er den måneden ført", systemImage: "calendar")
                } else {
                    Label("Hele regnskapet er à jour!", systemImage: "star.fill").foregroundStyle(.yellow)
                }
                Label("\(m.poeng.linjerIDag) ført i dag", systemImage: "checkmark.circle")
                    .monospacedDigit()
            }
            if let n = neste {
                Section {
                    Button { fortsett(n) } label: {
                        OktRad(type: n.type, antall: m.antall(n))
                    }
                    .foregroundStyle(.primary)
                } header: {
                    Text("Fortsett med")
                }
            }
    }
}

extension SuperforingModell {
    /// Første fil (bilag) som finnes i Fikens forslag for linjen, uansett hvor i svaret den ligger
    func bilagFil(_ l: Banklinje) -> (sti: String, navn: String)? {
        func let_(_ v: Any?, _ dybde: Int) -> (String, String)? {
            guard dybde < 8 else { return nil }
            if let d = v as? [String: Any] {
                if let f = d["fil"] as? [String: Any], let u = f["url"] as? String, !u.isEmpty {
                    return (u, (f["name"] as? String) ?? "Bilag")
                }
                for (_, x) in d { if let r = let_(x, dybde + 1) { return r } }
            } else if let a = v as? [Any] {
                for x in a { if let r = let_(x, dybde + 1) { return r } }
            }
            return nil
        }
        return let_(detaljer[l.id]?["aktivtForslag"].v, 0).map { (sti: $0.0, navn: $0.1) }
    }

    func okttype(_ l: Banklinje) -> Okttype? {
        switch status(l) {
        case .henter: nil
        case .klar: .klare
        case .bilag: .bilag
        default: l.belop < 0 ? .trenger : .inn
        }
    }
}

/// Konfetti når en økt er ferdig (ikke med «Reduser bevegelse»)
struct Konfetti: View {
    private struct Bit { let x: Double; let fart: Double; let farge: Color; let vri: Double; let str: Double }
    @State private var start = Date()
    @State private var ferdig = false
    private let biter: [Bit] = (0..<70).map { _ in
        Bit(x: .random(in: 0...1), fart: .random(in: 0.25...0.6),
            farge: [.green, .yellow, .orange, .pink, .blue, .mint].randomElement()!,
            vri: .random(in: -6...6), str: .random(in: 6...11))
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: nil, paused: ferdig)) { tl in
            let t = tl.date.timeIntervalSince(start)
            Canvas { c, size in
                guard t < 3 else { return }
                for b in biter {
                    let y = (t * b.fart - 0.1) * size.height
                    let x = b.x * size.width + sin(t * 3 + b.vri) * 12
                    var r = Path(CGRect(x: -b.str / 2, y: -b.str / 4, width: b.str, height: b.str / 2))
                    r = r.applying(CGAffineTransform(rotationAngle: t * b.vri)).applying(CGAffineTransform(translationX: x, y: y))
                    c.fill(r, with: .color(b.farge.opacity(max(0, 1 - t / 3))))
                }
            }
        }
        .ignoresSafeArea()
        .task { try? await Task.sleep(for: .seconds(3.2)); ferdig = true }
    }
}
