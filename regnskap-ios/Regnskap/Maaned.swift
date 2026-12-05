import SwiftUI
import QuickLookThumbnailing

// Designskissen «Regnskap – designskisse» (Tor 5.12.2026: «Ser ut som bra design kjør på»):
// måneden er enheten, bilaget er beviset, én beslutning per skjerm, appen leter og Tor velger,
// og en rolig milepæl når en måned er ført – ikke poeng.

// MARK: Kjøpet en klar linje føres mot (fra fiken.kjop, med bilaget)

struct KjopInfo: Decodable, Equatable {
    var purchaseId: Int?
    var dato: String?
    var leverandor: String?
    var beskrivelse: String?
    var konto: String?
    var kontonavn: String?
    var ganger: Int?
    var filnavn: String?
    var url: String?
}

extension SuperforingModell {
    /// Henter kjøpet (og bilaget) som en banklinje føres mot. Huskes per linje.
    func hentKjop(_ l: Banklinje) async {
        guard kjop[l.id] == nil else { return }
        var body: [String: Any] = ["p_dato": l.dato, "p_belop": abs(l.belop)]
        if let n = kobling(l)?.navn ?? l.mottaker { body["p_navn"] = n }
        guard let data = try? await API.rpc("regnskap_kjop_for_linje", body) else { return }
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        kjop[l.id] = (try? d.decode(KjopInfo.self, from: data)) ?? KjopInfo()
    }
}

// MARK: Måneden

extension SuperforingModell {
    /// Hvor mange linjer måneden hadde da appen først så den som neste måned (for «17 av 40 ført»)
    func maanedStart(_ ym: String) -> Int {
        let nokkel = "regnskap.maanedStart.\(ym)"
        let igjen = igjenI(ym)
        let lagret = UserDefaults.standard.integer(forKey: nokkel)
        if igjen > lagret { UserDefaults.standard.set(igjen, forKey: nokkel); return igjen }
        return lagret
    }

    /// Status for hver måned i året til den eldste måneden som ikke er ført
    func aaret(_ ym: String) -> [(navn: String, farge: Color)] {
        let aar = String(ym.prefix(4))
        let navn = ["jan", "feb", "mar", "apr", "mai", "jun", "jul", "aug", "sep", "okt", "nov", "des"]
        let iDag = String(idagTekst().prefix(7))
        return (1...12).map { mnd in
            let m = "\(aar)-" + String(format: "%02d", mnd)
            let farge: Color
            if m == ym { farge = .accentColor }
            else if m < ym { farge = .green }
            else if m > iDag { farge = Color(.tertiarySystemFill) }
            else { farge = Color(.systemGray3) }
            return (navn[mnd - 1], farge)
        }
    }
}

/// Toppen på forsiden: neste måned å bli ferdig med, hvor mye av den som er ført, og året
struct MaanedTopp: View {
    @EnvironmentObject var m: SuperforingModell
    let ym: String

    var body: some View {
        let start = m.maanedStart(ym)
        let igjen = m.igjenI(ym)
        let fort = max(start - igjen, 0)
        VStack(alignment: .leading, spacing: 8) {
            Text("Neste måned å bli ferdig med").font(.footnote).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline) {
                Text(maanedTekst(ym).capitalized).font(.title2.bold())
                Spacer()
                Text("\(fort) av \(start) ført").font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                    .contentTransition(.numericText(value: Double(fort)))
            }
            ProgressView(value: Double(fort), total: Double(max(start, 1)))
            let aar = m.aaret(ym)
            HStack(spacing: 3) {
                ForEach(aar.indices, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 4).fill(aar[i].farge).frame(height: 20)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Måneder før \(maanedTekst(ym)) er ført")
            HStack {
                Text("jan"); Spacer(); Text(aar[(Int(ym.suffix(2)) ?? 1) - 1].navn); Spacer(); Text("des")
            }
            .font(.caption2).foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
        .animation(.spring, value: igjen)
    }
}

/// Året på forsiden: hvor à jour regnskapet er, og hvor linjene som er igjen ligger
struct AaretTopp: View {
    @EnvironmentObject var m: SuperforingModell

    var body: some View {
        let aktive = m.linjer.filter { !$0.ignorert }
        let iDag = String(idagTekst().prefix(7))
        let aar = String((m.eldsteMaaned ?? iDag).prefix(4))
        let navn = ["jan", "feb", "mar", "apr", "mai", "jun", "jul", "aug", "sep", "okt", "nov", "des"]
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(aar).font(.title2.bold())
                Spacer()
                Text(aktive.count == 1 ? "1 linje igjen" : "\(aktive.count) linjer igjen")
                    .font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                    .contentTransition(.numericText(value: Double(aktive.count)))
            }
            HStack(spacing: 3) {
                ForEach(1...12, id: \.self) { mnd in
                    let ym = "\(aar)-" + String(format: "%02d", mnd)
                    let igjen = m.igjenI(ym)
                    ZStack {
                        RoundedRectangle(cornerRadius: 4)
                            .fill(ym > iDag ? Color(.tertiarySystemFill) : igjen == 0 ? Color.green : Color(.systemGray3))
                        if igjen > 0 {
                            Text("\(igjen)").font(.caption2.weight(.semibold)).monospacedDigit()
                                .minimumScaleFactor(0.5).lineLimit(1).padding(.horizontal, 1)
                        }
                    }
                    .frame(height: 24)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(m.eldsteMaaned.flatMap { forrigeMaaned($0) }.map { "À jour til og med \(maanedTekst($0))" } ?? "")
            HStack { Text("jan"); Spacer(); Text("jun"); Spacer(); Text("des") }
                .font(.caption2).foregroundStyle(.secondary)
            if let e = m.eldsteMaaned, let f = forrigeMaaned(e), f.hasPrefix(aar) {
                Text("À jour til og med \(maanedTekst(f))").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .animation(.spring, value: aktive.count)
    }
}

// MARK: Bilaget som miniatyr (gratis, på telefonen)

/// Henter et bilag fra Fiken med innloggingen i appen og viser en miniatyr. Trykk åpner hele bilaget.
struct BilagMiniatyr: View {
    let sti: String
    let navn: String
    var hoyde: CGFloat = 220

    var body: some View {
        NavigationLink {
            FikenBilagVisning(sti: sti, navn: navn)
        } label: {
            BilagBilde(sti: sti, navn: navn, hoyde: hoyde)
                .frame(maxWidth: .infinity)
        }
        .accessibilityLabel("Bilaget \(navn)")
    }
}

/// Selve miniatyren, laget på telefonen (Hurtigvisning), uten Claude-kreditt
struct BilagBilde: View {
    let sti: String
    let navn: String
    var hoyde: CGFloat = 220
    @EnvironmentObject var web: FikenWeb
    @Environment(\.displayScale) var skala
    @State private var bilde: UIImage?
    @State private var feil = false

    var body: some View {
        ZStack {
            if let bilde {
                Image(uiImage: bilde).resizable().scaledToFit()
            } else if feil {
                Image(systemName: "doc").font(.title).foregroundStyle(.secondary)
            } else {
                ProgressView()
            }
        }
        .frame(minHeight: hoyde * 0.5, maxHeight: hoyde)
        .task(id: sti) { await lag() }
    }

    private func lag() async {
        guard !sti.isEmpty else { feil = true; return }
        do {
            let data = try await web.fil(sti)
            let mappe = FileManager.default.temporaryDirectory.appendingPathComponent("miniatyr", isDirectory: true)
            try? FileManager.default.createDirectory(at: mappe, withIntermediateDirectories: true)
            let ren = navn.replacingOccurrences(of: "/", with: "-")
            let fil = mappe.appendingPathComponent("\(abs(sti.hashValue))-\(ren.isEmpty ? "bilag.pdf" : ren)")
            try data.write(to: fil)
            let req = QLThumbnailGenerator.Request(fileAt: fil, size: CGSize(width: 600, height: hoyde * 2),
                                                   scale: skala, representationTypes: .thumbnail)
            let rep = try await QLThumbnailGenerator.shared.generateBestRepresentation(for: req)
            bilde = rep.uiImage
        } catch {
            feil = true
        }
    }
}

/// Et bilag som kanskje passer, som kort (Mangler bilag): miniatyr, navn, beløp og dato, og hvorfor
struct BilagKort: View {
    let d: J
    let hvorfor: String?
    let valgt: Bool
    var body: some View {
        let g = d["gjettetInfo"]
        VStack(alignment: .leading, spacing: 3) {
            BilagBilde(sti: d["fil"]["url"].s ?? "", navn: d["fil"]["name"].s ?? "Bilag", hoyde: 90)
                .frame(maxWidth: .infinity)
                .background(Color(.secondarySystemFill), in: RoundedRectangle(cornerRadius: 6))
            Text(d["beskrivelse"].s.flatMap { $0.isEmpty ? nil : $0 } ?? d["navn"].s ?? "Bilag")
                .font(.footnote).lineLimit(1)
            Text([g["belop"].d.map { kr($0) }, g["dato"].s.map { datoTekst($0) }].compactMap { $0 }.joined(separator: " · "))
                .font(.caption).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
            if let hvorfor { Text(hvorfor).font(.caption).foregroundStyle(valgt ? Color.accentColor : .secondary).lineLimit(1) }
        }
        .padding(8)
        .frame(width: 128)
        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12).strokeBorder(valgt ? Color.accentColor : .clear, lineWidth: 2)
        }
    }
}

// MARK: Milepælen: en måned er ført

struct MaanedFortInnhold: View {
    let ym: String
    let linjer: Int
    var fortsett: ((OktStart) -> Void)?
    @EnvironmentObject var m: SuperforingModell
    @Environment(\.accessibilityReduceMotion) var redusert
    @State private var vis = false

    var body: some View {
        Section {
            VStack(spacing: 10) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(.largeTitle)).imageScale(.large)
                    .foregroundStyle(.green)
                    .symbolEffect(.bounce, value: vis)
                Text("\(maanedTekst(ym).capitalized) er ført").font(.title2.bold())
                Text(linjer == 1 ? "1 linje i denne økta" : "\(linjer) linjer i denne økta")
                    .foregroundStyle(.secondary).monospacedDigit()
                Text("Regnskapet er à jour til og med \(maanedTekst(ym))").foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
        }
        .listRowBackground(Color.clear)
        .sensoryFeedback(.success, trigger: vis)
        .onAppear { vis = true }

        Section {
            BankavstemmingRad(ym: ym)
        } header: {
            Text("Kontroll mot banksaldo")
        } footer: {
            Text("Skriv inn saldoen fra nettbanken \(datoTekst(sisteDag(ym))). Stemmer den, er måneden riktig ført.")
        }

        if let neste = m.eldsteMaaned {
            Section("Neste") {
                let start = m.forsteHandling
                Button {
                    if let start { fortsett?(start) }
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(maanedTekst(neste).capitalized)
                            Text("\(m.igjenI(neste)) linjer · \(m.klareI(neste)) er klare")
                                .font(.footnote).foregroundStyle(.secondary).monospacedDigit()
                        }
                        Spacer()
                        if start != nil && fortsett != nil { Text("Fortsett").foregroundStyle(.tint) }
                    }
                }
                .foregroundStyle(.primary)
                .disabled(start == nil || fortsett == nil)
            }
        } else {
            Section { Label("Hele regnskapet er à jour", systemImage: "star.fill").foregroundStyle(.yellow) }
        }
    }
}

extension SuperforingModell {
    /// Overføringer til klubbene (kontingent) samles per dag og føres mot månedsarket
    /// Overføringer til et kontonummer («Til: 1440.54.65788») er ikke kontingentutbetalingen, selv om Fiken kaller
    /// dem «Klubb …»: kontingenten går til klubbens navn. Det samme gjelder linjer arket har vist at ikke er kontingent.
    /// De føres som vanlige linjer, så Tor slipper å se en kontingentside med ingenting å gjøre (Tor 5.12.2026).
    func erKontingent(_ l: Banklinje) -> Bool {
        let t = l.tekst.lowercased()
        let tilKontonummer = t.range(of: #"til:\s*\d{4}\.\d{2}\.\d{5}"#, options: .regularExpression) != nil
        return l.belop < 0 && !status(l).erKlar && !ikkeKontingent.contains(l.id) && !tilKontonummer &&
            (t.contains("til: klubb") || l.tittel.lowercased().contains("klubb"))
    }

    func klareI(_ ym: String) -> Int { linjer.filter { !$0.ignorert && $0.dato.hasPrefix(ym) && status($0).erKlar }.count }

    /// Linjene i en måned for én økttype, eldst først
    func oktI(_ ym: String, _ t: Okttype, utenom: (Banklinje) -> Bool = { _ in false }) -> OktStart {
        OktStart(type: t, ider: linjer.filter { !$0.ignorert && $0.dato.hasPrefix(ym) && !utenom($0) && okttype($0) == t }
            .sorted { $0.dato < $1.dato }.map(\.id))
    }

    /// Kontingentutbetalinger i hele året, per dag (samme bilag for alle klubbene den dagen)
    var kontingentGrupper: [KontingentValg] {
        Dictionary(grouping: linjer.filter { !$0.ignorert && erKontingent($0) }, by: \.dato)
            .map { KontingentValg(dato: $0.key, linjer: $0.value) }
            .sorted { $0.dato < $1.dato }
    }

    /// Én handling for hele året (Tor 5.12.2026: «arbeid med året»), eldste linjer først.
    /// «Før med bilag» tar med kontingentutbetalingene først.
    func oktAlle(_ t: Okttype) -> OktStart {
        let ider = linjer.filter { !$0.ignorert && !erKontingent($0) && okttype($0) == t }
            .sorted { $0.dato < $1.dato }.map(\.id)
        return OktStart(type: t, ider: ider, kontingent: t == .bilag ? kontingentGrupper.map(\.dato) : [])
    }

    /// Antall banklinjer en handling gjelder (kontingent teller hver klubb)
    func antall(_ o: OktStart) -> Int {
        o.ider.count + o.kontingent.reduce(0) { n, d in n + linjer.filter { !$0.ignorert && $0.dato == d && erKontingent($0) }.count }
    }

    /// Den letteste handlingen med noe å gjøre, for hele året
    var forsteHandling: OktStart? { Okttype.allCases.map { oktAlle($0) }.first { !$0.tom } }

    /// Den letteste økta med linjer i en måned
    func forsteOkt(i ym: String) -> OktStart? {
        Okttype.allCases.map { oktI(ym, $0, utenom: erKontingent) }.first { !$0.ider.isEmpty }
    }
}
