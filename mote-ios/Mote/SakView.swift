import SwiftUI

/// Én sak: hva som er nytt, sammendrag, forslag til vedtak, vedtaket, saksframstillingen, standpunkt og notater.
struct SakView: View {
    @Environment(Store.self) private var store
    let sakId: String
    @State private var notater = ""
    @State private var ki = false
    @State private var kiStart: String?
    @State private var visHele = false
    @State private var velgFil = false
    @State private var skann = false
    @State private var lagre: Task<Void, Never>?
    @State private var viErHerTrykket = 0
    @FocusState private var skriver: Bool
    @State private var gang: [Gangsteg] = []

    private var sak: Sak? { store.sak(sakId) }
    private var vedlegg: [Dokument] { (store.dokumenter[sak?.mote_id ?? ""] ?? []).filter { $0.sak_id == sakId } }
    private var andreDok: [Dokument] {
        gang.filter { $0.sak_id != sakId }.flatMap { g in (store.dokumenter[g.mote_id] ?? []).filter { $0.sak_id == g.sak_id } }
    }

    var body: some View {
        List {
            if let sak {
                if !sak.endringer.isEmpty && sak.status != "aktiv" {
                    Section {
                        ForEach(Array(sak.endringer.enumerated()), id: \.offset) { _, e in
                            Label {
                                VStack(alignment: .leading) {
                                    Text(e.hva ?? "Endret")
                                    if let d = e.dato { Text(d).font(.caption).foregroundStyle(.secondary) }
                                }
                            } icon: { Image(systemName: "exclamationmark.circle").foregroundStyle(.orange) }
                        }
                    } header: { Text("Nytt siden sist") }
                }

                if let s = sak.sammendrag {
                    Section("Kort fortalt") { Text(s).textSelection(.enabled) }
                }

                // Saken har vært eller skal opp i flere møter (utsatt / sendt videre) (Tor 3.12.2026)
                if !gang.isEmpty {
                    Section {
                        ForEach(gang) { g in
                            if g.sak_id == sakId {
                                GangRad(steg: g, denne: true)
                            } else {
                                NavigationLink { SakView(sakId: g.sak_id) } label: { GangRad(steg: g, denne: false) }
                            }
                        }
                    } header: { Text("Sakens gang") }
                }
                if let f = sak.forslag {
                    Section("Forslag til vedtak") { Text(f).textSelection(.enabled) }
                }
                if let v = sak.vedtak {
                    Section {
                        Label { Text(v).bold().textSelection(.enabled) } icon: {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                        }
                    } header: { Text("Vedtak") }
                }
                if let u = sak.utfall, !u.isEmpty {
                    Section("Fra referatet") { Text(u).textSelection(.enabled) }
                }

                if sak.skalVedtas {
                    Section {
                        Picker("Mitt standpunkt", selection: standpunkt) {
                            Text("Ikke valgt").tag(Standpunkt?.none)
                            ForEach(Standpunkt.allCases) { s in Label(s.navn, systemImage: s.symbol).tag(Optional(s)) }
                        }
                        Button("Hjelp meg ta stilling", systemImage: "sparkles") {
                            kiStart = "Hjelp meg å ta stilling til denne saken: argumenter for og mot, kostnader, sammenheng med tidligere vedtak, hva jeg bør spørre om, og et forslag til standpunkt."
                            ki = true
                        }
                    } header: { Text("Mitt standpunkt") }
                }

                // Opptak og referat fra saken (2.12.2026)
                let opptak = OpptakStore.shared.opptak(forSak: sak)
                Section("Opptak og referat") {
                    ForEach(opptak) { o in
                        NavigationLink { OpptakView(moteId: sak.mote_id, opptakId: o.id, sakId: sak.id) } label: { OpptakRad(opptak: o) }
                    }
                    #if os(iOS)
                    if opptak.isEmpty {
                        NavigationLink { OpptakView(moteId: sak.mote_id, sakId: sak.id) } label: {
                            Label("Ta opp denne saken", systemImage: "waveform")
                        }
                    }
                    #endif
                }

                Section("Mine notater") {
                    TextField("Notater til saken …", text: $notater, axis: .vertical)
                        .focused($skriver)
                        .lineLimit(3...20)
                        .onChange(of: notater) { _, ny in lagreNotat(ny, sak) }
                }

                if !sak.tekst_md.isEmpty {
                    Section("Saksframstilling") {
                        let lang = sak.tekst_md.count > 1800
                        MarkdownTekst(tekst: lang && !visHele ? String(sak.tekst_md.prefix(1800)) + " …" : sak.tekst_md)
                        if lang {
                            Button(visHele ? "Vis mindre" : "Les hele saken") { withAnimation { visHele.toggle() } }
                        }
                    }
                }

                Section("Dokumenter til saken") {
                    ForEach(vedlegg) { DokumentRad(dok: $0) }
                    if vedlegg.isEmpty && !andreDok.isEmpty {
                        Text("Ingen egne dokumenter i dette møtet ennå.").foregroundStyle(.secondary)
                    }
                    Button("Legg til vedlegg eller egen info", systemImage: "paperclip") { velgFil = true }
                    #if os(iOS)
                    if DokumentSkanner.kanSkanne {
                        Button("Skann papir med kameraet", systemImage: "doc.viewfinder") { skann = true }
                    }
                    #endif
                }

                // Dokumentene fra de andre møtene saken har vært oppe i
                ForEach(gang.filter { $0.sak_id != sakId }) { g in
                    let dk = (store.dokumenter[g.mote_id] ?? []).filter { $0.sak_id == g.sak_id }
                    if !dk.isEmpty {
                        Section {
                            ForEach(dk) { DokumentRad(dok: $0) }
                        } header: { Text("Fra \(g.mote_tittel)") }
                    }
                }
            } else {
                ContentUnavailableView("Fant ikke saken", systemImage: "questionmark.folder")
            }
        }
        .navigationTitle(sak.map { $0.nr.map { "Sak \($0)" } ?? "Sak" } ?? "Sak")
        .navigationSubtitle(sak?.tittel ?? "")
        .innebygdTittel()
        .scrollDismissesKeyboard(.interactively)
        .task {
            if sak == nil, let m = store.saker.first(where: { $0.value.contains { $0.id == sakId } })?.key { await store.lastMote(m) }
            notater = sak?.mine_notater ?? ""
            if let s = sak, !s.lest { store.oppdaterSak(s, ["lest": true]) }
            gang = await store.sakensGang(sakId)
        }
        .toolbar {
            #if os(iOS)
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Ferdig") { skriver = false }.bold()
            }
            #endif
            ToolbarItemGroup(placement: .nede) {
                if let s = sak, OpptakStore.shared.erAktivt(forMote: s.mote_id) {
                    Button("Vi er her", systemImage: "mappin.and.ellipse") { OpptakStore.shared.viErHer(s); viErHerTrykket += 1 }
                }
                Button("Spør om saken", systemImage: "sparkles") { kiStart = nil; ki = true }
            }
        }
        .sensoryFeedback(.success, trigger: viErHerTrykket)
        .sheet(isPresented: $ki) {
            KIArk(moteId: sak?.mote_id, sakId: sakId, tittel: sak?.tittel ?? "Spør om saken", forslag: [
                "Forklar saken kort og enkelt",
                "Hva har vi vedtatt tidligere i lignende saker?",
                "Hva er nytt i saken siden forrige utsending?",
                "Hvilke spørsmål bør jeg stille i møtet?",
            ], startSporsmal: kiStart).environment(store)
        }
        #if os(iOS)
        .fullScreenCover(isPresented: $skann) {
            DokumentSkanner { skanning in
                skann = false
                guard let skanning, let s = sak else { return }
                Task {
                    if let r = await skanning.lagPDFogTekst() {
                        try? await store.lastOpp(fil: r.fil, moteId: s.mote_id, sakId: s.id, rolle: "eget", tekst: r.tekst)
                    }
                    await store.lastMote(s.mote_id)
                    await store.ventPaaTolking(s.mote_id)
                }
            }
            .ignoresSafeArea()
        }
        #endif
        .fileImporter(isPresented: $velgFil, allowedContentTypes: [.pdf, .plainText, .data], allowsMultipleSelection: true) { res in
            guard case .success(let filer) = res, let s = sak else { return }
            Task {
                for f in filer { try? await store.lastOpp(fil: f, moteId: s.mote_id, sakId: s.id, rolle: "eget") }
                await store.lastMote(s.mote_id)
                await store.ventPaaTolking(s.mote_id)
            }
        }
    }

    private var standpunkt: Binding<Standpunkt?> {
        Binding {
            sak?.mitt_standpunkt.flatMap(Standpunkt.init(rawValue:))
        } set: { ny in
            if let s = sak { store.settStandpunkt(s, ny) }
        }
    }

    private func lagreNotat(_ tekst: String, _ sak: Sak) {
        lagre?.cancel()
        lagre = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, tekst != store.sak(sakId)?.mine_notater else { return }
            store.oppdaterSak(sak, ["mine_notater": tekst])
        }
    }
}

/// Ett møte i saksgangen: dato og møte, og hva som skjedde der
struct GangRad: View {
    let steg: Gangsteg
    let denne: Bool
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: denne ? "smallcircle.filled.circle.fill" : (steg.vedtak != nil ? "checkmark.circle.fill" : "arrow.turn.down.right"))
                .foregroundStyle(denne ? AnyShapeStyle(.tint) : (steg.vedtak != nil ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary)))
                .frame(width: 28, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(steg.mote_tittel).font(.body.weight(denne ? .semibold : .regular))
                    if denne { Text("Denne").font(.caption2.bold()).foregroundStyle(.tint) }
                }
                Text([steg.dato, steg.nr.map { "Sak \($0)" }].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary)
                if let t = steg.vedtak ?? steg.utfall, !t.isEmpty {
                    Text(t).font(.footnote).foregroundStyle(.secondary).lineLimit(3)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}
