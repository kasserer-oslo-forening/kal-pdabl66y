import SwiftUI

/// Kontingentarket for én måned, lest fra Google Disk (CSV-eksport av første fane)
struct Kontingentark {
    struct Rad: Identifiable, Hashable {
        let klubb: String
        let medlemmer: Int
        let utbetaling: Double
        let faktor: Double
        let merknad: String
        var id: String { klubb }
        /// Kort navn som også står i bankteksten: «Flytoget», «CargoNet», «Vy» …
        var nokkel: String { Kontingentark.nokkel(klubb) }
    }

    var rader: [Rad] = []
    var grunnbelop: Double?
    var totalMedlemmer: Int?
    var totalUtbetaling: Double?
    /// Σ medlemmer × faktor (vektet antall, f.eks. 814,75) – ikke et medlemstall
    var beregnetTotal: Double?

    static func nokkel(_ s: String) -> String {
        let l = s.lowercased().replacingOccurrences(of: " ", with: "")
        for k in ["flytoget", "cargonet", "banenor", "onrail", "sj", "vy"] where l.hasSuffix(k) || l.contains("klubb" + k) { return k }
        return l
    }

    /// Fordelingsnøkkelen i arket: færre enn 50 → 2, 90 → 1,25, 125 → 1, ellers 0,75
    static func forventetFaktor(_ m: Int) -> Double { m < 50 ? 2 : m < 90 ? 1.25 : m < 125 ? 1 : 0.75 }

    init(csv: String) {
        let linjer = Self.les(csv)
        var kol: (navn: Int, medl: Int, utb: Int, faktor: Int)?
        for (i, r) in linjer.enumerated() {
            if let g = r.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("Grunnbeløp") }) {
                grunnbelop = r[(g + 1)...].compactMap { Tolker.tall($0) }.first
            }
            if kol == nil, let n = r.firstIndex(of: "Klubbnavn") {
                kol = (n,
                       r.firstIndex { $0.lowercased().contains("medlemmer") } ?? n + 2,
                       r.firstIndex { $0.lowercased().contains("utbetaling") } ?? n + 3,
                       r.firstIndex { $0.lowercased().contains("faktor") } ?? n + 4)
                for rad in linjer[(i + 1)...] {
                    func celle(_ j: Int) -> String { j < rad.count ? rad[j].trimmingCharacters(in: .whitespaces) : "" }
                    let navn = celle(n)
                    if navn.lowercased().hasPrefix("klubb") {
                        let merknad = rad.indices.filter { $0 > kol!.faktor }.map { celle($0) }.filter { !$0.isEmpty }.joined(separator: " ")
                        rader.append(Rad(klubb: navn, medlemmer: Int(Tolker.tall(celle(kol!.medl)) ?? 0),
                                         utbetaling: Tolker.tall(celle(kol!.utb)) ?? 0,
                                         faktor: Tolker.tall(celle(kol!.faktor)) ?? 0, merknad: merknad))
                    } else if rad.contains(where: { $0.trimmingCharacters(in: .whitespaces) == "Total" }) {
                        totalMedlemmer = Int(Tolker.tall(celle(kol!.medl)) ?? 0)
                        totalUtbetaling = Tolker.tall(celle(kol!.utb))
                    } else if rad.contains(where: { $0.trimmingCharacters(in: .whitespaces) == "Beregnet total" }) {
                        beregnetTotal = Tolker.tall(celle(kol!.medl))
                    } else if !rader.isEmpty && navn.isEmpty && totalMedlemmer != nil {
                        break
                    }
                }
            }
        }
    }

    /// Feil og avvik i selve arket
    var avvik: [String] {
        var a: [String] = []
        let g = grunnbelop ?? 85
        for r in rader {
            let riktig = (g * Double(r.medlemmer) * r.faktor * 100).rounded() / 100
            if abs(riktig - r.utbetaling) > 0.5 {
                a.append("\(r.klubb): \(kr(r.utbetaling)) i arket, men \(r.medlemmer) × \(belopTekst(g)) × \(belopTekst(r.faktor)) = \(kr(riktig))")
            }
            let f = Self.forventetFaktor(r.medlemmer)
            if abs(f - r.faktor) > 0.001 {
                a.append("\(r.klubb): \(r.medlemmer) medlemmer gir faktor \(belopTekst(f)), arket bruker \(belopTekst(r.faktor))")
            }
        }
        let sumM = rader.reduce(0) { $0 + $1.medlemmer }
        let sumU = rader.reduce(0) { $0 + $1.utbetaling }
        if let t = totalMedlemmer, t != sumM { a.append("Totalt antall medlemmer er \(t), men klubbene summerer til \(sumM)") }
        if let t = totalUtbetaling, abs(t - sumU) > 0.5 { a.append("Total utbetaling er \(kr(t)), men klubbene summerer til \(kr(sumU))") }
        // «Beregnet total» er medlemmer × faktor summert (vektet), ikke antall medlemmer
        let vektet = rader.reduce(0.0) { $0 + Double($1.medlemmer) * $1.faktor }
        if let b = beregnetTotal, abs(b - vektet) > 0.01 {
            a.append("«Beregnet total» er \(belopTekst(b)) i arket, men medlemmer × faktor summerer til \(belopTekst(vektet))")
        }
        return a
    }

    /// Enkel CSV-leser (Google-eksport: komma, anførselstegn rundt felt med komma/linjeskift)
    static func les(_ s: String) -> [[String]] {
        var rader: [[String]] = [], rad: [String] = [], felt = "", iSitat = false
        var i = s.startIndex
        while i < s.endIndex {
            let c = s[i]
            if iSitat {
                if c == "\"" {
                    let n = s.index(after: i)
                    if n < s.endIndex, s[n] == "\"" { felt.append("\""); i = n } else { iSitat = false }
                } else { felt.append(c) }
            } else if c == "\"" { iSitat = true }
            else if c == "," { rad.append(felt); felt = "" }
            else if c == "\n" || c == "\r\n" { rad.append(felt); rader.append(rad); rad = []; felt = "" }
            else if c != "\r" { felt.append(c) }
            i = s.index(after: i)
        }
        if !felt.isEmpty || !rad.isEmpty { rad.append(felt); rader.append(rad) }
        return rader
    }
}

/// Én kontingentutbetaling (alle klubb-linjene samme dag) mot månedsarket på Google Disk
struct KontingentView: View {
    let dato: String
    let linjer: [Banklinje]
    /// I en økt: kalles med antall registrerte i stedet for å lukke siden
    var naarFerdig: ((Int) -> Void)? = nil

    @EnvironmentObject var disk: GoogleDisk
    @EnvironmentObject var web: FikenWeb
    @EnvironmentObject var store: Store
    @EnvironmentObject var m: SuperforingModell
    @Environment(\.dismiss) var lukk

    @State private var alleArk: [GoogleDisk.Ark] = []
    @State private var ark: GoogleDisk.Ark?
    @State private var innhold: Kontingentark?
    @State private var laster = false
    @State private var feil: String?
    @State private var bekreft = false
    @State private var jobber = false
    @State private var framdrift = ""
    /// Fant ikke noe ark laget nær utbetalingsdagen – trolig ikke lastet opp ennå
    @State private var arkMangler = false

    /// Kontingentlinja for en klubb: samme klubb (i bankteksten eller Fikens tittel) og samme beløp som arket.
    /// Andre overføringer til klubbene samme dag (f.eks. til klubbens andre konto, eller stoppet ved taket)
    /// er ikke kontingent og føres for seg (Tor 5.12.2026).
    private func linje(for r: Kontingentark.Rad) -> Banklinje? {
        linjer.first { l in
            abs(abs(l.belop) - r.utbetaling) <= 0.5 &&
                (Kontingentark.nokkel(klubbFraBank(l)) == r.nokkel || Kontingentark.nokkel(l.tittel) == r.nokkel)
        }
    }
    /// Klubben står i bankteksten («OPPGAVE Til: Klubb SJ»); tittelen kan være feil gjenkjent av Fiken
    private func klubbFraBank(_ l: Banklinje) -> String {
        if let r = l.tekst.range(of: "Til:") { return String(l.tekst[r.upperBound...]).trimmingCharacters(in: .whitespaces) }
        return l.tittel
    }
    private func konto(for nokkel: String) -> Konto? {
        let m = store.data.monstre.filter { Kontingentark.nokkel($0.leverandor) == nokkel }.max { $0.antall < $1.antall }
        return store.konto(m?.konto)
    }
    private var bankUtenRad: [Banklinje] {
        guard let i = innhold else { return [] }
        return linjer.filter { l in !i.rader.contains { linje(for: $0)?.id == l.id } }
    }
    private var bankAvvik: [String] {
        guard let i = innhold else { return [] }
        var a: [String] = []
        for r in i.rader {
            guard let l = linje(for: r) else { continue }
            let tittelNokkel = Kontingentark.nokkel(l.tittel)
            if ["flytoget", "cargonet", "banenor", "onrail", "sj", "vy"].contains(tittelNokkel), tittelNokkel != r.nokkel {
                a.append("Fiken kaller linjen til \(r.klubb) «\(l.tittel)» – teksten i banken sier \(klubbFraBank(l))")
            }
        }
        return a
    }
    private var klareLinjer: [(Banklinje, Kontingentark.Rad, Konto)] {
        guard let i = innhold else { return [] }
        return i.rader.compactMap { r in
            guard let l = linje(for: r), let k = konto(for: r.nokkel) else { return nil }
            return (l, r, k)
        }
    }

    var body: some View {
        List {
            if !disk.innlogget {
                Section {
                    Button {
                        Task { do { try await disk.loggInn(); await last() } catch { feil = error.localizedDescription } }
                    } label: {
                        Label("Logg inn med Google (kasserer-kontoen)", systemImage: "person.crop.circle.badge.checkmark")
                    }
                } footer: {
                    Text("Trengs for å lese kontingentarkene på den delte disken «Kontingentutbetaling» og kursene i Nettside Kalender. Appen får bare lesetilgang.")
                }
            }

            Section {
                if laster { HStack { ProgressView(); Text("Leter etter arket …").foregroundStyle(.secondary) } }
                if arkMangler && ark == nil {
                    Label("Fant ikke arket for denne utbetalingen", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
                if !alleArk.isEmpty {
                    Picker("Ark", selection: $ark) {
                        if ark == nil { Text("Velg ark").tag(GoogleDisk.Ark?.none) }
                        ForEach(alleArk) { a in Text(a.navn).tag(GoogleDisk.Ark?.some(a)) }
                    }
                }
                if let i = innhold, let g = i.grunnbelop {
                    LabeledContent("Grunnbeløp", value: kr(g))
                }
            } header: {
                Text("Utbetalt \(datoTekst(dato)) · \(linjer.count) klubber, samme bilag")
            } footer: {
                if arkMangler && ark == nil {
                    Text("Ingen ark på den delte disken «Kontingentutbetaling» er laget nær \(datoTekst(dato)). Har du glemt å laste det opp? Legg det der og dra ned for å oppdatere – eller velg et ark over.")
                }
            }

            if let i = innhold {
                // Hva haken gjør (Tor 5.12.2026: «jeg forstår ikke hva som skjer når jeg trykker på den grønne knappen»)
                Section {
                    if klareLinjer.isEmpty {
                        Label("Alle klubbene er ført fra før – ingenting å føre her.", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.secondary)
                    } else {
                        Label {
                            Text("✓ øverst fører \(klareLinjer.count == 1 ? "ett kjøp" : "\(klareLinjer.count) kjøp") i Fiken – ett per klubb under «Føres nå». Du får spørsmål først.")
                        } icon: { Image(systemName: "info.circle.fill").foregroundStyle(Color.accentColor) }
                    }
                }

                let fores = i.rader.filter { linje(for: $0) != nil }
                let fort = i.rader.filter { linje(for: $0) == nil }
                if !fores.isEmpty {
                    Section {
                        ForEach(fores) { r in
                            let l = linje(for: r)!
                            // Samme mønster som Banklinje-siden (0.15): beløp i retningsfarge, konto med kontoklasse, faste felt grå
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(alignment: .firstTextBaseline) {
                                    Text(r.klubb).font(.headline)
                                    Spacer()
                                    Text(kr(l.belop)).monospacedDigit().font(.headline).foregroundStyle(.red)
                                }
                                if let k = konto(for: r.nokkel) {
                                    HStack(spacing: 6) {
                                        KontoMerke(kode: k.kode)
                                        Text(k.navn ?? "").font(.subheadline)
                                    }
                                } else {
                                    Label("Ukjent konto – kan ikke føres", systemImage: "exclamationmark.triangle.fill")
                                        .font(.subheadline).foregroundStyle(.red)
                                }
                                Group {
                                    FastFelt(etikett: "Banklinje", verdi: datoTekst(l.dato))
                                    Text(l.tekst).foregroundStyle(.secondary).lineLimit(2)
                                    FastFelt(etikett: "Bilag", verdi: ark?.navn ?? "–")
                                    FastFelt(etikett: "Betalt fra", verdi: m.valgt?.navn ?? "")
                                    Text("\(r.medlemmer) medlemmer × faktor \(belopTekst(r.faktor)) × grunnbeløp")
                                        .foregroundStyle(.secondary)
                                }
                                .font(.footnote)
                            }
                            .padding(.vertical, 2)
                        }
                    } header: {
                        ForingsHode(inntekt: false)
                    } footer: {
                        Text("Hver klubb blir et kontantkjøp på sin kontingentkonto, med arket som bilag. Banklinja kvitteres ut, som «Legg til» i Superføring.")
                    }

                    // Posteringen før ✓: én debetlinje per klubb, banken i kredit
                    if let bank = m.valgt {
                        let poster = fores.compactMap { r -> PosteringVisning.Linje? in
                            guard let k = konto(for: r.nokkel), let l = linje(for: r) else { return nil }
                            return .init(kode: k.kode, navn: r.klubb, debet: abs(l.belop), kredit: nil)
                        }
                        let sum = poster.reduce(0) { $0 + ($1.debet ?? 0) }
                        Section("Slik føres det i Fiken") {
                            PosteringVisning(linjer: poster + [.init(kode: bank.kontokode, navn: bank.navn, debet: nil, kredit: sum)])
                        }
                    }
                }
                if !fort.isEmpty {
                    Section("Ført fra før") {
                        ForEach(fort) { r in
                            HStack(alignment: .firstTextBaseline) {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(r.klubb)
                                    Text(r.merknad.isEmpty ? "Ingen åpen banklinje – allerede ført" : "Ingen åpen banklinje · \(r.merknad)")
                                        .font(.footnote).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(kr(r.utbetaling)).monospacedDigit().foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                let alle = i.avvik + bankAvvik
                Section {
                    if alle.isEmpty {
                        Label("Arket og banken stemmer", systemImage: "checkmark.seal.fill").foregroundStyle(.green)
                    }
                    ForEach(alle, id: \.self) { Label($0, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                } header: {
                    Text("Kontroll")
                } footer: {
                    Text(klareLinjer.isEmpty
                         ? "Sjekker formelen, fordelingsnøkkelen og summene i arket. Alle klubbene er ført fra før, så det er ingenting å registrere her."
                         : "Sjekker formelen (grunnbeløp × medlemmer × faktor), fordelingsnøkkelen og summene i arket. \(klareLinjer.count) klubber har åpen banklinje med samme beløp som arket.")
                }
            }

            if !bankUtenRad.isEmpty {
                Section {
                    ForEach(bankUtenRad) { l in NavigationLink(value: l) { LinjeRad(l: l, status: m.status(l)) } }
                } header: {
                    Text("Andre overføringer til klubbene samme dag")
                } footer: {
                    Text("Ikke kontingent – beløpet er et annet enn i arket. Føres for seg.")
                }
            }

            if !framdrift.isEmpty { Section { HStack { ProgressView(); Text(framdrift) } } }
            if let feil { Section { feilTekst(feil).foregroundStyle(.red) } }
        }
        .navigationTitle("Kontingent")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button { bekreft = true } label: {
                    if jobber { ProgressView() } else { Label("Registrer", systemImage: "checkmark") }
                }
                .disabled(jobber || klareLinjer.isEmpty)
            }
        }
        .confirmationDialog("Registrere \(klareLinjer.count) kontingentutbetalinger?", isPresented: $bekreft, titleVisibility: .visible) {
            Button("Registrer \(klareLinjer.count)") { Task { await registrer() } }
            Button("Avbryt", role: .cancel) {}
        } message: {
            Text("\(klareLinjer.map { "\($0.1.klubb) \(kr($0.1.utbetaling)) → \($0.2.kode)" }.joined(separator: "\n"))\n\nKontantkjøp med «\(ark?.navn ?? "")» som bilag. Banklinjene kvitteres ut.\((innhold?.avvik.count ?? 0) + bankAvvik.count > 0 ? "\nNB: Kontrollen fant avvik." : "")")
        }
        .disabled(jobber)
        .refreshable { alleArk = []; await last() }
        .task { await last() }
        .onChange(of: ark) { _, ny in if let ny { Task { await lesArk(ny) } } }
    }

    private func last() async {
        guard disk.innlogget, alleArk.isEmpty else { return }
        laster = true
        defer { laster = false }
        do {
            alleArk = try await disk.kontingentark()
            // Arket lages som regel samme dag som utbetalingen, eller noen dager før
            let d = dag(dato) ?? Date()
            let naermest = alleArk.min { abs($0.laget.timeIntervalSince(d)) < abs($1.laget.timeIntervalSince(d)) }
            // Mer enn tre uker unna: trolig feil ark – la Tor velge, og si at arket kanskje ikke er lastet opp
            if let n = naermest, abs(n.laget.timeIntervalSince(d)) <= 21 * 86_400 {
                ark = n; arkMangler = false
            } else {
                ark = nil; innhold = nil; arkMangler = true
            }
        } catch { feil = error.localizedDescription }
    }

    private func lesArk(_ a: GoogleDisk.Ark) async {
        laster = true
        defer { laster = false }
        do {
            innhold = Kontingentark(csv: try await disk.csv(a.id))
            // Linjer med annet beløp enn arket er ikke kontingent: ut av kontingentgruppen, inn blant vanlige linjer.
            // Er det da ingenting å registrere i en økt, går vi rett videre uten å vise siden.
            let andre = bankUtenRad.map(\.id)
            if !andre.isEmpty { m.ikkeKontingent.formUnion(andre) }
            if klareLinjer.isEmpty, let naarFerdig { naarFerdig(0) }
            else if klareLinjer.isEmpty, linjer.allSatisfy({ m.ikkeKontingent.contains($0.id) }) { lukk() }
        } catch { feil = error.localizedDescription }
    }

    private func registrer() async {
        guard let ark, let bank = m.valgt else { return }
        jobber = true
        defer { jobber = false; framdrift = "" }
        feil = nil
        do {
            framdrift = "Henter arket som PDF …"
            let pdf = try await disk.pdf(ark.id)
            var ferdig = 0
            for (l, r, k) in klareLinjer {
                framdrift = "\(r.klubb): laster opp bilag …"
                let filnavn = "\(ark.navn) – \(r.klubb).pdf"
                _ = try await API.funksjon("last_opp", ["navn": filnavn, "base64": pdf.base64EncodedString(),
                                                        "type": "application/pdf", "beskrivelse": "Kontingent \(r.klubb)"])
                // Fiken tar imot filen asynkront: søk til den dukker opp (maks ca. 12 s)
                var fil: Any?
                for _ in 0..<6 where fil == nil {
                    try? await Task.sleep(for: .seconds(2))
                    let t = try await web.post("ai?cmd=sokEtterBilag", ["belop": l.belop, "dato": l.dato, "linjetekst": filnavn])
                    fil = t.a.first { ($0["dokument"]["navn"].s ?? "") == filnavn || ($0["dokument"]["fil"]["name"].s ?? "") == filnavn }?["dokument"]["fil"].v
                }
                guard let fil else { throw FikenWeb.Feil(errorDescription: "Fant ikke bilaget for \(r.klubb) i Fiken-innboksen.") }
                framdrift = "\(r.klubb): registrerer …"
                let uuid = UUID().uuidString.lowercased()
                let belop = abs(l.belop)
                try await web.post("handelsutkast/\(uuid)", [
                    "uuid": uuid, "type": "KJOP",
                    "linjer": [["brutto": belop, "netto": belop, "mvaKode": "KJØP_INGEN_MVABEHANDLING", "kontokode": k.kode,
                                "tekst": "Kontingent \(r.klubb) – \(ark.navn.replacingOccurrences(of: "Kontingentutbetaling ", with: ""))",
                                "dimensjoner": [String: Any]()]],
                    "bilag": [fil], "betalt": true,
                    "delbetaling": [["kontoutskriftAnalysertLinje": l.id, "kontokode": bank.kontokode, "dato": l.dato,
                                     "tekst": "Betaling", "handelValutaBelop": belop,
                                     "kalMiniOppsummeringInfo": ["id": l.id, "belop": l.belop, "dato": l.dato, "tekst": l.tekst,
                                                                 "linjetype": l.linjetype, "valutaBelop": l.belop],
                                     "dekkerHeleBelopet": false, "gebyrDekkerRest": false]],
                    "kontant": true, "dato": l.dato, "brukForholdsmessigMvaFradrag": false,
                ])
                let b = String(format: "%.2f", belop)
                try await web.post("handelsutkast/\(uuid)?cmd=opprettPosteringer&totalbelopKontrollsumBrutto=\(b)&totalbelopKontrollsumNetto=\(b)")
                m.gi(l, pts: Okttype.klare.poeng)
                m.linjer.removeAll { $0.id == l.id }
                ferdig += 1
            }
            store.melding = "\(ferdig) kontingentutbetalinger registrert med arket som bilag."
            Task { await store.last() }
            if let naarFerdig { naarFerdig(ferdig) } else { lukk() }
        } catch {
            feil = error.localizedDescription
        }
    }
}
