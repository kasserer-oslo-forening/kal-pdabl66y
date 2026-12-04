import SwiftUI

/// Én banklinje: Fikens forslag, bilag som kan passe (Fikens bilagssøk + e-post), og handlingene
/// «Legg til» (koble til registrert kjøp) og «Registrer kjøp» (nytt kjøp med bilag).
struct BanklinjeView: View {
    let linje: Banklinje
    let konto: Bankkontovalg?
    var endret: () -> Void

    @EnvironmentObject var web: FikenWeb
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var lukk

    @State private var detaljer: J?
    @State private var bilagstreff: [J] = []
    @State private var soker = false
    @State private var egetSok = ""
    @State private var feil: String?
    @State private var koble: (navn: String, ider: [Int])?
    @State private var jobber = false
    @State private var sendtEpost: Set<Int> = []

    private var forslag: [J] {
        guard let d = detaljer else { return [] }
        var liste: [J] = []
        if d["aktivtForslag"].finnes { liste.append(d["aktivtForslag"]) }
        liste += d["andreForslag"].a
            .filter { ($0["totalScore"].d ?? 0) > 0 }
            .sorted { ($0["totalScore"].d ?? 0) > ($1["totalScore"].d ?? 0) }
            .prefix(4)
        return liste
    }

    /// Vedlegg i kasserer-e-posten der beløpet står i teksten
    private struct EpostTreff: Identifiable {
        let e: Epost
        let v: Vedlegg
        var id: Int { v.id }
    }

    private var epostTreff: [EpostTreff] {
        let b = abs(linje.belop)
        let former = [String(format: "%.2f", b), String(format: "%.2f", b).replacingOccurrences(of: ".", with: ",")]
        return store.data.epost.flatMap { e in (e.vedlegg ?? []).map { EpostTreff(e: e, v: $0) } }.filter { t in
            guard t.v.sendt == nil, let innhold = t.v.tekst else { return false }
            let n = innhold.replacingOccurrences(of: "\u{00a0}", with: "").replacingOccurrences(of: " ", with: "")
            return former.contains { n.contains($0) }
        }
    }

    var body: some View {
        List {
            Section {
                LabeledContent("Beløp") { Text(kr(linje.belop)).monospacedDigit() }
                LabeledContent("Dato", value: datoTekst(linje.dato))
                Text(linje.tekst).foregroundStyle(.secondary)
                if let m = detaljer?["motpartInfo"], m["tekst"].finnes {
                    LabeledContent(m["label"].s ?? "Mottaker", value: m["tekst"].s ?? "")
                }
            }

            if detaljer == nil && feil == nil {
                Section { HStack { ProgressView(); Text("Henter Fikens forslag …").foregroundStyle(.secondary) } }
            }

            if !forslag.isEmpty {
                Section("Fikens forslag") {
                    ForEach(Array(forslag.enumerated()), id: \.offset) { nr, f in
                        ForslagRad(f: f, forste: nr == 0, linje: linje, konto: konto, koble: { koble = $0 }, endret: ferdigOgTilbake)
                    }
                }
            }

            if linje.belop < 0 {
                Section {
                    if soker { HStack { ProgressView(); Text("Søker i innboksen …").foregroundStyle(.secondary) } }
                    ForEach(Array(bilagstreff.prefix(8).enumerated()), id: \.offset) { _, t in
                        NavigationLink {
                            KjopFraLinjeView(linje: linje, konto: konto, dokument: t["dokument"], ferdig: ferdigOgTilbake)
                        } label: {
                            BilagstreffRad(t: t)
                        }
                    }
                    if !soker && bilagstreff.isEmpty {
                        Text("Fant ikke noe bilag i Fiken-innboksen.").foregroundStyle(.secondary)
                    }
                    HStack {
                        TextField("Søk etter noe annet", text: $egetSok)
                            .submitLabel(.search)
                            .onSubmit { Task { await sokBilag(egetSok) } }
                        if !egetSok.isEmpty {
                            Button("Søk") { Task { await sokBilag(egetSok) } }
                        }
                    }
                    NavigationLink("Registrer uten bilag") {
                        KjopFraLinjeView(linje: linje, konto: konto, dokument: nil, ferdig: ferdigOgTilbake)
                    }
                } header: {
                    Text("Bilag som kan passe")
                } footer: {
                    Text("Fikens eget bilagssøk på beløp, dato og tekst. Det beste treffet står øverst.")
                }

                if !epostTreff.isEmpty {
                    Section {
                        ForEach(epostTreff) { treff in
                            let e = treff.e
                            let v = treff.v
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(v.filnavn ?? "Vedlegg").lineLimit(1)
                                    Text("\(e.avsender) – \(e.emne ?? "")").font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer()
                                if sendtEpost.contains(v.id) {
                                    Image(systemName: "checkmark").foregroundStyle(.green)
                                } else {
                                    Button("Hent") { Task { await hentFraEpost(v) } }
                                        .buttonStyle(.bordered)
                                }
                            }
                        }
                    } header: {
                        Text("I e-posten, med samme beløp")
                    } footer: {
                        Text("«Hent» sender vedlegget til Fiken-innboksen og søker på nytt.")
                    }
                }
            }

            if let feil { Section { Text(feil).foregroundStyle(.red) } }
        }
        .navigationTitle(linje.tittel)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button(linje.ignorert ? "Vis igjen" : "Ignorer linjen", systemImage: linje.ignorert ? "eye" : "eye.slash") {
                        Task {
                            try? await web.post("bank/bkbf/kontoutskriftAnalysertLinje/\(linje.id)?ignorert=\(!linje.ignorert)")
                            ferdigOgTilbake()
                        }
                    }
                } label: { Label("Mer", systemImage: "ellipsis") }
            }
        }
        .confirmationDialog("Koble linjen?", isPresented: Binding(get: { koble != nil }, set: { if !$0 { koble = nil } }),
                            titleVisibility: .visible, presenting: koble) { k in
            Button("Legg til i \(k.navn)") { Task { await kobleTil(k.ider) } }
            Button("Avbryt", role: .cancel) {}
        } message: { _ in
            Text("Banklinjen kobles til det registrerte kjøpet og forsvinner fra Superføring.")
        }
        .disabled(jobber)
        .task { await last() }
    }

    private func ferdigOgTilbake() {
        endret()
        lukk()
    }

    private func last() async {
        do {
            try? await web.post("bank/bkbf/hentEventuellManglendeFolioMetadata/\(linje.id)", [String: Any]())
            detaljer = try await web.get("bank/bkbf/linjer/\(linje.id)")
        } catch { feil = error.localizedDescription }
        if linje.belop < 0 { await sokBilag(linje.tekst) }
    }

    private func sokBilag(_ tekst: String) async {
        soker = true
        defer { soker = false }
        do {
            let r = try await web.post("ai?cmd=sokEtterBilag", ["belop": linje.belop, "dato": linje.dato, "linjetekst": tekst])
            bilagstreff = r.a.sorted { ($0["poengsum"].d ?? 0) > ($1["poengsum"].d ?? 0) }
        } catch { feil = error.localizedDescription }
    }

    private func kobleTil(_ ider: [Int]) async {
        jobber = true
        defer { jobber = false }
        let pl = ider.map(String.init).joined(separator: ",")
        do {
            try await web.post("bank/bkbf/kontoutskrift?cmd=knyttKontoutskriftlinjeTilFlerePosteringslinjer&kal=\(linje.id)&posteringslinjer=\(pl)&sjekkAtAlleErISammePostering=true")
            store.melding = "Lagt til. Linjen er kvittert ut."
            ferdigOgTilbake()
        } catch { feil = error.localizedDescription }
    }

    private func hentFraEpost(_ v: Vedlegg) async {
        do {
            _ = try await API.handling("send_til_innboks", ["vedlegg_id": v.id])
            sendtEpost.insert(v.id)
            try? await Task.sleep(for: .seconds(4))
            await sokBilag(linje.tekst)
        } catch { feil = error.localizedDescription }
    }
}

/// Ett forslag fra Fiken, med handlingen som passer
private struct ForslagRad: View {
    let f: J
    let forste: Bool
    let linje: Banklinje
    let konto: Bankkontovalg?
    var koble: ((navn: String, ider: [Int])) -> Void
    var endret: () -> Void

    private var type: String { f["_t"].s ?? "" }
    private var forklaringer: [String] {
        ["datoSammenligning", "belopSammenligning", "motpartSammenligning"].compactMap { f[$0]["kortForklaring"].s }
    }

    var body: some View {
        switch type {
        case "forslagTilEksisterendePosteringslinje":
            let e = f["eksisterendePosteringslinjeForslag"]
            let pl = e["bkbfPosteringLinjer"].a
            let navn = e["evtKontakt"]["navn"].s ?? "registrert kjøp"
            VStack(alignment: .leading, spacing: 6) {
                Label("Allerede registrert: \(navn)", systemImage: forste ? "star.fill" : "doc.text")
                ForEach(Array(pl.enumerated()), id: \.offset) { _, p in
                    Text("\(datoTekst(p["dato"].s)) · \(kr(p["belop"].d)) · \(p["posteringTekst"].s ?? "")")
                        .font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                }
                Button("Legg til") { koble((navn, pl.compactMap { $0["id"].i })) }
                    .buttonStyle(.borderedProminent)
            }
        case "nyBetalingForNyHandel":
            let inn = f["innboksDel"]
            if inn.finnes {
                NavigationLink {
                    KjopFraLinjeView(linje: linje, konto: konto, dokument: inn["dokument"], ferdig: endret)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("Bilag i innboksen: \(inn["dokument"]["beskrivelse"].s.flatMap { $0.isEmpty ? nil : $0 } ?? inn["dokument"]["navn"].s ?? "")",
                              systemImage: forste ? "star.fill" : "doc")
                        if let m = f["motpartInfo"]["tekst"].s { Text(m).font(.subheadline) }
                        if !forklaringer.isEmpty {
                            Text(forklaringer.joined(separator: " · ")).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
            } else {
                NavigationLink {
                    KjopFraLinjeView(linje: linje, konto: konto, dokument: nil, ferdig: endret)
                } label: {
                    Label("Nytt kjøp\(f["motpartInfo"]["tekst"].s.map { " fra \($0)" } ?? "")", systemImage: "plus.circle")
                }
            }
        case "nyBetalingTilEksisterendeHandel":
            let h = f["handel"]
            VStack(alignment: .leading, spacing: 4) {
                Label("Betaling av kjøp \(h["nummer"].s ?? "") – \(kr(h["totalBruttoNok"].d))", systemImage: "creditcard")
                if !forklaringer.isEmpty {
                    Text(forklaringer.joined(separator: " · ")).font(.footnote).foregroundStyle(.secondary)
                }
                Text("Føres i Fiken foreløpig.").font(.footnote).foregroundStyle(.secondary)
            }
        default:
            EmptyView()
        }
    }
}

private struct BilagstreffRad: View {
    let t: J
    var body: some View {
        let d = t["dokument"]
        let g = d["gjettetInfo"]
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Image(systemName: d["faktura"].b ? "doc.text" : "receipt")
                Text(d["beskrivelse"].s.flatMap { $0.isEmpty ? nil : $0 } ?? d["navn"].s ?? "Bilag").lineLimit(1)
                Spacer()
                if t["belopTreff"].b { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
            }
            Text([g["dato"].s.map { datoTekst($0) }, g["belop"].d.map { kr($0) }, d["navn"].s].compactMap { $0 }.joined(separator: " · "))
                .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
        }
    }
}

/// Nytt kjøp fra banklinjen (som Superføring → «Registrer»): bilag, konto, tekst og eventuell viderefakturering.
struct KjopFraLinjeView: View {
    let linje: Banklinje
    let konto: Bankkontovalg?
    let dokument: J?
    var ferdig: () -> Void

    @EnvironmentObject var web: FikenWeb
    @EnvironmentObject var store: Store
    @State private var tekst = ""
    @State private var kostkonto: Konto?
    @State private var viderefakturer = false
    @State private var kunde: Kontakt?
    @State private var bekreft = false
    @State private var sender = false
    @State private var feil: String?

    private var belop: Double { abs(linje.belop) }
    private var fil: J? { dokument?["fil"].finnes == true ? dokument?["fil"] : nil }

    var body: some View {
        Form {
            Section {
                LabeledContent("Beløp") { Text(kr(belop)).monospacedDigit() }
                LabeledContent("Dato", value: datoTekst(linje.dato))
                LabeledContent("Betalt fra", value: konto?.navn ?? "")
                if let f = fil {
                    NavigationLink {
                        FikenBilagVisning(sti: f["url"].s ?? "", navn: f["name"].s ?? "Bilag")
                    } label: {
                        Label(f["name"].s ?? "Bilag", systemImage: "doc.text.magnifyingglass")
                    }
                } else {
                    Label("Uten bilag", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
            }
            Section("Hva er kjøpt") {
                TextField("Beskrivelse", text: $tekst, axis: .vertical)
                NavigationLink {
                    KontoVelger(kontoer: store.kostnadskontoer.isEmpty ? store.data.kontoer : store.kostnadskontoer, valgt: $kostkonto)
                } label: {
                    LabeledContent("Konto", value: kostkonto?.visning ?? "Velg")
                }
            }
            Section {
                Toggle("Viderefakturer", isOn: $viderefakturer.animation())
                if viderefakturer {
                    NavigationLink {
                        KontaktVelger(tittel: "Viderefakturer til", kontakter: store.kunder, valgt: $kunde, leverandor: false)
                    } label: {
                        LabeledContent("Til", value: kunde?.navn ?? "Velg")
                    }
                }
            } footer: {
                Text("Som avkrysningen i Fiken: kjøpet legges klart til å faktureres videre, for eksempel til forbundet for lønnskurs.")
            }
            Section {
                Button("Lagre som utkast") { Task { await lagre(registrer: false) } }
                    .disabled(sender || kostkonto == nil)
            } footer: {
                Text("Utkastet ligger i Fiken til du registrerer det der.")
            }
            if let feil { Section { Text(feil).foregroundStyle(.red) } }
        }
        .navigationTitle("Registrer kjøp")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button { bekreft = true } label: {
                    if sender { ProgressView() } else { Label("Registrer", systemImage: "checkmark") }
                }
                .disabled(sender || kostkonto == nil || tekst.isEmpty || (viderefakturer && kunde == nil))
            }
        }
        .confirmationDialog("Registrere kjøpet?", isPresented: $bekreft, titleVisibility: .visible) {
            Button("Registrer \(kr(belop))") { Task { await lagre(registrer: true) } }
            Button("Avbryt", role: .cancel) {}
        } message: {
            Text("\(kostkonto?.visning ?? "") · \(tekst)\(viderefakturer ? "\nViderefaktureres til \(kunde?.navn ?? "")" : "")\nBanklinjen kvitteres ut.")
        }
        .onAppear(perform: forsla)
    }

    private func forsla() {
        guard tekst.isEmpty else { return }
        let d = dokument
        tekst = d?["beskrivelse"].s.flatMap { $0.isEmpty ? nil : $0 } ?? linje.mottaker ?? linje.tittel
        let alt = [d?["beskrivelse"].s, d?["navn"].s, d?["gjettetInfo"]["orgnummer"].s, linje.tittel, linje.tekst, linje.mottaker]
            .compactMap { $0 }.joined(separator: "\n")
        let f = Tolker.forslag(tekst: alt, data: store.data)
        kostkonto = store.konto(f.konto)
        if let id = UserDefaults.standard.object(forKey: "viderefaktureringKunde") as? Int {
            kunde = store.data.kontakter.first { $0.id == id }
        }
    }

    private func lagre(registrer: Bool) async {
        guard let konto, let kostkonto else { return }
        sender = true
        defer { sender = false }
        feil = nil
        let uuid = UUID().uuidString.lowercased()
        var body: [String: Any] = [
            "uuid": uuid,
            "type": "KJOP",
            "linjer": [["brutto": belop, "netto": belop, "mvaKode": "KJØP_INGEN_MVABEHANDLING",
                        "kontokode": kostkonto.kode, "tekst": tekst, "dimensjoner": [String: Any]()]],
            "bilag": fil.flatMap { $0.v }.map { [$0] } ?? [Any](),
            "betalt": true,
            "delbetaling": [[
                "kontoutskriftAnalysertLinje": linje.id,
                "kontokode": konto.kontokode,
                "dato": linje.dato,
                "tekst": "Betaling",
                "handelValutaBelop": belop,
                "kalMiniOppsummeringInfo": ["id": linje.id, "belop": linje.belop, "dato": linje.dato, "tekst": linje.tekst,
                                            "linjetype": linje.linjetype, "valutaBelop": linje.belop],
                "dekkerHeleBelopet": false,
                "gebyrDekkerRest": false,
            ]],
            "kontant": true,
            "dato": linje.dato,
            "brukForholdsmessigMvaFradrag": false,
        ]
        if fil == nil { body["bilag"] = [Any]() }
        do {
            try await web.post("handelsutkast/\(uuid)", body)
            guard registrer else {
                store.melding = "Lagret som utkast i Fiken."
                ferdig()
                return
            }
            let beløpTekst = String(format: "%.2f", belop)
            let r = try await web.post("handelsutkast/\(uuid)?cmd=opprettPosteringer&totalbelopKontrollsumBrutto=\(beløpTekst)&totalbelopKontrollsumNetto=\(beløpTekst)")
            var melding = "Registrert. Linjen er kvittert ut."
            if viderefakturer, let kunde, let kjop = r["handelId"].i {
                UserDefaults.standard.set(kunde.id, forKey: "viderefaktureringKunde")
                do {
                    let (data, _) = try await API.funksjon("kjop_linjer", ["kjop_id": kjop])
                    let linjer = J(try? JSONSerialization.jsonObject(with: data))["linjer"].a
                    try await web.post("viderefaktureringAvKjop", [
                        "kjop": kjop, "kunde": kunde.id,
                        "linjer": linjer.compactMap { l -> [String: Any]? in
                            guard let id = l["id"].i else { return nil }
                            return ["linje": id, "belop": l["belop"].d ?? belop]
                        },
                    ])
                    melding += " Klar til viderefakturering til \(kunde.navn)."
                } catch {
                    melding += " Men viderefaktureringen feilet: \(error.localizedDescription)"
                }
            }
            store.melding = melding
            Task { await store.last() }
            ferdig()
        } catch {
            feil = error.localizedDescription
        }
    }
}

/// Viser et bilag som ligger i Fiken (hentes med Fiken-innloggingen)
struct FikenBilagVisning: View {
    let sti: String
    let navn: String
    @EnvironmentObject var web: FikenWeb
    @State private var url: URL?
    @State private var feil: String?

    var body: some View {
        Group {
            if let url { Hurtigvisning(url: url).ignoresSafeArea(edges: .bottom) }
            else if let feil { ContentUnavailableView("Kunne ikke åpne bilaget", systemImage: "doc.questionmark", description: Text(feil)) }
            else { ProgressView("Henter …") }
        }
        .navigationTitle(navn)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            do {
                let data = try await web.fil(sti)
                let mappe = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
                try FileManager.default.createDirectory(at: mappe, withIntermediateDirectories: true)
                let fil = mappe.appendingPathComponent(navn.replacingOccurrences(of: "/", with: "-"))
                try data.write(to: fil)
                url = fil
            } catch { feil = error.localizedDescription }
        }
    }
}
