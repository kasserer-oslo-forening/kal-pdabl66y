import SwiftUI

/// Til gjennomgang: transaksjoner som mangler kategori, og Claudes forslag gruppert etter undergruppe,
/// så hele grupper kan godtas med ett trykk.
struct InnboksView: View {
    @EnvironmentObject var store: Store
    @State var transaksjoner: [Transaksjon] = []
    @State var valgt: Transaksjon?
    @State var lastet = false
    @State var godkjent = 0
    @State var bekreftGruppe: ForslagsGruppe?

    struct ForslagsGruppe: Identifiable, Hashable {
        let kategori: String
        let detalj: String
        let transaksjoner: [Transaksjon]
        var id: String { kategori + "|" + detalj }
        var sum: Double { transaksjoner.reduce(0) { $0 + $1.belop } }
        var tittel: String { detalj == kategori ? kategori : "\(kategori) · \(detalj)" }
    }

    private var mangler: [Transaksjon] { transaksjoner.filter { $0.trengerKategori } }
    private var grupper: [ForslagsGruppe] {
        let forslag = transaksjoner.filter { !$0.trengerKategori }
        let ordbok = Dictionary(grouping: forslag) { t in
            t.overforing_konto_id != nil ? "Overføringer|Mellom egne kontoer" : "\(t.kategori ?? "")|\(t.detalj ?? t.kategori ?? "")"
        }
        return ordbok.map { (nokkel, liste) in
            let deler = nokkel.split(separator: "|", maxSplits: 1).map(String.init)
            return ForslagsGruppe(kategori: deler.first ?? "", detalj: deler.count > 1 ? deler[1] : "", transaksjoner: liste.sorted { $0.dato > $1.dato })
        }
        .sorted { $0.transaksjoner.count > $1.transaksjoner.count }
    }

    var body: some View {
        List {
            if lastet && transaksjoner.isEmpty {
                ContentUnavailableView("Alt er gjennomgått", systemImage: "checkmark.circle",
                                       description: Text("Nye transaksjoner fra banken dukker opp her med et forslag til kategori."))
            }
            if !mangler.isEmpty {
                Section("Trenger kategori") {
                    ForEach(mangler) { t in rad(t) }
                }
            }
            if !grupper.isEmpty {
                Section {
                    Text("Godta et forslag ved å sveipe mot høyre, eller trykk for å velge noe annet. Du kan også godta en hel gruppe.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            ForEach(grupper) { g in
                Section {
                    DisclosureGroup {
                        ForEach(g.transaksjoner) { t in rad(t) }
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(g.tittel).foregroundStyle(.primary)
                                Text("\(g.transaksjoner.count) stk · \(Fmt.belop(g.sum))")
                                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                            }
                            Spacer()
                            Button("Godta alle") { bekreftGruppe = g }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Til gjennomgang")
        .task { await last() }
        .refreshable { await store.synk(); await last() }
        .sheet(item: $valgt, onDismiss: { Task { await last(); await store.last() } }) { t in
            ForslagKort(t: t)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .confirmationDialog(bekreftGruppe.map { "Godta \($0.transaksjoner.count) forslag i «\($0.tittel)»?" } ?? "",
                            isPresented: Binding(get: { bekreftGruppe != nil }, set: { if !$0 { bekreftGruppe = nil } }),
                            titleVisibility: .visible) {
            Button("Godta alle") {
                if let g = bekreftGruppe {
                    Task { await store.godkjenn(g.transaksjoner.map(\.id)); godkjent += 1; await last(); await store.last() }
                }
            }
        }
        .sensoryFeedback(.success, trigger: godkjent)
    }

    @ViewBuilder private func rad(_ t: Transaksjon) -> some View {
        Button { valgt = t } label: { TransaksjonRad(t: t, visKonto: true) }
            .buttonStyle(.plain)
            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                if !t.trengerKategori {
                    Button { Task { await store.godkjenn([t.id]); godkjent += 1; await last() } } label: {
                        Label("Godta", systemImage: "checkmark")
                    }.tint(.green)
                }
            }
            .swipeActions(edge: .trailing) {
                Button { valgt = t } label: { Label("Endre", systemImage: "square.and.pencil") }.tint(.blue)
            }
    }

    private func last() async {
        var alle: [Transaksjon] = []
        var offset = 0
        while true {
            let side = await store.transaksjoner(["ikke_godkjent": true, "limit": 1000, "offset": offset])
            alle += side
            if side.count < 1000 || offset > 8000 { break }
            offset += 1000
        }
        transaksjoner = alle
        lastet = true
    }
}

/// Ett forslag: godta, velg et alternativ, skill ut som ny kategori eller skriv inn en egen.
struct ForslagKort: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    let t: Transaksjon
    @State var husk = true
    @State var visVelger = false
    @State var valg: KategoriValg = .ingen
    @State var visSkrivSelv = false
    @State var nyttNavn = ""
    @State var nyGruppe = ""
    @State var visRediger = false
    @State var ferdig = 0

    private var alternativer: [Forslag.Alternativ] { t.forslag?.alternativer ?? [] }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(t.tittel).font(.headline)
                        HStack {
                            Text(Fmt.belop(t.belop, presis: true)).monospacedDigit()
                                .foregroundStyle(t.belop > 0 ? Color.green : Color.primary)
                            Spacer()
                            Text("\(Fmt.kortDato(t.dato)) · \(t.konto ?? "")").foregroundStyle(.secondary)
                        }
                        .font(.subheadline)
                        if let tekst = t.tekst, tekst != t.motpart {
                            Text(tekst).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                        }
                    }
                    .padding(.vertical, 4)
                }

                if let kat = t.kategori, !t.trengerKategori {
                    Section {
                        Button { Task { await velg(t.kategori_id) } } label: {
                            HStack {
                                Label {
                                    VStack(alignment: .leading) {
                                        Text("Godta: \(kat)").fontWeight(.semibold)
                                        if let d = t.detalj, d != kat { Text(d).font(.caption).foregroundStyle(.secondary) }
                                    }
                                } icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                                Spacer()
                            }
                        }
                    } header: { Text("Claudes forslag") }
                }

                Section {
                    ForEach(alternativer) { a in
                        Button { Task { await velg(a.id) } } label: { Label(a.navn, systemImage: "arrow.turn.down.right") }
                    }
                    if let ny = t.forslag?.ny_kategori, !ny.isEmpty, store.kategorier.first(where: { $0.navn == ny && !$0.skjult }) == nil {
                        Button {
                            Task { await skillUt(ny) }
                        } label: {
                            Label {
                                VStack(alignment: .leading) {
                                    Text("Ny kategori: \(ny)")
                                    Text("Flytter alle «\(ny)» fra Diverse dit").font(.caption).foregroundStyle(.secondary)
                                }
                            } icon: { Image(systemName: "plus.square.on.square") }
                        }
                    }
                    Button { visVelger = true } label: { Label("Velg en annen kategori …", systemImage: "list.bullet") }
                    Button { nyttNavn = t.detalj ?? ""; visSkrivSelv = true } label: { Label("Skriv selv …", systemImage: "pencil") }
                } header: { Text("Eller") }

                Section {
                    if !t.tittel.isEmpty {
                        Toggle("Husk valget for «\(t.tittel)»", isOn: $husk)
                    }
                    Button("Åpne hele transaksjonen") { visRediger = true }
                } footer: {
                    Text("Når valget huskes, får nye kjøp hos samme sted samme kategori automatisk.")
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Velg kategori")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Lukk") { dismiss() } } }
            .navigationDestination(isPresented: $visVelger) {
                KategoriVelger(valg: $valg, kontoId: t.konto_id)
            }
            .onChange(of: valg) { _, ny in
                switch ny {
                case .kategori(let id): Task { await velg(id) }
                case .overforing(let k): Task { await overforing(k) }
                case .ingen: break
                }
            }
            .alert("Ny kategori", isPresented: $visSkrivSelv) {
                TextField("Navn", text: $nyttNavn)
                Button("Avbryt", role: .cancel) {}
                Button("Lagre i Variable") { Task { await lagNy(gruppe: "Variable kostnader") } }
                Button("Lagre i Faste") { Task { await lagNy(gruppe: "Faste kostnader") } }
            } message: { Text("Kategorien lages, og transaksjonen flyttes dit.") }
            .sheet(isPresented: $visRediger, onDismiss: { dismiss() }) {
                TransaksjonEditor(eksisterende: t, kontoId: t.konto_id)
            }
            .sensoryFeedback(.success, trigger: ferdig)
        }
    }

    private func velg(_ id: String?) async {
        guard let id else { return }
        await store.settKategori([t.id], id, husk: husk && !t.tittel.isEmpty ? t.motpart : nil)
        ferdig += 1
        dismiss()
    }

    private func overforing(_ konto: String) async {
        var f: [String: Any] = ["id": t.id, "konto_id": t.konto_id, "dato": t.dato, "belop": t.belop,
                                "motpart": jsonVerdi(t.motpart), "tekst": jsonVerdi(t.tekst), "notat": jsonVerdi(t.notat),
                                "overforing_konto_id": konto]
        f["deler"] = [[String: Any]]()
        if await store.lagre(f) { ferdig += 1; dismiss() }
    }

    private func skillUt(_ navn: String) async {
        do {
            try await API.shared.kall("skill_ut", ["detalj": t.detalj ?? navn, "navn": navn])
            await store.last()
            ferdig += 1
            dismiss()
        } catch { store.vis(error) }
    }

    private func lagNy(gruppe: String) async {
        let navn = nyttNavn.trimmingCharacters(in: .whitespaces)
        guard !navn.isEmpty, let g = store.grupper.first(where: { $0.navn == gruppe }) else { return }
        do {
            let data = try await API.shared.kall("kategori_lagre", ["gruppe_id": g.id, "navn": navn, "sortering": 99])
            struct Svar: Decodable { var id: String }
            let id = try JSONDecoder().decode(Svar.self, from: data).id
            await store.last()
            await velg(id)
        } catch { store.vis(error) }
    }
}

/// Undergruppene i Diverse – her kan Tor skille ut det som er stort nok til å fortjene egen kategori.
struct UndergrupperView: View {
    @EnvironmentObject var store: Store
    @State var grupper: [Undergruppe] = []
    @State var skillUt: Undergruppe?
    @State var navn = ""

    var body: some View {
        List {
            Section {
                ForEach(grupper) { g in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(g.detalj)
                            Text("\(g.antall) stk\(g.snitt_mnd.map { " · ca. \(Fmt.belop($0)) i måneden" } ?? "")")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(Fmt.belop(g.sum)).monospacedDigit().foregroundStyle(.secondary)
                    }
                    .swipeActions {
                        Button { navn = g.detalj; skillUt = g } label: { Label("Skill ut", systemImage: "plus.square.on.square") }
                            .tint(Color.accentColor)
                    }
                    .contextMenu {
                        Button { navn = g.detalj; skillUt = g } label: { Label("Lag egen kategori", systemImage: "plus.square.on.square") }
                    }
                }
            } footer: {
                Text("Alt som havner i Diverse, får en undergruppe. Sveip på en gruppe for å gjøre den til en egen kategori – alle transaksjonene flyttes med.")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Diverse")
        .task { await last() }
        .alert("Lag egen kategori", isPresented: Binding(get: { skillUt != nil }, set: { if !$0 { skillUt = nil } })) {
            TextField("Navn", text: $navn)
            Button("Avbryt", role: .cancel) {}
            Button("Lag") {
                if let g = skillUt {
                    Task {
                        do {
                            try await API.shared.kall("skill_ut", ["detalj": g.detalj, "navn": navn.isEmpty ? g.detalj : navn])
                            await store.last(); await last()
                        } catch { store.vis(error) }
                    }
                }
            }
        } message: { Text("Kategorien legges under Variable kostnader.") }
    }

    private func last() async {
        grupper = (try? await API.shared.hent(UndergruppeListe.self, "undergrupper").undergrupper) ?? []
    }
}
