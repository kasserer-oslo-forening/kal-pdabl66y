import SwiftUI

/// Lenke til opptaket for et møte (nil = opptak uten møte)
struct OpptakLenke: Hashable {
    let moteId: String?
    var opptakId: String? = nil
    var sakId: String? = nil
}

/// Opptak og referat for ett møte (2.12.2026, Referat flyttet inn i Møter).
/// Søylen: «Stopp» øverst (krever bekreftelse, ikke der tommelen hviler), «Ta opp»/«Notat» nederst.
struct OpptakView: View {
    @Environment(Store.self) private var store
    let moteId: String?
    var opptakId: String? = nil
    var sakId: String? = nil
    private var o: OpptakStore { OpptakStore.shared }
    @State private var notat = ""
    @State private var nyTalerNavn = ""
    @State private var visNyTaler = false
    @State private var bekreftStopp = false
    @State private var visNokkel = false
    @State private var nokkel = ""
    @State private var visSaker = false
    @FocusState private var skriver: Bool

    private var mote: Mote? { moteId.flatMap { store.mote($0) } }
    private var saker: [Sak] { moteId.map { store.saker[$0] ?? [] } ?? [] }
    private var opptak: Opptak? { o.aktivt }
    private var andre: [Opptak] {
        (moteId.map { o.opptak(forMote: $0) } ?? o.utenMote).filter { $0.id != opptak?.id }
    }

    var body: some View {
        List {
            Section {
                HStack(alignment: .firstTextBaseline) {
                    Text(Opptak.tid(o.naa)).font(.largeTitle.monospacedDigit().bold())
                        .foregroundStyle(o.tarOpp ? .red : .primary)
                    Spacer()
                    Text(status).foregroundStyle(.secondary)
                }
                if moteId == nil, let a = opptak {
                    TextField("Navn på opptaket", text: Binding(get: { a.title }, set: { o.settTittel($0) }))
                }
                if let f = o.feil {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(f).font(.footnote).foregroundStyle(.red)
                        if o.venter > 0 { Button("Prøv igjen", systemImage: "arrow.clockwise") { o.provIgjen() } }
                    }
                }
            } footer: {
                Text("Taletjeneste: \(o.tjeneste.navn). Byttes under «Mer».")
            }

            Section("Hvem snakker") {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(opptak?.talere ?? [], id: \.self) { n in
                            Group {
                                if o.taler == n {
                                    Button(n) { o.velgTaler(nil) }.buttonStyle(.borderedProminent)
                                } else {
                                    Button(n) { o.velgTaler(n) }.buttonStyle(.bordered)
                                }
                            }
                            .contextMenu { Button("Fjern \(n)", systemImage: "person.badge.minus", role: .destructive) { o.fjernTaler(n) } }
                        }
                        Button("Legg til", systemImage: "person.badge.plus") { nyTalerNavn = ""; visNyTaler = true }
                            .buttonStyle(.bordered)
                    }
                    .padding(.vertical, 2)
                }
            }

            Section {
                TextField("Notat til det som sies nå …", text: $notat, axis: .vertical)
                    .focused($skriver)
                    .lineLimit(1...6)
                    .submitLabel(.done)
                    .onSubmit(leggTilNotat)
            } header: {
                Text("Notat")
            } footer: {
                Text("Notatet får tidspunktet og havner ved det som ble sagt akkurat da.")
            }

            if !saker.isEmpty {
                Section {
                    DisclosureGroup("Vi er her – velg saken møtet er på", isExpanded: $visSaker) {
                        ForEach(saker) { s in
                            Button { o.viErHer(s); visSaker = false } label: {
                                HStack(alignment: .firstTextBaseline) {
                                    Text(s.nr ?? "").foregroundStyle(.tint).frame(minWidth: 28, alignment: .leading)
                                    Text(s.tittel).foregroundStyle(.primary)
                                }
                            }
                        }
                    }
                }
            }

            if let r = opptak?.summary?.somTekst, !r.isEmpty {
                Section("Referat") { Text(r).textSelection(.enabled) }
            }

            Section("Transkripsjon") {
                let linjer = opptak?.linjer ?? []
                if linjer.isEmpty {
                    Text(o.tarOpp ? "Teksten kommer etter hvert, ca. hvert halve minutt." : "Trykk «Ta opp» nederst for å starte.")
                        .foregroundStyle(.secondary)
                }
                ForEach(linjer) { l in LinjeRad(linje: l) }
                if o.venter > 0 && o.feil == nil {
                    HStack { ProgressView(); Text("Gjør om \(o.venter) bit(er) til tekst …").foregroundStyle(.secondary) }
                }
            }

            if !andre.isEmpty && !o.tarOpp {
                Section("Andre opptak") {
                    ForEach(andre) { a in
                        Button { o.velg(a) } label: {
                            VStack(alignment: .leading) {
                                Text(a.title.isEmpty ? "Opptak" : a.title)
                                Text(Dato.medTid(a.dato)).font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                        .swipeActions { Button("Slett", systemImage: "trash", role: .destructive) { o.slett(a) } }
                    }
                }
            }
        }
        .navigationTitle(mote?.tittel ?? ((opptak?.title ?? "").isEmpty ? "Opptak" : opptak!.title))
        .navigationSubtitle(o.tarOpp ? "Opptak pågår" : "Opptak og referat")
        .innebygdTittel()
        .scrollDismissesKeyboard(.interactively)
        .onAppear { aapne() }
        .task { await o.hent(); aapne() }
        .refreshable { await o.hent() }
        .sensoryFeedback(.start, trigger: o.tarOpp) { _, ny in ny }
        .sensoryFeedback(.stop, trigger: o.tarOpp) { _, ny in !ny }
        .toolbar {
            #if os(iOS)
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Legg til") { leggTilNotat() }.bold()
            }
            #endif
            ToolbarItemGroup(placement: .oppe) {
                if o.tarOpp {
                    Button("Stopp", systemImage: "stop.circle") { bekreftStopp = true }.tint(.red)
                }
                Menu("Mer", systemImage: "ellipsis.circle") {
                    Picker("Taletjeneste", selection: Binding(get: { o.tjeneste }, set: { o.tjeneste = $0 })) {
                        ForEach(Taletjeneste.allCases) { Text($0.navn).tag($0) }
                    }
                    Toggle(isOn: Binding(get: { opptak?.vakt ?? false }, set: { o.settVakt($0) })) {
                        Label("Claude følger med", systemImage: "eye")
                    }
                    Button("OpenAI-nøkkel …", systemImage: "key") { nokkel = Nokkel.hent("openai"); visNokkel = true }
                    Divider()
                    Button(o.lagerReferat ? "Lager referat …" : "Lag referat", systemImage: "text.badge.star") {
                        Task { await o.lagReferat(saker: saker, mote: mote) }
                    }
                    .disabled(o.lagerReferat || !(opptak?.harInnhold ?? false))
                    if let a = opptak, a.harInnhold {
                        ShareLink(item: delTekst(a)) { Label("Del referat og tekst", systemImage: "square.and.arrow.up") }
                    }
                    if !o.tarOpp {
                        Button("Nytt opptak", systemImage: "plus") { o.nytt(moteId: moteId, tittel: mote?.tittel ?? "") }
                    }
                }
            }
            ToolbarItemGroup(placement: .nede) {
                if o.tarOpp {
                    Button("Notat", systemImage: "square.and.pencil") { skriver = true }
                        .buttonStyle(.borderedProminent)
                } else {
                    Button((opptak?.harInnhold ?? false) ? "Fortsett opptak" : "Ta opp", systemImage: "record.circle") {
                        Task {
                            await o.start()
                            if let s = sakId.flatMap({ store.sak($0) }) { o.merkSak(s) }
                        }
                    }
                    .buttonStyle(.borderedProminent).tint(.red)
                }
            }
        }
        .confirmationDialog("Stoppe opptaket?", isPresented: $bekreftStopp, titleVisibility: .visible) {
            Button("Stopp opptaket", role: .destructive) { o.stopp() }
        } message: {
            Text("Du kan fortsette opptaket senere.")
        }
        .alert("Ny taler", isPresented: $visNyTaler) {
            TextField("Navn", text: $nyTalerNavn)
            Button("Legg til") { o.leggTilTaler(nyTalerNavn) }
            Button("Avbryt", role: .cancel) {}
        } message: {
            Text("Trykk på navnet når personen begynner å snakke.")
        }
        .alert("OpenAI-nøkkel", isPresented: $visNokkel) {
            SecureField("sk-…", text: $nokkel)
            Button("Lagre") { Nokkel.lagre("openai", nokkel.trimmingCharacters(in: .whitespacesAndNewlines)) }
            Button("Avbryt", role: .cancel) {}
        } message: {
            Text("Nøkkelen lagres bare i nøkkelringen på denne enheten.")
        }
    }

    private func aapne() {
        let sak = sakId.flatMap { store.sak($0) }
        let tittel = sak.map { (mote?.tittel ?? "") + " – " + $0.tittel } ?? mote?.tittel ?? ""
        o.aapne(moteId: moteId, tittel: tittel, opptakId: opptakId, sak: sak)
    }

    private var status: String {
        if o.tarOpp { return o.venter > 0 ? "Tar opp · \(o.venter) venter" : "Tar opp" }
        return o.venter > 0 ? "\(o.venter) bit(er) venter" : "Klar"
    }

    private func leggTilNotat() {
        o.leggTilNotat(notat)
        notat = ""
    }

    private func delTekst(_ a: Opptak) -> String {
        var t = (mote?.tittel ?? a.title) + "\n\n"
        if let r = a.summary?.somTekst, !r.isEmpty { t += "REFERAT\n" + r + "\n\n" }
        return t + "TRANSKRIPSJON\n" + a.tekstForReferat
    }
}

private struct LinjeRad: View {
    let linje: OpptakLinje
    var body: some View {
        switch linje.art {
        case .sak:
            Label(linje.tekst, systemImage: "mappin.and.ellipse").font(.headline).foregroundStyle(.tint)
        case .taler:
            Label("\(linje.tekst) snakker · \(Opptak.tid(linje.t))", systemImage: "person.wave.2")
                .font(.subheadline.bold()).foregroundStyle(.secondary)
        case .tale:
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(Opptak.tid(linje.t)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                Text(linje.tekst).textSelection(.enabled)
            }
        case .vakt:
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(Opptak.tid(linje.t)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Claude").font(.caption.bold()).foregroundStyle(.orange)
                    Text(linje.tekst).textSelection(.enabled)
                }
                .padding(8)
                .background(.orange.opacity(0.12), in: .rect(cornerRadius: 8))
            }
            .accessibilityElement(children: .combine)
        case .notat, .sporsmal:
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(Opptak.tid(linje.t)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                Label(linje.tekst, systemImage: linje.art == .notat ? "note.text" : "questionmark.bubble")
                    .foregroundStyle(.orange)
            }
        }
    }
}
