import SwiftUI
import UniformTypeIdentifiers

/// Ett møte: sammendrag, saksliste (med nytt/endret og standpunkt), dokumentene og Tors notater.
struct MoteView: View {
    @Environment(Store.self) private var store
    @Environment(\.openURL) private var openURL
    let moteId: String
    /// På Mac står sakslista (og opptakene) i menyen til venstre, så her vises bare resten av møtet
    var sakslisteIMenyen = false
    @State private var notater = ""
    @State private var visKI = false
    @State private var kiStart: String?
    @State private var velgFil = false
    @State private var lasterOpp = false
    @State private var skann = false
    @State private var oppsummerer = false
    #if os(macOS)
    @State private var macOpptak: OpptakLenke?
    @State private var macSak: String?
    #endif
    @FocusState private var skriver: Bool

    private var mote: Mote? { store.mote(moteId) }
    private var saker: [Sak] { store.saker[moteId] ?? [] }
    private var dokumenter: [Dokument] { store.dokumenter[moteId] ?? [] }
    private var vedtakssaker: [Sak] { saker.filter { $0.skalVedtas && $0.status != "trukket" } }
    /// Forrige møte i samme organ (vises som egen post, med sammendraget).
    private var forrige: Mote? {
        guard let m = mote, let start = m.startDato, !m.organ.isEmpty else { return nil }
        return store.moter.filter { $0.organ == m.organ && $0.id != m.id && ($0.startDato ?? .distantFuture) < start }
            .max { ($0.startDato ?? .distantPast) < ($1.startDato ?? .distantPast) }
    }
    private var utenStandpunkt: Int { vedtakssaker.filter { $0.mitt_standpunkt == nil }.count }

    var body: some View {
        List {
            if let m = mote {
                Section {
                    LabeledContent("Tid", value: Dato.medTid(m.startDato))
                    if let s = m.sted, !s.isEmpty { LabeledContent("Sted", value: s) }
                    if m.erKommende, !vedtakssaker.isEmpty {
                        LabeledContent("Ta stilling") {
                            Text(utenStandpunkt == 0 ? "Alle \(vedtakssaker.count) klare" : "\(utenStandpunkt) av \(vedtakssaker.count) gjenstår")
                                .foregroundStyle(utenStandpunkt == 0 ? .green : .orange)
                        }
                    }
                    let nye = saker.filter { !$0.lest && ($0.status == "ny" || $0.status == "endret") }.count
                    if nye > 0 {
                        Label("\(nye) saker er nye eller endret siden sist", systemImage: "exclamationmark.circle")
                            .foregroundStyle(.orange)
                    }
                }
                if let s = m.sammendrag {
                    Section("Sammendrag") { Text(s).textSelection(.enabled) }
                }
                if let f = forrige {
                    Section {
                        NavigationLink(value: MoteLenke(id: f.id)) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(f.tittel).font(.headline)
                                Text(Dato.kort(f.startDato)).font(.subheadline).foregroundStyle(.secondary)
                                if let s = f.sammendrag {
                                    Text(s).font(.subheadline).foregroundStyle(.secondary).lineLimit(5)
                                }
                            }
                        }
                    } header: {
                        Text("Forrige møte i \(m.organKort)")
                    }
                }
            }

            if !sakslisteIMenyen {
            // Opptak og referat for hele møtet. Opptak fra en sak står rett under saken i sakslista (2.12.2026).
            Section {
                let opp = OpptakStore.shared.opptak(forMote: moteId).filter { !$0.gjelderEn(av: saker) }
                if OpptakStore.shared.erAktivt(forMote: moteId), OpptakStore.shared.aktivt?.sak_id == nil {
                    opptakLenke(OpptakLenke(moteId: moteId)) {
                        Label("Opptak pågår · \(Opptak.tid(OpptakStore.shared.sekunder))", systemImage: "record.circle").foregroundStyle(.red)
                    }
                } else if opp.isEmpty {
                    opptakLenke(OpptakLenke(moteId: moteId)) { Label("Ta opp møtet", systemImage: "waveform") }
                }
                ForEach(opp) { o in
                    opptakLenke(OpptakLenke(moteId: moteId, opptakId: o.id)) { OpptakRad(opptak: o) }
                }
            }

            // Programmet med tider, pauser og måltider – så lenge møtet pågår eller er kommende (Tor 2.12.2026)
            if let m = mote {
                ForEach(m.programDager()) { dag in
                    Section {
                        ForEach(dag.punkter) { l in programRad(l) }
                    } header: {
                        Text(dag.tittel)
                    }
                }
            }

            Section {
                ForEach(saker) { sak in
                    sakMedOpptak(sak)
                }
                if saker.isEmpty && store.lasterMote.contains(moteId) {
                    HStack { ProgressView(); Text("Henter sakslista …").foregroundStyle(.secondary) }
                } else if saker.isEmpty {
                    Text("Ingen saksliste ennå. Del sakspapirene til appen, så leser Claude dem inn.")
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Saksliste")
            }

            }

            Section("Mine notater") {
                TextField("Notater til møtet …", text: $notater, axis: .vertical)
                    .focused($skriver)
                    .lineLimit(3...20)
                    .onChange(of: notater) { _, ny in lagreNotat(ny) }
            }

            Section("Dokumenter") {
                ForEach(dokumenter) { d in
                    DokumentRad(dok: d)
                        .swipeActions(edge: .trailing) {
                            Button("Slett", systemImage: "trash", role: .destructive) { store.slett(d) }
                        }
                }
                if let u = mote?.kildeURL, dokumenter.isEmpty {
                    Button("Åpne kilden", systemImage: "arrow.up.right.square") { openURL(u) }
                }
                Button("Legg til dokument", systemImage: "doc.badge.plus") { velgFil = true }
                #if os(iOS)
                if DokumentSkanner.kanSkanne {
                    Button("Skann papir med kameraet", systemImage: "doc.viewfinder") { skann = true }
                }
                #endif
                if lasterOpp { HStack { ProgressView(); Text("Laster opp …").foregroundStyle(.secondary) } }
            }
        }
        .navigationTitle(mote?.tittel ?? "Møte")
        .navigationSubtitle(mote?.organ ?? "")
        .navigationDestination(for: String.self) { SakView(sakId: $0) }
        .navigationDestination(for: MoteLenke.self) { MoteView(moteId: $0.id) }
        .navigationDestination(for: OpptakLenke.self) { OpptakView(moteId: $0.moteId) }
        .refreshable { await store.lastMote(moteId); await OpptakStore.shared.hent() }
        .scrollDismissesKeyboard(.interactively)
        .task(id: moteId) {
            Task { await OpptakStore.shared.hent() }
            await store.lastMote(moteId)
            notater = mote?.mine_notater ?? ""
        }
        .toolbar {
            #if os(iOS)
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Ferdig") { skriver = false }.bold()
            }
            #endif
            #if os(macOS)
            if !sakslisteIMenyen {
                ToolbarItem(placement: .primaryAction) { SakVisningMeny(moteId: moteId) }
            }
            #endif
            ToolbarItemGroup(placement: .oppe) {
                Menu("Mer", systemImage: "ellipsis.circle") {
                    Button(oppsummerer ? "Oppsummerer …" : "Lag sammendrag på nytt", systemImage: "text.badge.star") {
                        Task { oppsummerer = true; await store.oppsummer(moteId); oppsummerer = false }
                    }
                    if let m = mote {
                        Button(m.forberedt ? "Ikke ferdig forberedt" : "Ferdig forberedt", systemImage: "checkmark.seal") {
                            store.oppdaterMote(moteId, ["forberedt": !m.forberedt])
                        }
                        if let u = m.kildeURL {
                            Button("Åpne kilden", systemImage: "arrow.up.right.square") { openURL(u) }
                        }
                    }
                }
            }
            ToolbarItemGroup(placement: .nede) {
                Button("Spør Claude", systemImage: "sparkles") { kiStart = nil; visKI = true }
                #if os(iOS)
                Menu("Legg til dokument", systemImage: "doc.badge.plus") {
                    if DokumentSkanner.kanSkanne {
                        Button("Skann papir", systemImage: "doc.viewfinder") { skann = true }
                    }
                    Button("Velg fil", systemImage: "folder") { velgFil = true }
                }
                #else
                Button("Legg til dokument", systemImage: "doc.badge.plus") { velgFil = true }
                #endif
            }
        }
        #if os(macOS)
        .sheet(item: $macOpptak) { l in
            NavigationStack { OpptakView(moteId: l.moteId, opptakId: l.opptakId, sakId: l.sakId) }
                .frame(minWidth: 560, minHeight: 620)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Lukk") { macOpptak = nil } } }
        }
        .sheet(item: Binding(get: { macSak.map { SakLenke(id: $0) } }, set: { macSak = $0?.id })) { l in
            NavigationStack { SakView(sakId: l.id) }
                .frame(minWidth: 560, minHeight: 620)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Lukk") { macSak = nil } } }
        }
        #endif
        .sheet(isPresented: $visKI) {
            KIArk(moteId: moteId, sakId: nil, tittel: "Spør om møtet", forslag: [
                "Hva er de viktigste sakene, og hva må jeg ta stilling til?",
                "Hva er nytt eller endret siden forrige utsending?",
                "Hva har vi vedtatt tidligere om sakene på dette møtet?",
                mote?.erKommende == false ? "Oppsummer møtet og vedtakene" : "Lag en huskeliste til møtet",
            ], startSporsmal: kiStart).environment(store)
        }
        .fileImporter(isPresented: $velgFil, allowedContentTypes: [.pdf, .plainText, UTType("org.openxmlformats.wordprocessingml.document") ?? .data, .data],
                      allowsMultipleSelection: true) { res in
            guard case .success(let filer) = res else { return }
            Task {
                lasterOpp = true
                defer { lasterOpp = false }
                for f in filer { try? await store.lastOpp(fil: f, moteId: moteId) }
                await store.lastMote(moteId)
                await store.ventPaaTolking(moteId)
            }
        }
        .sensoryFeedback(.selection, trigger: saker.map(\.mitt_standpunkt))
        #if os(iOS)
        // Skann sakspapirer på papir: PDF + tekst lest av på telefonen, så leser Claude dem inn som andre dokumenter.
        .fullScreenCover(isPresented: $skann) {
            DokumentSkanner { skanning in
                skann = false
                guard let skanning else { return }
                Task {
                    lasterOpp = true
                    defer { lasterOpp = false }
                    if let r = await skanning.lagPDFogTekst() {
                        try? await store.lastOpp(fil: r.fil, moteId: moteId, rolle: "saksliste", tekst: r.tekst)
                    }
                    await store.lastMote(moteId)
                    await store.ventPaaTolking(moteId)
                }
            }
            .ignoresSafeArea()
        }
        #endif
        // Dra filer inn i møtet (Mac og iPad), som «Legg til dokument».
        .dropDestination(for: URL.self) { urler, _ in
            let filer = urler.filter(\.isFileURL)
            guard !filer.isEmpty else { return false }
            Task {
                lasterOpp = true
                defer { lasterOpp = false }
                for f in filer { try? await store.lastOpp(fil: f, moteId: moteId) }
                await store.lastMote(moteId)
                await store.ventPaaTolking(moteId)
            }
            return true
        }
    }

    @State private var lagreOppgave: Task<Void, Never>?

    /// Saken, og rett under den opptaket og referatet fra saken
    @ViewBuilder private func sakMedOpptak(_ sak: Sak) -> some View {
        #if os(macOS)
        // Mac, visningen «folder seg ut i lista»: alt om saken rett under tittelen (Tor 2.12.2026)
        DisclosureGroup {
            SakUtvidet(sak: sak, aapneOpptak: { macOpptak = $0 }, aapneSak: { macSak = sak.id })
        } label: {
            SakRad(sak: sak)
        }
        .contextMenu {
            ForEach(Standpunkt.allCases) { s in
                Button(s.navn, systemImage: s.symbol) { store.settStandpunkt(sak, s) }
            }
            Button(sak.lest ? "Merk som ulest" : "Merk som lest", systemImage: sak.lest ? "circle.fill" : "circle") {
                store.oppdaterSak(sak, ["lest": !sak.lest])
            }
        }
        #else
        sakMedOpptakIOS(sak)
        #endif
    }

    /// Åpner et opptak: på Mac i et eget vindu over møtet, på iPhone som neste skjerm
    @ViewBuilder private func opptakLenke<L: View>(_ l: OpptakLenke, @ViewBuilder label: () -> L) -> some View {
        #if os(macOS)
        Button { macOpptak = l } label: { label().frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()) }
            .buttonStyle(.plain)
        #else
        NavigationLink { OpptakView(moteId: l.moteId, opptakId: l.opptakId, sakId: l.sakId) } label: { label() }
        #endif
    }

    /// Ett punkt i programmet: klokkeslett til venstre, som i Kalender. Saker åpnes, pauser og måltider er bare tekst.
    @ViewBuilder private func programRad(_ l: Programdag.Linje) -> some View {
        let linket = (l.punkt.saker ?? []).compactMap { nr in saker.first { $0.nr == nr } }
        let innhold = ProgramRad(linje: l, saker: linket)
        if let s = linket.first {
            #if os(macOS)
            Button { macSak = s.id } label: { innhold.contentShape(Rectangle()) }.buttonStyle(.plain)
            #else
            NavigationLink(value: s.id) { innhold }
            #endif
        } else {
            innhold
        }
    }

    @ViewBuilder private func sakMedOpptakIOS(_ sak: Sak) -> some View {
        NavigationLink(value: sak.id) { SakRad(sak: sak) }
            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                if sak.skalVedtas {
                    Button("For", systemImage: "hand.thumbsup.fill") { store.settStandpunkt(sak, .for_) }.tint(.green)
                }
            }
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                if sak.skalVedtas {
                    Button("Mot", systemImage: "hand.thumbsdown.fill") { store.settStandpunkt(sak, .mot) }.tint(.red)
                    Button("Usikker", systemImage: "questionmark.circle") { store.settStandpunkt(sak, .usikker) }.tint(.gray)
                }
            }
            .contextMenu {
                ForEach(Standpunkt.allCases) { s in
                    Button(s.navn, systemImage: s.symbol) { store.settStandpunkt(sak, s) }
                }
                Button(sak.lest ? "Merk som ulest" : "Merk som lest", systemImage: sak.lest ? "circle.fill" : "circle") {
                    store.oppdaterSak(sak, ["lest": !sak.lest])
                }
            }
        ForEach(OpptakStore.shared.opptak(forSak: sak)) { o in
            NavigationLink { OpptakView(moteId: moteId, opptakId: o.id, sakId: sak.id) } label: {
                OpptakRad(opptak: o).padding(.leading, 34)
            }
        }
        if OpptakStore.shared.erAktivt(forMote: moteId), let a = OpptakStore.shared.aktivt, a.sak_id == sak.id,
           !OpptakStore.shared.opptak(forSak: sak).contains(where: { $0.id == a.id }) {
            NavigationLink { OpptakView(moteId: moteId, sakId: sak.id) } label: {
                Label("Opptak pågår · \(Opptak.tid(OpptakStore.shared.sekunder))", systemImage: "record.circle")
                    .foregroundStyle(.red).padding(.leading, 34)
            }
        }
    }

    private func lagreNotat(_ tekst: String) {
        lagreOppgave?.cancel()
        lagreOppgave = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, tekst != mote?.mine_notater else { return }
            store.oppdaterMote(moteId, ["mine_notater": tekst])
        }
    }
}

/// Lenke til et annet møte (forrige møte i samme organ).
struct MoteLenke: Hashable { let id: String }

struct SakRad: View {
    @Environment(Store.self) private var store
    let sak: Sak
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            if sak.vedtatt {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    .frame(width: 28, alignment: .leading)
                    .accessibilityLabel("Vedtatt")
            } else if sak.skalVedtas {
                // Trykk på ikonet for å ta stilling rett i sakslista (resten av raden åpner saken).
                Menu {
                    ForEach(Standpunkt.allCases) { s in
                        Button(s.navn, systemImage: s.symbol) { store.settStandpunkt(sak, s) }
                    }
                    if sak.mitt_standpunkt != nil {
                        Divider()
                        Button("Fjern standpunkt", systemImage: "xmark.circle", role: .destructive) { store.settStandpunkt(sak, nil) }
                    }
                } label: {
                    // Trykkflaten er minst 44 × 44 pt, men ikonet står på samme sted som i de andre radene.
                    standpunktIkon
                        .frame(width: 28, alignment: .leading)
                        .padding(.vertical, 12).padding(.trailing, 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .padding(.vertical, -12).padding(.trailing, -16)
                .accessibilityLabel(sak.mitt_standpunkt.flatMap(Standpunkt.init(rawValue:))?.navn ?? "Ta stilling")
                .accessibilityHint("Velg standpunkt")
            } else if let s = sak.mitt_standpunkt.flatMap(Standpunkt.init(rawValue:)) {
                Image(systemName: s.symbol).foregroundStyle(farge(s)).accessibilityLabel(s.navn)
                    .frame(width: 28, alignment: .leading)
            } else {
                Image(systemName: sak.type == "orientering" ? "info.circle" : "doc.text").foregroundStyle(.secondary)
                    .frame(width: 28, alignment: .leading)
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    if let nr = sak.nr { Text(nr).font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
                    StatusMerke(status: sak.lest ? "aktiv" : sak.status)
                }
                Text(sak.tittel).font(.body.weight(sak.lest ? .regular : .semibold))
                    .strikethrough(sak.status == "trukket")
                if let u = sak.utfall, !u.isEmpty {
                    // Hva som skjedde i møtet (fra referatet)
                    Text(u).font(.footnote).foregroundStyle(sak.vedtatt ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary)).lineLimit(3)
                } else if let v = sak.vedtak {
                    Text("Vedtak: \(v)").font(.footnote).foregroundStyle(.green).lineLimit(3)
                } else if let s = sak.sammendrag {
                    Text(s).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                }
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder private var standpunktIkon: some View {
        if let s = sak.mitt_standpunkt.flatMap(Standpunkt.init(rawValue:)) {
            Image(systemName: s.symbol).foregroundStyle(farge(s))
        } else {
            Image(systemName: "circle.dashed").foregroundStyle(.secondary)
        }
    }
}

func farge(_ s: Standpunkt) -> Color {
    switch s {
    case .for_: .green
    case .mot: .red
    case .endring: .orange
    case .usikker, .avstar: .gray
    }
}

/// Ett opptak i en liste: «Opptak og referat · 26 min»
struct OpptakRad: View {
    let opptak: Opptak
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(opptak.summary?.summary != nil ? "Opptak og referat · \(Opptak.tid(opptak.dur))" : "Opptak · \(Opptak.tid(opptak.dur))",
                  systemImage: "waveform")
            if let r = opptak.summary?.kortSammendrag {
                Text(r).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
            }
        }
    }
}

struct SakLenke: Identifiable, Hashable { let id: String }

/// Ett punkt i møteprogrammet
struct ProgramRad: View {
    let linje: Programdag.Linje
    let saker: [Sak]
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(linje.klokke)
                .font(.subheadline.monospacedDigit().weight(linje.naa ? .bold : .regular))
                .foregroundStyle(linje.naa ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                .frame(width: 46, alignment: .leading)
            if linje.punkt.erSak {
                VStack(alignment: .leading, spacing: 2) {
                    Text(linje.punkt.tekst).font(.body.weight(linje.naa ? .semibold : .regular))
                    if !saker.isEmpty {
                        Text(saker.map { "Sak " + ($0.nr ?? "") }.joined(separator: " · "))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            } else {
                Label(linje.punkt.tekst, systemImage: linje.punkt.symbol).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if linje.naa {
                Text("Nå").font(.caption.bold()).foregroundStyle(.white)
                    .padding(.horizontal, 7).padding(.vertical, 2).background(.tint, in: .capsule)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
