import SwiftUI

/// Én banklinje, som Superføring i Fiken: Fikens forslag øverst, og ellers ferdig utfylt kjøp med
/// det beste bilaget valgt. Feltene heter det samme som i Fiken.
struct BanklinjeView: View {
    let linje: Banklinje
    /// Satt når siden brukes i en økt: da går den videre til neste linje i stedet for å lukke
    var okt: OktKobling? = nil

    @EnvironmentObject var web: FikenWeb
    @EnvironmentObject var store: Store
    @EnvironmentObject var m: SuperforingModell
    @Environment(\.dismiss) var lukk

    // Bilag
    @State private var treff: [J] = []
    @State private var bilag: J?
    @State private var soker = false
    @State private var egetSok = ""
    @State private var sendtEpost: Set<Int> = []
    // Kjøpet
    @State private var beskrivelse = ""
    @State private var konto: Konto?
    @State private var kontoHvorfor: String?
    @State private var foreslattKonto: String?
    @State private var viderefakturer = false
    @State private var kunde: Kontakt?
    /// Innbetaling: hvem pengene kom fra (valgfritt, som «Kunde» i Fiken)
    @State private var betaler: Kontakt?
    // Handlinger
    @State private var bekreftRegistrer = false
    @State private var bekreftLeggTil: (navn: String, handling: Klarhandling)?
    @State private var jobber = false
    @State private var feil: String?
    @State private var utfylt = false
    @State private var kvittering: KvitteringForesporsel?
    /// Påbegynte utkast i Fiken med samme beløp (et feilet forsøk kan ha flyttet bilaget inn i et utkast)
    @State private var utkastListe: [JRad] = []
    @State private var bekreftUtkast: JRad?
    /// Bilaget som vises i forhåndsvisningen (trykk på et kort)
    @State private var forhandsvis: BilagKortRad?

    private var detaljer: J? { m.detaljer[linje.id] }
    private var status: Linjestatus { m.status(linje) }
    private var belop: Double { abs(linje.belop) }
    private var mottaker: String? { detaljer?["motpartInfo"]["tekst"].s ?? linje.mottaker }
    /// Utbetaling (kjøp) eller innbetaling (inntekt)
    private var erUt: Bool { linje.belop < 0 }
    /// Ingen registrert handel å koble til: føres som nytt kjøp eller ny inntekt
    private var nyHandel: Bool { !status.erKlar && !status.erBetaling }

    var body: some View {
        Form {
            // Banklinja er fakta fra nettbanken: retning og beløp i farge, kan ikke endres
            Section {
                BanklinjeTopp(linje: linje, motpart: mottaker, bank: m.valgt?.navn)
            } header: {
                Text("Banklinja")
            } footer: {
                Text("Fra nettbanken – kan ikke endres.")
            }

            // Hva haken gjør – eller hvorfor den er grå (Tor 5.12.2026: «jeg forstår ikke hva jeg godkjenner»)
            if nyHandel {
                Section {
                    if mangler.isEmpty {
                        Label {
                            Text("Klar. ✓ øverst fører \(erUt ? "kjøpet" : "inntekten") i Fiken – du får spørsmål først.")
                        } icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                    } else {
                        Label {
                            Text("✓ er grå til dette er på plass: \(listeTekst(mangler)).")
                        } icon: { Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange) }
                    }
                }
            }

            if case .henter = status {
                Section { HStack { ProgressView(); Text("Henter Fikens forslag …").foregroundStyle(.secondary) } }
            }

            // Fiken har funnet et registrert kjøp: «Legg til»
            switch status {
            case .klar(let navn, .leggTil(let ider)), .kobleSjekk(let navn, let ider, _):
                Section {
                    eksisterende
                    Button {
                        bekreftLeggTil = (navn, .leggTil(ider: ider))
                    } label: {
                        Label("Legg til i \(navn)", systemImage: "link")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                } header: {
                    Text("Fikens forslag")
                } footer: {
                    if case .kobleSjekk(_, _, let hvorfor) = status { Text("\(hvorfor) enn kjøpet – sjekk at det er riktig.") }
                }
            case .klar(let navn, let h), .betaling(let navn, let h, _):
                Section {
                    betalingsforslag
                    Button {
                        bekreftLeggTil = (navn, h)
                    } label: {
                        Label("Registrer betaling til \(navn)", systemImage: "creditcard")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                } header: {
                    Text("Fikens forslag: betaling av registrert kjøp")
                } footer: {
                    if case .betaling(_, _, let hvorfor) = status, !hvorfor.isEmpty { Text("Fiken: \(hvorfor)") }
                }
            default:
                EmptyView()
            }

            // Et tidligere forsøk kan ha laget et utkast i Fiken – bilaget ligger da i utkastet, ikke i innboksen
            if nyHandel, !utkastListe.isEmpty {
                Section {
                    ForEach(utkastListe) { rad in
                        let u = rad.d
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Label(u["type"].s == "SALG" ? "Utkast til salg" : "Utkast til kjøp", systemImage: "doc.badge.clock")
                                    .font(.subheadline.weight(.semibold)).foregroundStyle(.orange)
                                Spacer()
                                if let k = u["konto"].s { KontoMerke(kode: k) }
                            }
                            if let t = u["tekst"].s, !t.isEmpty { Text(t).font(.subheadline) }
                            ForEach(Array(u["bilag"].a.enumerated()), id: \.offset) { _, f in
                                HStack(spacing: 10) {
                                    BilagBilde(sti: f["url"].s ?? "", navn: f["navn"].s ?? "Bilag", hoyde: 60)
                                        .frame(width: 48)
                                    Text(f["navn"].s ?? "Bilag").font(.footnote).lineLimit(2)
                                }
                            }
                        }
                        Button("Legg bilaget tilbake og slett utkastet", systemImage: "arrow.uturn.backward") { bekreftUtkast = rad }
                    }
                } header: {
                    Text("Påbegynt i Fiken")
                } footer: {
                    Text("Et tidligere forsøk på denne linja lagde et utkast i Fiken, og bilaget ligger i utkastet. Legg det tilbake, så blir det valgt her.")
                }
            }

            // Nytt kjøp eller ny inntekt (som «Registrer» i Fiken). Bilag er valgfritt for innbetalinger.
            if nyHandel {
                Section {
                    // Appen leter, Tor velger: bilagene som kanskje passer som kort med miniatyr (designskissen 5.12.2026)
                    if !kort.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(kort) { k in
                                    let erValgt = k.d["id"].i == bilag?["id"].i
                                    // Trykk viser bilaget (der velger eller fjerner du det); hold inne for snarveier
                                    Button { forhandsvis = k } label: {
                                        BilagKort(d: k.d, hvorfor: k.hvorfor, valgt: erValgt)
                                    }
                                    .buttonStyle(.plain)
                                    .contextMenu {
                                        if erValgt {
                                            Button("Fjern valget", systemImage: "xmark.circle") { bilag = nil }
                                        } else {
                                            Button("Velg dette bilaget", systemImage: "checkmark.circle") { velgBilag(k.d) }
                                        }
                                        Button("Vis bilaget", systemImage: "doc.text.magnifyingglass") { forhandsvis = k }
                                    }
                                }
                            }
                        }
                        .listRowInsets(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))
                    }
                    if let b = bilag {
                        NavigationLink {
                            FikenBilagVisning(sti: b["fil"]["url"].s ?? "", navn: b["fil"]["name"].s ?? "Bilag")
                        } label: {
                            BilagRad(d: b, valgt: true, linjebelop: belop)
                        }
                        .swipeActions { Button("Fjern", systemImage: "xmark", role: .destructive) { bilag = nil } }
                        Button("Fjern valgt bilag", systemImage: "xmark.circle") { bilag = nil }
                            .foregroundStyle(.red)
                    } else if soker {
                        HStack { ProgressView(); Text("Leter etter bilag …").foregroundStyle(.secondary) }
                    } else if !erUt {
                        Label("Ingen bilag valgt – velg et under. Alle linjer må ha bilag.", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    } else {
                        Label("Ingen bilag valgt – velg et under. Alle linjer må ha bilag.", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                        Button("Be om kvittering …", systemImage: "envelope") {
                            Task {
                                let til = await m.epost(for: mottaker)
                                kvittering = .lag(linje, mottaker: mottaker, epost: til)
                            }
                        }
                    }
                    DisclosureGroup("Andre bilag (\(max(treff.count - (bilag == nil ? 0 : 1), 0)))") {
                        ForEach(treffRader) { rad in
                            let d = rad.d
                            if d["id"].i != bilag?["id"].i {
                                Button { velgBilag(d) } label: { BilagRad(d: d, valgt: false, linjebelop: belop) }
                                    .foregroundStyle(.primary)
                            }
                        }
                        HStack {
                            TextField("Søk i innboksen", text: $egetSok).submitLabel(.search)
                                .onSubmit { Task { await sok(egetSok) } }
                        }
                    }
                } header: {
                    Text("Bilag")
                } footer: {
                    if case .bilag(_, let h) = status, !h.isEmpty { Text("Fiken: \(h)") }
                    else if kort.isEmpty && !soker { Text("Ingen bilag i innboksen har samme beløp, en dato nær banklinja eller samme navn. Søk under «Andre bilag».") }
                    else { Text("Forslagene over passer på beløp, dato eller navn – det står under hvert kort. Trykk for å velge.") }
                }

                // Når bilaget mangler: det som er funnet i kasserer-e-posten og i meldingene (0.9)
                if erUt && bilag == nil && !soker {
                    FunnetSeksjon(linje: linje, mottaker: mottaker) { navn in await ventPaa(navn) }
                }

                // Det som føres: felt i appens farge kan endres, grå felt med lås kommer fra banklinja
                Section {
                    if !erUt {
                        NavigationLink {
                            KontaktVelger(tittel: "Fra", kontakter: store.data.kontakter, valgt: $betaler, leverandor: false)
                        } label: {
                            EndreFelt(etikett: "Kunde (fra)", verdi: betaler?.navn, tom: "Ingen – valgfritt")
                        }
                    }
                    BeskrivelseFelt(tekst: $beskrivelse)
                    NavigationLink {
                        if erUt {
                            KontoVelger(kontoer: store.kostnadskontoer.isEmpty ? store.data.kontoer : store.kostnadskontoer, valgt: $konto)
                        } else {
                            KontoVelger(kontoer: inntektsvalg, valgt: $konto)
                        }
                    } label: {
                        KontoFelt(konto: konto, hvorfor: konto?.kode == foreslattKonto ? kontoHvorfor : nil)
                    }
                    KontoAdvarsel(konto: konto, inntekt: !erUt)
                    FastFelt(etikett: "Dato", verdi: datoTekst(linje.dato))
                    FastFelt(etikett: "Mva", verdi: erUt ? "Ingen mva-behandling" : "Utenfor mva")
                    FastFelt(etikett: "Beløp", verdi: kr(belop))
                    FastFelt(etikett: erUt ? "Betalt fra" : "Betalt til", verdi: m.valgt?.navn ?? "")
                } header: {
                    ForingsHode(inntekt: !erUt)
                } footer: {
                    Text("Felt i blågrønt kan du endre – trykk på dem. Grå felt med lås kommer fra banklinja.")
                }

                // Posteringen før ✓: debet og kredit, som bilagsjournalen i Fiken
                if let konto, let bank = m.valgt {
                    Section {
                        PosteringVisning(linjer: erUt
                            ? [.init(kode: konto.kode, navn: konto.navn ?? "", debet: belop, kredit: nil),
                               .init(kode: bank.kontokode, navn: bank.navn, debet: nil, kredit: belop)]
                            : [.init(kode: bank.kontokode, navn: bank.navn, debet: belop, kredit: nil),
                               .init(kode: konto.kode, navn: konto.navn ?? "", debet: nil, kredit: belop)])
                    } header: {
                        Text("Slik føres det i Fiken")
                    } footer: {
                        Text(erUt
                             ? "Kjøp\(bilag == nil ? "" : " med bilaget over"). Banklinja kvitteres ut."
                             : "Salg\(betaler.map { " til \($0.navn)" } ?? "")\(bilag == nil ? "" : " med bilaget over"). Banklinja kvitteres ut.")
                    }
                }

                if erUt {
                Section {
                    Toggle("Viderefakturer", isOn: $viderefakturer.animation())
                    if viderefakturer {
                        NavigationLink {
                            KontaktVelger(tittel: "Viderefakturer til", kontakter: store.kunder, valgt: $kunde, leverandor: false)
                        } label: {
                            LabeledContent("Kunde", value: kunde?.navn ?? "Velg")
                        }
                    }
                }
                }

                Section {
                    Button("Lagre som utkast") { Task { await registrer(ferdig: false) } }
                        .disabled(jobber || konto == nil)
                } footer: {
                    Text("Utkastet kan registreres senere her eller i Fiken.")
                }
            }

            // Ignorer som vanlig rad nederst, ikke i en «…»-meny i søylen (Tor 5.12.2026)
            Section {
                Button(linje.ignorert ? "Vis igjen" : "Ignorer linjen", systemImage: linje.ignorert ? "eye" : "eye.slash") {
                    Task {
                        try? await m.ignorer(linje, !linje.ignorert)
                        if let okt { okt.ferdig(nil) } else { lukk() }
                    }
                }
                .foregroundStyle(.secondary)
            }

            if let feil { Section { Text(feil).foregroundStyle(.red) } }
        }
        .navigationTitle(okt?.tittel ?? linje.tittel)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if nyHandel {
                ToolbarItem(placement: .confirmationAction) {
                    Button { bekreftRegistrer = true } label: {
                        if jobber { ProgressView() } else { Label("Registrer", systemImage: "checkmark") }
                    }
                    .disabled(jobber || !mangler.isEmpty)
                }
            }
        }
        .sheet(item: $kvittering) { KvitteringArk(f: $0) }
        .sheet(item: $forhandsvis) { k in
            let erValgt = k.d["id"].i == bilag?["id"].i
            NavigationStack {
                FikenBilagVisning(sti: k.d["fil"]["url"].s ?? "", navn: k.d["fil"]["name"].s ?? "Bilag")
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Lukk") { forhandsvis = nil } }
                        ToolbarItem(placement: .confirmationAction) {
                            if erValgt {
                                Button("Fjern valget", role: .destructive) { bilag = nil; forhandsvis = nil }
                            } else {
                                Button("Velg") { velgBilag(k.d); forhandsvis = nil }
                            }
                        }
                    }
            }
        }
        .confirmationDialog("Legge bilaget tilbake?", isPresented: Binding(get: { bekreftUtkast != nil }, set: { if !$0 { bekreftUtkast = nil } }),
                            titleVisibility: .visible, presenting: bekreftUtkast) { rad in
            Button("Legg tilbake og slett utkastet") { Task { await hentFraUtkast(rad.d) } }
            Button("Avbryt", role: .cancel) {}
        } message: { _ in
            Text("Bilaget flyttes tilbake til Fiken-innboksen og velges på denne linja. Utkastet slettes – ingenting er ført fra det.")
        }
        .confirmationDialog(erUt ? "Registrere kjøpet?" : "Registrere inntekten?", isPresented: $bekreftRegistrer, titleVisibility: .visible) {
            Button("Registrer \(kr(belop))") { Task { await registrer(ferdig: true) } }
            Button("Avbryt", role: .cancel) {}
        } message: {
            if erUt {
                Text("\(konto?.visning ?? "") · \(beskrivelse)\(bilagNavn.map { "\nBilag: \($0)" } ?? "")\(viderefakturer ? "\nViderefaktureres til \(kunde?.navn ?? "")" : "")\nBanklinjen kvitteres ut.")
            } else {
                Text("\(konto?.visning ?? "") · \(beskrivelse)\(betaler.map { "\nFra \($0.navn)" } ?? "")\(bilagNavn.map { "\nBilag: \($0)" } ?? "")\nBanklinjen kvitteres ut.")
            }
        }
        .confirmationDialog("Føre linjen?", isPresented: Binding(get: { bekreftLeggTil != nil }, set: { if !$0 { bekreftLeggTil = nil } }),
                            titleVisibility: .visible, presenting: bekreftLeggTil) { k in
            Button("\(k.handling.etikett): \(k.navn)") { Task { await utfor(k.handling) } }
            Button("Avbryt", role: .cancel) {}
        } message: { k in
            if case .betaling = k.handling {
                Text("Betalingen registreres på kjøpet, og banklinjen forsvinner fra Superføring.")
            } else {
                Text("Banklinjen kobles til det registrerte kjøpet og forsvinner fra Superføring.")
            }
        }
        .disabled(jobber)
        .task { await forbered() }
    }

    // MARK: Visning av forslaget om registrert kjøp

    @ViewBuilder private var eksisterende: some View {
        let e = detaljer?["aktivtForslag"]["eksisterendePosteringslinjeForslag"]
        ForEach((e?["bkbfPosteringLinjer"].a ?? []).compactMap { p in p["id"].i.map { JRad(id: $0, d: p) } }) { rad in
            let p = rad.d
            VStack(alignment: .leading, spacing: 2) {
                Text(e?["evtKontakt"]["navn"].s ?? "Registrert kjøp")
                Text("\(datoTekst(p["dato"].s)) · \(kr(p["belop"].d))").font(.subheadline).monospacedDigit()
                Text(p["posteringTekst"].s ?? "").font(.footnote).foregroundStyle(.secondary).lineLimit(2)
            }
        }
    }

    @ViewBuilder private var betalingsforslag: some View {
        let h = detaljer?["aktivtForslag"]["handel"]
        VStack(alignment: .leading, spacing: 2) {
            Text((h?["linjer"].a.compactMap { $0["beskrivelse"].s }.joined(separator: ", ")).flatMap { $0.isEmpty ? nil : $0 } ?? "Registrert kjøp")
            Text("Kjøp \(datoTekst(h?["dato"].s)) · \(kr(h?["totalBruttoNok"].d)) · gjenstår \(kr(h?["restbelopNok"].d))")
                .font(.footnote).foregroundStyle(.secondary).monospacedDigit()
        }
    }

    /// Kortene øverst: det valgte bilaget først, så treffene (samme beløp først)
    private var kort: [BilagKortRad] {
        var sett = Set<Int>()
        var ut: [BilagKortRad] = []
        if let b = bilag, let id = b["id"].i, sett.insert(id).inserted {
            ut.append(BilagKortRad(id: id, d: b, hvorfor: motsier(b) ? "Valgt – annet beløp" : (status.harBilag ? "Fikens forslag" : "Valgt")))
        }
        // Bare bilag appen kan forklare (beløp, dato, navn). Resten ligger under «Andre bilag».
        for t in treff.sorted(by: { poeng($0) > poeng($1) }) {
            guard let id = t["dokument"]["id"].i, let grunn = grunn(t), sett.insert(id).inserted else { continue }
            ut.append(BilagKortRad(id: id, d: t["dokument"], hvorfor: grunn))
        }
        return Array(ut.prefix(8))
    }

    /// Hvorfor et bilag kan passe: samme beløp, dato nær banklinja eller samme navn. nil = ingen grunn.
    /// Bilaget kan ikke høre til linja: kjent beløp som er et annet, eller en leverandørfaktura på en innbetaling
    private func motsier(_ d: J) -> Bool {
        if let b = d["gjettetInfo"]["belop"].d, b > 0, abs(b - belop) > 1 { return true }
        if !erUt, d["faktura"].b, d["gjettetInfo"]["belop"].d == nil { return true }
        return false
    }

    /// Hvor godt et bilag passer: samme beløp > samme navn > dato nær > ukjent; annet beløp nederst
    private func poeng(_ t: J) -> Int {
        let d = t["dokument"]
        if motsier(d) { return -1 }
        if t["belopTreff"].b { return 4 }
        guard let g = grunn(t) else { return 0 }
        if g.hasPrefix("Samme beløp") { return 4 }
        if g.hasPrefix("Navnet") { return 3 }
        return 1
    }

    private func grunn(_ t: J) -> String? {
        let d = t["dokument"]
        if motsier(d) { return nil }
        if t["belopTreff"].b { return "Samme beløp" }
        if let b = d["gjettetInfo"]["belop"].d, abs(b - belop) < 0.01 { return "Samme beløp" }
        if let bd = dag(d["gjettetInfo"]["dato"].s), let ld = dag(linje.dato) {
            let dager = Int((abs(bd.timeIntervalSince(ld)) / 86_400).rounded())
            if dager <= 5 { return dager == 0 ? "Samme dato" : "Dato \(dager) d. fra banklinja" }
        }
        if let navn = mottaker?.lowercased() {
            let tekst = [d["navn"].s, d["beskrivelse"].s, d["fil"]["name"].s].compactMap { $0 }.joined(separator: " ").lowercased()
            if let ord = navn.split(whereSeparator: { !$0.isLetter }).map(String.init).first(where: { $0.count > 3 && tekst.contains($0) }) {
                return "Navnet «\(ord.capitalized)»"
            }
        }
        return nil
    }

    private func listeTekst(_ a: [String]) -> String {
        a.count <= 1 ? (a.first ?? "") : a.dropLast().joined(separator: ", ") + " og " + a.last!
    }

    /// Det som må på plass før ✓ kan trykkes
    private var mangler: [String] {
        var a: [String] = []
        if bilag == nil { a.append("bilag") }
        if konto == nil { a.append("konto") }
        else if !erUt, let k = konto, !inntektsvalg.contains(where: { $0.kode == k.kode }) { a.append("en inntektskonto") }
        if beskrivelse.trimmingCharacters(in: .whitespaces).isEmpty { a.append("beskrivelse") }
        if erUt && viderefakturer && kunde == nil { a.append("kunde å viderefakturere til") }
        return a
    }

    private var bilagNavn: String? {
        guard let b = bilag else { return nil }
        return b["beskrivelse"].s.flatMap { $0.isEmpty ? nil : $0 } ?? b["fil"]["name"].s ?? b["navn"].s ?? "Bilag"
    }

    /// Bilagstreffene med dokument-id som ID, så listen ikke hopper
    private var treffRader: [JRad] {
        var sett = Set<Int>()
        return treff.sorted(by: { poeng($0) > poeng($1) }).compactMap { t in
            guard let id = t["dokument"]["id"].i, sett.insert(id).inserted else { return nil }
            return JRad(id: id, d: t["dokument"])
        }
    }

    // MARK: E-post med samme beløp

    private struct EpostTreff: Identifiable {
        let e: Epost
        let v: Vedlegg
        var id: Int { v.id }
    }

    private var epostTreff: [EpostTreff] {
        let former = [String(format: "%.2f", belop), String(format: "%.2f", belop).replacingOccurrences(of: ".", with: ",")]
        return store.data.epost.flatMap { e in (e.vedlegg ?? []).map { EpostTreff(e: e, v: $0) } }.filter { t in
            guard t.v.sendt == nil, let innhold = t.v.tekst else { return false }
            let n = innhold.replacingOccurrences(of: "\u{00a0}", with: "").replacingOccurrences(of: " ", with: "")
            return former.contains { n.contains($0) }
        }
    }

    // MARK: Utfylling

    private func forbered() async {
        if detaljer == nil, let d = try? await web.get("bank/bkbf/linjer/\(linje.id)") { m.detaljer[linje.id] = d }
        try? await web.post("bank/bkbf/hentEventuellManglendeFolioMetadata/\(linje.id)", [String: Any]())
        guard nyHandel else { return }
        if let data = try? await API.utkast(belop: belop) {
            utkastListe = J(try? JSONSerialization.jsonObject(with: data))["utkast"].a.enumerated().map { JRad(id: $0.offset, d: $0.element) }
        }
        // Fikens eget forslag velges bare når beløpet ikke motsier det (Tor 5.12.2026: Google-faktura på noen
        // hundrelapper foreslått til en innbetaling på 184 000 kr)
        if case .bilag(let d, _) = status, bilag == nil, !motsier(d) { bilag = d }
        await sok(linje.tekst)
        if bilag == nil, let beste = treff.first(where: { $0["belopTreff"].b && !motsier($0["dokument"]) }) { bilag = beste["dokument"] }
        fyllUt()
    }

    private func velgBilag(_ d: J) {
        bilag = d
        utfylt = false
        fyllUt()
    }

    /// Fyller ut beskrivelse og konto: først det appen har lært, så leverandørhistorikken
    private func fyllUt() {
        guard !utfylt else { return }
        utfylt = true
        let b = bilag
        beskrivelse = b?["beskrivelse"].s.flatMap { $0.isEmpty ? nil : $0 } ?? mottaker ?? linje.tittel
        let nokler = laeringsnokler
        if !erUt { fyllUtInntekt(nokler); return }
        if let l = store.laertKonto(nokler), let k = store.konto(l.konto) {
            konto = k
            kontoHvorfor = l.hvorfor
        } else {
            let alt = [b?["beskrivelse"].s, b?["navn"].s, b?["gjettetInfo"]["orgnummer"].s, linje.tittel, linje.tekst, mottaker]
                .compactMap { $0 }.joined(separator: "\n")
            let f = Tolker.forslag(tekst: alt, data: store.data)
            konto = store.konto(f.konto)
            kontoHvorfor = f.leverandornavn.map { "Pleier å føres slik for \($0)" }
        }
        foreslattKonto = konto?.kode
        if let id = UserDefaults.standard.object(forKey: "viderefaktureringKunde") as? Int {
            kunde = store.data.kontakter.first { $0.id == id }
        }
    }

    /// Inntektskontoene, de foreningen bruker mest først
    private var inntektsvalg: [Konto] {
        let forst = ["3910", "3908", "3901", "3900", "3291", "3602", "3906", "3907", "8040"]
        let alle = store.inntektskontoer + store.data.kontoer.filter { ("8000"..."8099").contains($0.kode) }
        return forst.compactMap { k in alle.first { $0.kode == k } } + alle.filter { !forst.contains($0.kode) }
    }

    /// Innbetaling: konto og avsender fra det appen har lært, ellers fra kjente avsendere.
    /// Kjente mønstre (Fiken-historikken 2026): kontingenten fra forbundet føres som salg til Norsk Lokomotivførerforbund på 3910.
    private func fyllUtInntekt(_ nokler: [String]) {
        let tekst = [mottaker, linje.tittel, linje.tekst].compactMap { $0 }.joined(separator: " ").lowercased()
        let ren = linje.tekst.replacingOccurrences(of: "OPPGAVE ", with: "").replacingOccurrences(of: "OVERFØRT ", with: "")
            .trimmingCharacters(in: .whitespaces)
        if bilag == nil || beskrivelse.lowercased() == "ukjent" { beskrivelse = ren }
        if betaler == nil, let navn = mottaker?.lowercased(), navn != "ukjent", navn.count >= 3 {
            betaler = store.data.kontakter.first { $0.navn.lowercased() == navn }
        }
        // Læringen deles med kjøp: en kostnadskonto (f.eks. 7798) fra et kjøp hos samme mottaker
        // passer ikke på en innbetaling – Fiken avviser den («Linje mangler mva-kode»). Bruk bare inntektskontoer.
        if let l = store.laertKonto(nokler), let k = store.konto(l.konto), inntektsvalg.contains(where: { $0.kode == k.kode }) {
            konto = k
            kontoHvorfor = l.hvorfor
            if let t = l.tekst, !t.isEmpty { beskrivelse = t }
        } else if tekst.contains("lokomotivførerforbund") {
            konto = store.konto("3910")
            kontoHvorfor = "Kontingenten fra forbundet føres på 3910"
            beskrivelse = "Kontingent forbundet"
            if betaler == nil { betaler = store.data.kontakter.first { $0.navn.lowercased().contains("lokomotivførerforbund") } }
        } else if tekst.contains("vipps") {
            konto = store.konto("3908")
            kontoHvorfor = "Utbetaling fra Vipps – sjekk hva salget gjaldt"
            beskrivelse = "Vipps-salg"
        } else {
            konto = nil
            kontoHvorfor = "Velg kontoen – appen husker valget til neste gang"
        }
        foreslattKonto = konto?.kode
    }

    private var laeringsnokler: [String] {
        Store.laeringsnokler(orgnr: bilag?["gjettetInfo"]["orgnummer"].s, navn: mottaker,
                             tekster: [bilag?["beskrivelse"].s, beskrivelse])
    }

    // MARK: Fiken

    private func sok(_ tekst: String) async {
        soker = true
        defer { soker = false }
        do {
            let r = try await web.post("ai?cmd=sokEtterBilag", ["belop": linje.belop, "dato": linje.dato, "linjetekst": tekst])
            treff = r.a.sorted { ($0["poengsum"].d ?? 0) > ($1["poengsum"].d ?? 0) }
        } catch { feil = error.localizedDescription }
    }

    /// Fiken trenger noen sekunder på å ta imot en fil i innboksen: søk til den dukker opp (maks ca. 12 s) og velg den
    private func ventPaa(_ navn: String) async {
        let n = navn.lowercased()
        func passer(_ t: J) -> Bool {
            let d = (t["dokument"]["navn"].s ?? t["dokument"]["fil"]["name"].s ?? "").lowercased()
            return !n.isEmpty && (d == n || d.hasPrefix(String(n.prefix(20))))
        }
        for _ in 0..<6 {
            try? await Task.sleep(for: .seconds(2))
            await sok(linje.tekst)
            if treff.contains(where: passer) { break }
        }
        if let ny = treff.first(where: passer) { velgBilag(ny["dokument"]) }
        else { await sok("") }
    }

    private func hentFraEpost(_ v: Vedlegg) async {
        sendtEpost.insert(v.id)
        do {
            _ = try await API.handling("send_til_innboks", ["vedlegg_id": v.id])
            // Fiken trenger noen sekunder på å ta imot filen i innboksen; søk til den dukker opp (maks ca. 12 s)
            for _ in 0..<6 {
                try? await Task.sleep(for: .seconds(2))
                await sok(linje.tekst)
                if treff.contains(where: { ($0["dokument"]["navn"].s ?? "") == (v.filnavn ?? "-") }) { break }
            }
            if let ny = treff.first(where: { ($0["dokument"]["navn"].s ?? "") == (v.filnavn ?? "-") }) { velgBilag(ny["dokument"]) }
        } catch { feil = error.localizedDescription }
    }

    /// Flytter bilaget fra et påbegynt utkast tilbake til innboksen (Fikens eget valg ved sletting) og velger det
    private func hentFraUtkast(_ u: J) async {
        guard let uuid = u["uuid"].s else { return }
        let navn = u["bilag"].a.first?["navn"].s
        jobber = true
        defer { jobber = false }
        do {
            try await web.delete("handelsutkast/\(uuid)?flyttBilagTilInnboks=true")
            utkastListe.removeAll { $0.d["uuid"].s == uuid }
            guard let navn else { return }
            for _ in 0..<6 {
                await sok(linje.tekst)
                if let t = treff.first(where: { ($0["dokument"]["fil"]["name"].s ?? $0["dokument"]["navn"].s) == navn }) {
                    velgBilag(t["dokument"]); return
                }
                try? await Task.sleep(for: .seconds(2))
            }
            store.melding = "Bilaget «\(navn)» er lagt tilbake i innboksen. Finn det under «Andre bilag»."
        } catch { feil = error.localizedDescription }
    }

    private func utfor(_ h: Klarhandling) async {
        jobber = true
        defer { jobber = false }
        let pts = m.poengFor(linje)
        do {
            try await m.utfor(linje, h)
            Task { await store.last() }
            if let okt { okt.ferdig(pts); return }
            store.melding = "Ført. Linjen er kvittert ut. +\(pts) poeng"
            lukk()
        } catch { feil = error.localizedDescription }
    }

    private func registrer(ferdig: Bool) async {
        guard let bank = m.valgt, let konto else { return }
        if !erUt, !inntektsvalg.contains(where: { $0.kode == konto.kode }) {
            feil = "\(konto.visning) er ikke en inntektskonto. Velg en inntektskonto for innbetalingen."
            return
        }
        jobber = true
        defer { jobber = false }
        feil = nil
        let uuid = UUID().uuidString.lowercased()
        var utkastLaget = false
        // Innbetaling: salg med samme mva-kode som foreningen har brukt i Fiken (kontingent fra forbundet 2026)
        var body: [String: Any] = [
            "uuid": uuid,
            "type": erUt ? "KJOP" : "SALG",
            "linjer": [["brutto": belop, "netto": belop,
                        "mvaKode": erUt ? "KJØP_INGEN_MVABEHANDLING" : "SALG_FRITATT_FOR_MVA_UTENFOR_AVGIFTSOMRÅDET",
                        "kontokode": konto.kode, "tekst": beskrivelse, "dimensjoner": [String: Any]()]],
            "bilag": bilag.flatMap { $0["fil"].v }.map { [$0] } ?? [Any](),
            "betalt": true,
            "delbetaling": [[
                "kontoutskriftAnalysertLinje": linje.id,
                "kontokode": bank.kontokode,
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
        if !erUt, let betaler { body["kontakt"] = ["id": betaler.id] }
        do {
            try await web.post("handelsutkast/\(uuid)", body)
            utkastLaget = true
            // Lær av valget (og av rettelsen, hvis Tor byttet konto)
            store.laer(laeringsnokler, konto: konto.kode, tekst: beskrivelse)
            guard ferdig else {
                if let okt { okt.ferdig(nil); return }
                store.melding = "Lagret som utkast i Fiken."
                lukk()
                return
            }
            let pts = m.poengFor(linje)
            let b = String(format: "%.2f", belop)
            let r = try await web.post("handelsutkast/\(uuid)?cmd=opprettPosteringer&totalbelopKontrollsumBrutto=\(b)&totalbelopKontrollsumNetto=\(b)")
            var melding = "Registrert. Linjen er kvittert ut."
            if erUt, viderefakturer, let kunde, let kjop = r["handelId"].i {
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
            m.gi(linje, pts: pts)
            m.linjer.removeAll { $0.id == linje.id }
            Task { await store.last() }
            if let okt {
                // Bare feil i viderefaktureringen trenger en melding midt i økta
                if melding.contains("feilet") { store.melding = melding }
                okt.ferdig(pts)
                return
            }
            store.melding = melding + " +\(pts) poeng"
            lukk()
        } catch {
            // Feilet registreringen etter at utkastet ble laget: slett utkastet (bilaget tilbake i innboksen),
            // så et nytt forsøk ikke etterlater dobbelt utkast i Fiken
            if ferdig, utkastLaget { _ = try? await web.delete("handelsutkast/\(uuid)?flyttBilagTilInnboks=true") }
            feil = error.localizedDescription
        }
    }
}

private struct BilagKortRad: Identifiable {
    let id: Int
    let d: J
    let hvorfor: String?
}

private struct BilagRad: View {
    let d: J
    let valgt: Bool
    var linjebelop: Double? = nil
    var body: some View {
        let g = d["gjettetInfo"]
        let annet = linjebelop.flatMap { l in g["belop"].d.map { abs($0 - l) > 1 && $0 > 0 } } ?? false
        HStack(spacing: 12) {
            Image(systemName: valgt ? "checkmark.circle.fill" : (d["faktura"].b ? "doc.text" : "receipt"))
                .foregroundStyle(valgt ? Color.accentColor : .secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(d["beskrivelse"].s.flatMap { $0.isEmpty ? nil : $0 } ?? d["navn"].s ?? "Bilag").lineLimit(1)
                Text([g["dato"].s.map { datoTekst($0) }, g["belop"].d.map { kr($0) }, d["fil"]["name"].s ?? d["navn"].s]
                        .compactMap { $0 }.joined(separator: " · "))
                    .font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                if annet, let b = g["belop"].d {
                    Text("Annet beløp: \(kr(b))").font(.caption).foregroundStyle(.orange).monospacedDigit()
                }
            }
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

/// En JSON-rad fra Fiken med stabil ID (til ForEach)
struct JRad: Identifiable {
    let id: Int
    let d: J
}
