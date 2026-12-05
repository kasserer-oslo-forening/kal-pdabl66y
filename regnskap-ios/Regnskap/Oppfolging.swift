import SwiftUI

// Oppfølging av ubetalte fakturaer (0.8): finn betalingen, send påminnelse eller krediter.
// Ingenting sendes eller føres uten at Tor trykker og bekrefter. En påminnelse kan alltid testes på Tor selv først.

// MARK: - Banklinjer som kan være betalingen

struct LinjeTreff {
    let linje: Banklinje
    let hvorfor: String
}

extension SuperforingModell {
    /// En innbetaling i Superføring som kan være betalingen av fakturaen (samme beløp, etter fakturadato)
    func innbetaling(for u: Utestaende) -> LinjeTreff? {
        let rest = u.igjen
        guard rest > 0 else { return nil }
        let navn = (u.kunde ?? "").lowercased().split { !$0.isLetter }.map(String.init).filter { $0.count >= 4 }
        let kid = (u.kid ?? "").filter(\.isNumber)
        var beste: (LinjeTreff, Int)?
        for l in linjer where !l.ignorert && l.belop > 0 && abs(l.belop - rest) < 0.005 && l.dato >= (u.utstedt ?? "") {
            let tekst = (l.tittel + " " + l.tekst + " " + (l.mottaker ?? "")).lowercased()
            var poeng = 1
            var grunner = ["Samme beløp"]
            if let d = detaljer[l.id], let h = d["aktivtForslag"]["handel"]["id"].i, h == u.sale_id {
                poeng += 4; grunner.append("Fiken foreslår denne fakturaen")
            }
            if kid.count >= 4, tekst.filter(\.isNumber).contains(kid) { poeng += 3; grunner.append("samme KID") }
            if navn.contains(where: { tekst.contains($0) }) { poeng += 2; grunner.append("samme navn") }
            if beste == nil || poeng > beste!.1 { beste = (LinjeTreff(linje: l, hvorfor: grunner.joined(separator: ", ")), poeng) }
        }
        return beste?.0
    }

    /// En utbetaling i Superføring som kan være betalingen av et registrert kjøp
    func betaling(for k: ABetale) -> LinjeTreff? {
        guard let belop = k.belop, belop > 0 else { return nil }
        let navn = (k.leverandor ?? "").lowercased().split { !$0.isLetter }.map(String.init).filter { $0.count >= 4 }
        var beste: (LinjeTreff, Int)?
        for l in linjer where !l.ignorert && l.belop < 0 && abs(-l.belop - belop) < 0.005 && l.dato >= (k.dato ?? "") {
            let tekst = (l.tittel + " " + l.tekst + " " + (l.mottaker ?? "")).lowercased()
            var poeng = 1
            var grunner = ["Samme beløp"]
            if let d = detaljer[l.id], let h = d["aktivtForslag"]["handel"]["id"].i, h == k.purchase_id {
                poeng += 4; grunner.append("Fiken foreslår dette kjøpet")
            }
            if navn.contains(where: { tekst.contains($0) }) { poeng += 2; grunner.append("samme navn") }
            if beste == nil || poeng > beste!.1 { beste = (LinjeTreff(linje: l, hvorfor: grunner.joined(separator: ", ")), poeng) }
        }
        return beste?.0
    }
}

// MARK: - Påminnelser sendt fra appen

/// Husker på telefonen når en påminnelse ble sendt, så det vises med en gang (Fiken viser det etter neste henting)
enum Paminnelser {
    private static let nokkel = "paminnelser"
    static func lagre(_ fakturaId: Int) {
        var d = UserDefaults.standard.dictionary(forKey: nokkel) as? [String: String] ?? [:]
        d[String(fakturaId)] = isoTekst(Date())
        UserDefaults.standard.set(d, forKey: nokkel)
    }
    /// Siste påminnelse: fra appen, eller en ny sending i Fiken etter den første
    static func siste(_ u: Utestaende) -> String? {
        let lokal = (UserDefaults.standard.dictionary(forKey: nokkel) as? [String: String])?[String(u.invoice_id)]
        let fiken = (u.sendt ?? []).count > 1 ? u.sendt?.last : nil
        return [lokal, fiken].compactMap { $0 }.max()
    }
}

// MARK: - Én ubetalt faktura

struct FakturaOppfolgingView: View {
    let u: Utestaende
    @EnvironmentObject var store: Store
    @EnvironmentObject var m: SuperforingModell
    @EnvironmentObject var web: FikenWeb
    @Environment(\.dismiss) private var dismiss
    @State private var paminnelse = false
    @State private var krediter = false
    @State private var jobber = false

    var body: some View {
        List {
            Section {
                VStack(spacing: 4) {
                    Text(kr(u.igjen)).font(.largeTitle.weight(.bold)).monospacedDigit()
                    Text(u.kunde ?? "").font(.headline)
                    Text(statusTekst).font(.subheadline).foregroundStyle(u.forfalt ? .orange : .secondary)
                }
                .frame(maxWidth: .infinity)
                .multilineTextAlignment(.center)
                .listRowBackground(Color.clear)
            }

            if let t = m.innbetaling(for: u) {
                Section {
                    NavigationLink(value: t.linje) { BanklinjeTreff(linje: t.linje) }
                } header: {
                    Text("Kanskje betalt allerede")
                } footer: {
                    Text("\(t.hvorfor). Banklinja er ikke ført, derfor står fakturaen som ubetalt. Trykk for å koble den i Superføring.")
                }
            } else if web.innlogget != true {
                Section {
                    Text("Logg inn på Fiken i Superføring, så ser appen etter innbetalingen i banken.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }

            Section("Fakturaen") {
                LabeledContent("Nummer", value: u.fakturanr.map(String.init) ?? "")
                if !u.gjelder.isEmpty { LabeledContent("Gjelder", value: u.gjelder) }
                LabeledContent("Utstedt", value: datoTekst(u.utstedt))
                LabeledContent("Forfall", value: datoTekst(u.forfall))
                if let b = u.belop, abs(b - u.igjen) > 0.005 {
                    LabeledContent("Fakturert") { Text(kr(b)).monospacedDigit() }
                    LabeledContent("Igjen") { Text(kr(u.igjen)).monospacedDigit() }
                }
                if let kid = u.kid, !kid.isEmpty {
                    LabeledContent("KID", value: kid).contextMenu { Button("Kopier KID", systemImage: "doc.on.doc") { UIPasteboard.general.string = kid } }
                }
                if let sendt = u.sendt, !sendt.isEmpty { LabeledContent("Sendt", value: sendt.map(kortDato).joined(separator: ", ")) }
                ForEach(u.bilag ?? [], id: \.sti) { f in
                    NavigationLink {
                        FikenBilagVisning(sti: f.sti, navn: f.navn ?? "Faktura")
                    } label: {
                        Label("Vis fakturaen", systemImage: "doc.text.magnifyingglass")
                    }
                }
            }

            Section("Kunden") {
                if let e = u.epost, !e.isEmpty { LabeledContent("E-post", value: e) }
                if let t = u.tidligere, t.antall > 0 {
                    Text(tidligereTekst(t))
                } else {
                    Text("Første faktura til denne kunden.").foregroundStyle(.secondary)
                }
            }

            Section {
                Button("Send påminnelse …", systemImage: "paperplane") { paminnelse = true }
            } footer: {
                Text("Fakturaen sendes på nytt fra Fiken med en kort melding. Du kan sende en test til deg selv først.")
            }

            Section {
                Button("Krediter fakturaen …", role: .destructive) { krediter = true }.disabled(jobber)
            } footer: {
                Text("Bare hvis fakturaen ikke skal betales (feil beløp, feil kunde, avlyst). Fiken lager da en kreditnota.")
            }
        }
        .navigationTitle("Faktura \(u.fakturanr.map(String.init) ?? "")")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Send påminnelse", systemImage: "paperplane") { paminnelse = true }
                    .buttonStyle(.borderedProminent)
            }
        }
        .sheet(isPresented: $paminnelse) { PaminnelseView(u: u) }
        .confirmationDialog("Kreditere faktura \(u.fakturanr.map(String.init) ?? "")?", isPresented: $krediter, titleVisibility: .visible) {
            Button("Krediter \(kr(u.belop))", role: .destructive) { Task { await gjorKreditering() } }
        } message: {
            Text("Fiken lager en kreditnota for hele fakturaen, datert i dag, og den regnes ikke lenger som utestående. Det kan ikke angres i appen.")
        }
        .overlay { if jobber { ProgressView().controlSize(.large) } }
        .sensoryFeedback(.success, trigger: store.melding)
    }

    private var statusTekst: String {
        if !u.forfalt { return "Forfaller \(datoTekst(u.forfall))" }
        let d = u.dager_forfalt ?? 0
        var s = "Forfalt \(kortDato(u.forfall)) · \(d) \(d == 1 ? "dag" : "dager") siden"
        if let p = Paminnelser.siste(u) { s += "\nPåminnelse sendt \(kortDato(p))" }
        return s
    }

    private func tidligereTekst(_ t: Utestaende.Tidligere) -> String {
        var s = "Har betalt \(t.betalt) av \(t.antall) tidligere \(t.antall == 1 ? "faktura" : "fakturaer")"
        if let d = t.snitt_dager {
            let n = Int(d.rounded())
            if n == 0 { s += ", i snitt på forfall" }
            else if n > 0 { s += ", i snitt \(n) dager etter forfall" }
            else { s += ", i snitt \(-n) dager før forfall" }
        }
        return s + "."
    }

    private func gjorKreditering() async {
        jobber = true
        defer { jobber = false }
        do {
            _ = try await API.handling("krediter", ["faktura_id": u.invoice_id,
                                                    "tekst": "Kreditnota for faktura \(u.fakturanr.map(String.init) ?? "")"])
            store.melding = "Faktura \(u.fakturanr.map(String.init) ?? "") er kreditert"
            await store.oppdaterFraFiken()
            dismiss()
        } catch {
            store.feil = error.localizedDescription
        }
    }
}

// MARK: - Påminnelse

struct PaminnelseView: View {
    let u: Utestaende
    @EnvironmentObject var store: Store
    @EnvironmentObject var web: FikenWeb
    @Environment(\.dismiss) private var dismiss
    @State private var til = ""
    @State private var melding = ""
    @State private var testTil = UserDefaults.standard.string(forKey: "testEpost") ?? ""
    @State private var bekreft = false
    @State private var jobber = false
    @State private var testSendt = false
    @State private var feil: String?

    private var nr: String { u.fakturanr.map(String.init) ?? "" }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("E-post", text: $til)
                        .keyboardType(.emailAddress).textContentType(.emailAddress)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                } header: { Text("Til") }

                Section {
                    TextEditor(text: $melding).frame(minHeight: 190)
                } header: {
                    Text("Melding")
                } footer: {
                    Text("Fakturaen sendes på nytt fra Fiken som e-post, med meldingen og PDF-en.")
                }

                Section {
                    TextField("Din e-post", text: $testTil)
                        .keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button(testSendt ? "Test sendt – send igjen" : "Send test til meg", systemImage: "paperplane") {
                        Task { await sendTest() }
                    }
                    .disabled(testTil.isEmpty || jobber || web.innlogget != true)
                } header: {
                    Text("Test")
                } footer: {
                    Text(web.innlogget == true ? "Testen er Fikens forhåndsvisning: den regnes ikke som sendt til kunden."
                                               : "Testen bruker Fiken-innloggingen. Logg inn i Superføring først.")
                }

                if let feil { Section { Text(feil).foregroundStyle(.red) } }
            }
            .navigationTitle("Påminnelse")
            .navigationSubtitle("Faktura \(nr) · \(kr(u.igjen)) · \(u.kunde ?? "")")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Avbryt", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Send", systemImage: "paperplane") { bekreft = true }
                        .disabled(til.isEmpty || melding.isEmpty || jobber)
                }
            }
            .confirmationDialog("Sende påminnelse til \(til)?", isPresented: $bekreft, titleVisibility: .visible) {
                Button("Send til kunden") { Task { await send() } }
            } message: {
                Text("Faktura \(nr) på \(kr(u.igjen)) sendes på nytt med meldingen din.")
            }
            .overlay { if jobber { ProgressView().controlSize(.large) } }
            .sensoryFeedback(.success, trigger: testSendt)
            .onAppear {
                if til.isEmpty { til = u.epost ?? "" }
                if melding.isEmpty { melding = standardMelding }
                if testTil.isEmpty { Task { testTil = (try? await web.kall("GET", "/data/bruker"))?["epost"].s ?? "" } }
            }
        }
        .presentationDragIndicator(.visible)
    }

    private var standardMelding: String {
        var s = "Hei!\n\nVi har ikke registrert betaling for faktura \(nr) på \(kr(u.igjen)), som forfalt \(datoTekst(u.forfall)). Fakturaen ligger ved."
        if let kid = u.kid, !kid.isEmpty { s += " Husk KID \(kid) når du betaler." }
        s += " Har du allerede betalt, kan du se bort fra denne påminnelsen.\n\nHilsen\nTor Sparhell\nkasserer, Lokomotivpersonalets Forening Oslo"
        return s
    }

    private func sendTest() async {
        jobber = true
        defer { jobber = false }
        feil = nil
        do {
            try await web.post("faktura/\(nr)?cmd=sendForhandsvisningAvForretningsdokument", [
                "tilNavn": "Tor Sparhell", "tilEpost": testTil, "medVedlegg": true, "slaSammenVedlegg": false,
                "sendSom": "EPOST", "beskjed": melding, "hvilkeVedlegg": [Int](), "sendOgsaaSms": false,
            ])
            UserDefaults.standard.set(testTil, forKey: "testEpost")
            testSendt.toggle()
        } catch {
            feil = error.localizedDescription
        }
    }

    private func send() async {
        jobber = true
        defer { jobber = false }
        feil = nil
        do {
            _ = try await API.handling("send_faktura", ["faktura_id": u.invoice_id, "epost": til, "melding": melding, "metode": "email"])
            Paminnelser.lagre(u.invoice_id)
            store.melding = "Påminnelse sendt til \(til)"
            dismiss()
        } catch {
            feil = error.localizedDescription
        }
    }
}
