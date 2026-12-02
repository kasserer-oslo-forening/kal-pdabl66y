import SwiftUI
import AppKit

/// Meny for å sette kategori på én eller flere transaksjoner, gruppert som i budsjettet.
struct KategoriMeny: View {
    @EnvironmentObject var store: Store
    let tittel: String
    let velg: (String?) -> Void

    var body: some View {
        Menu(tittel) {
            if let inn = store.inntektKategori {
                Button("Inntekt – klar til fordeling") { velg(inn.id) }
                Divider()
            }
            ForEach(store.valgbareGrupper) { g in
                Section(g.gruppe.navn) {
                    ForEach(g.kategorier) { k in Button(k.navn) { velg(k.id) } }
                }
            }
            Divider()
            Button("Uten kategori") { velg(nil) }
        }
    }
}

// MARK: - Transaksjoner (alle eller én konto)

struct MacTransaksjoner: View {
    @EnvironmentObject var store: Store
    let kontoId: String?
    @State private var transaksjoner: [Transaksjon] = []
    @State private var valgte = Set<String>()
    @State private var sok = ""
    @State private var bareManed = true
    @State private var laster = false
    @State private var redigerer: Transaksjon?
    @State private var ny = false
    @State private var avstem = false
    @State private var avstemTekst = ""
    @State private var slettes: [String] = []
    @State private var sortering = [KeyPathComparator(\Transaksjon.dato, order: .reverse)]

    private var konto: Konto? { store.oversikt?.kontoer.first { $0.id == kontoId } }
    private var sortert: [Transaksjon] { transaksjoner.sorted(using: sortering) }

    var body: some View {
        VStack(spacing: 0) {
            if let k = konto { kontoTopp(k) }
            Table(sortert, selection: $valgte, sortOrder: $sortering) {
                TableColumn("") { t in statusIkon(t) }.width(22)
                TableColumn("Dato", value: \.dato) { t in Text(Fmt.kortDato(t.dato)).monospacedDigit() }
                    .width(min: 70, ideal: 80)
                TableColumn("Konto") { t in Text(t.konto ?? "").foregroundStyle(.secondary).lineLimit(1) }
                    .width(min: 90, ideal: 140)
                TableColumn("Mottaker") { t in
                    Text(t.tittel).lineLimit(1).help(t.tekst ?? t.tittel)
                }
                .width(min: 160, ideal: 260)
                TableColumn("Kategori") { t in
                    KategoriCelle(t: t) { await last() }
                }
                .width(min: 140, ideal: 200)
                TableColumn("Notat") { t in Text(t.notat ?? t.detalj ?? "").foregroundStyle(.secondary).lineLimit(1) }
                    .width(min: 80, ideal: 160)
                TableColumn("Beløp", value: \.belop) { t in
                    Text(Fmt.belop(t.belop, presis: true)).monospacedDigit()
                        .foregroundStyle(t.belop > 0 ? Color.green : Color.primary)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .width(min: 90, ideal: 120)
            }
            .tableStyle(.inset(alternatesRowBackgrounds: true))
            .contextMenu(forSelectionType: String.self) { ids in
                radMeny(Array(ids))
            } primaryAction: { ids in
                if let id = ids.first, let t = transaksjoner.first(where: { $0.id == id }) { redigerer = t }
            }
            .onDeleteCommand { slettes = Array(valgte) }
            .overlay {
                if laster && transaksjoner.isEmpty { ProgressView() }
                else if !laster && transaksjoner.isEmpty {
                    ContentUnavailableView(sok.isEmpty ? "Ingen transaksjoner" : "Ingen treff", systemImage: "list.bullet.rectangle")
                }
            }
        }
        .navigationTitle(konto?.navn ?? "Alle transaksjoner")
        .navigationSubtitle(bareManed ? Fmt.manedNavn(store.maned) : "Alle måneder")
        .searchable(text: $sok, prompt: "Søk i mottaker, tekst og notat")
        .toolbar {
            if bareManed { MacManedVelger(store: store) }
            ToolbarItemGroup(placement: .primaryAction) {
                Toggle(isOn: $bareManed) { Label("Bare valgt måned", systemImage: "calendar") }
                    .help("Vis bare valgt måned")
                Button { Task { await godkjenn(Array(valgte)) } } label: { Label("Godkjenn", systemImage: "checkmark.circle") }
                    .help("Godkjenn valgte (⌘↩)")
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(valgte.isEmpty)
                Button { ny = true } label: { Label("Ny transaksjon", systemImage: "plus") }
                    .help("Ny transaksjon (⌘N)")
                SynkKnapp()
            }
        }
        .task(id: "\(kontoId ?? "")|\(bareManed)|\(store.manedIso)|\(sok)") {
            if !sok.isEmpty { try? await Task.sleep(for: .milliseconds(300)) }
            await last()
        }
        .onChange(of: store.oversikt?.ikke_godkjent) { _, _ in Task { await last() } }
        .sheet(item: $redigerer, onDismiss: { Task { await last() } }) { t in MacTransaksjonEditor(eksisterende: t, kontoId: kontoId) }
        .sheet(isPresented: $ny, onDismiss: { Task { await last() } }) { MacTransaksjonEditor(eksisterende: nil, kontoId: kontoId) }
        .alert("Avstem \(konto?.navn ?? "")", isPresented: $avstem) {
            TextField("Saldo i banken", text: $avstemTekst)
            Button("Avbryt", role: .cancel) {}
            Button("Avstem") { Task { await avstemNa() } }
        } message: { Text("Skriv saldoen banken viser nå. Er det et avvik, legges det inn en justering.") }
        .confirmationDialog(slettes.count == 1 ? "Slette transaksjonen?" : "Slette \(slettes.count) transaksjoner?",
                            isPresented: Binding(get: { !slettes.isEmpty }, set: { if !$0 { slettes = [] } })) {
            Button("Slett", role: .destructive) {
                let ids = slettes
                Task { for id in ids { _ = await store.slett(id) }; await last(); await store.last() }
            }
        } message: { Text("Kommer den fra banken, kan den bli hentet på nytt.") }
        .paKommando { k in if k == .nyTransaksjon { ny = true } }
    }

    private func kontoTopp(_ k: Konto) -> some View {
        HStack(spacing: 24) {
            VStack(alignment: .leading) {
                Text("Saldo").font(.caption).foregroundStyle(.secondary)
                Text(Fmt.belop(k.saldo, presis: true)).font(.title3.bold()).monospacedDigit()
            }
            if let b = k.saldo_bank {
                VStack(alignment: .leading) {
                    Text("I banken").font(.caption).foregroundStyle(.secondary)
                    Text(Fmt.belop(b, presis: true)).font(.title3).monospacedDigit()
                        .foregroundStyle(abs(b - k.saldo) > 0.5 ? Color.orange : Color.primary)
                }
            }
            VStack(alignment: .leading) {
                Text(k.typeNavn).font(.caption).foregroundStyle(.secondary)
                Text(k.pa_budsjett ? "I budsjettet" : "Utenfor budsjettet").font(.callout)
            }
            if let t = Fmt.tidspunkt(k.saldo_tid) {
                Text("Oppdatert \(t)").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Avstem …") { avstemTekst = Fmt.kolonne(k.saldo_bank ?? k.saldo); avstem = true }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(.bar)
    }

    @ViewBuilder
    private func statusIkon(_ t: Transaksjon) -> some View {
        if t.erForslag {
            Image(systemName: "sparkles").foregroundStyle(.purple).help("Forslag – ikke godkjent")
        } else if t.trengerKategori {
            Image(systemName: "questionmark.circle").foregroundStyle(.orange).help("Trenger kategori")
        } else if !t.godkjent {
            Image(systemName: "circle").foregroundStyle(.secondary).help("Ikke godkjent")
        } else {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green.opacity(0.7))
        }
    }

    @ViewBuilder
    private func radMeny(_ ids: [String]) -> some View {
        if !ids.isEmpty {
            Button("Godkjenn") { Task { await godkjenn(ids) } }
            KategoriMeny(tittel: "Sett kategori") { id in
                Task { await store.settKategori(ids, id); await store.godkjenn(ids); await last(); await store.last() }
            }
            if ids.count == 1, let t = transaksjoner.first(where: { $0.id == ids[0] }) {
                Button("Rediger …") { redigerer = t }
                if let m = t.motpart, !m.isEmpty {
                    Button("Kopier mottaker") {
                        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(m, forType: .string)
                    }
                }
            }
            Divider()
            Button("Slett …", role: .destructive) { slettes = ids }
        }
    }

    private func godkjenn(_ ids: [String]) async {
        guard !ids.isEmpty else { return }
        await store.godkjenn(ids)
        await last()
        await store.last()
    }

    func last() async {
        laster = true
        defer { laster = false }
        var f: [String: Any] = ["limit": bareManed ? 1000 : 500]
        if let kontoId { f["konto_id"] = kontoId }
        if bareManed { f["maned"] = store.manedIso }
        if !sok.isEmpty { f["sok"] = sok }
        transaksjoner = await store.transaksjoner(f)
        valgte = valgte.filter { id in transaksjoner.contains { $0.id == id } }
    }

    private func avstemNa() async {
        guard let k = konto, let v = tolkBelop(avstemTekst) else { return }
        do {
            try await API.shared.kall("avstem", ["konto_id": k.id, "saldo": v])
            await last(); await store.last()
        } catch { store.vis(error) }
    }
}

/// Kategori-cellen i tabellen: viser kategorien (eller overføringen) og lar deg bytte med en meny.
struct KategoriCelle: View {
    @EnvironmentObject var store: Store
    let t: Transaksjon
    let ferdig: () async -> Void

    var body: some View {
        if t.overforing_konto_id != nil || !(t.deler ?? []).isEmpty || t.kilde == "startsaldo" {
            Text(t.kategoriTekst).foregroundStyle(.secondary).lineLimit(1)
        } else {
            Menu {
                if let a = t.forslag?.alternativer, !a.isEmpty {
                    Section("Forslag") { ForEach(a) { alt in Button(alt.navn) { sett(alt.id) } } }
                }
                ForEach(store.valgbareGrupper) { g in
                    Section(g.gruppe.navn) { ForEach(g.kategorier) { k in Button(k.navn) { sett(k.id) } } }
                }
                if let inn = store.inntektKategori { Divider(); Button("Inntekt – klar til fordeling") { sett(inn.id) } }
            } label: {
                Text(t.kategoriTekst)
                    .foregroundStyle(t.trengerKategori ? Color.orange : (t.erForslag ? Color.purple : Color.primary))
                    .lineLimit(1)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
        }
    }

    private func sett(_ id: String) {
        Task { await store.settKategori([t.id], id); await ferdig(); await store.last() }
    }
}

// MARK: - Til gjennomgang

struct MacGjennomgang: View {
    @EnvironmentObject var store: Store
    @State private var liste: [Transaksjon] = []
    @State private var laster = true
    @State private var valgte = Set<String>()
    @State private var husk = false
    @State private var redigerer: Transaksjon?
    @State private var nyKategoriFor: Transaksjon?
    @State private var nyttNavn = ""
    @State private var nyGruppe = "Variable kostnader"

    struct Gruppering: Identifiable {
        var id: String
        var kategori: String
        var kategoriId: String?
        var detalj: String?
        var transaksjoner: [Transaksjon]
        var sum: Double { transaksjoner.reduce(0) { $0 + $1.belop } }
    }

    private var grupper: [Gruppering] {
        let d = Dictionary(grouping: liste) { t in "\(t.kategori_id ?? "-")|\(t.detalj ?? "")" }
        return d.map { key, v in
            Gruppering(id: key, kategori: v.first?.kategori ?? "Trenger kategori", kategoriId: v.first?.kategori_id,
                       detalj: v.first?.detalj, transaksjoner: v.sorted { $0.dato > $1.dato })
        }
        .sorted { a, b in
            if (a.kategoriId == nil) != (b.kategoriId == nil) { return a.kategoriId == nil }
            return a.transaksjoner.count > b.transaksjoner.count
        }
    }

    var body: some View {
        List(selection: $valgte) {
            ForEach(grupper) { g in
                Section {
                    ForEach(g.transaksjoner) { t in rad(t).tag(t.id) }
                } header: {
                    HStack {
                        Text(g.kategori).font(.headline)
                        if let d = g.detalj, !d.isEmpty, d != g.kategori { Text("· \(d)").foregroundStyle(.secondary) }
                        Text("\(g.transaksjoner.count) stk · \(Fmt.belop(g.sum))").foregroundStyle(.secondary).monospacedDigit()
                        Spacer()
                        if g.kategoriId != nil {
                            Button("Godta alle") { Task { await godkjenn(g.transaksjoner.map(\.id)) } }
                                .buttonStyle(.borderless)
                        }
                    }
                }
            }
        }
        .listStyle(.inset)
        .contextMenu(forSelectionType: String.self) { ids in
            if !ids.isEmpty {
                Button("Godta") { Task { await godkjenn(Array(ids)) } }
                KategoriMeny(tittel: "Sett kategori og godta") { id in Task { await sett(Array(ids), id) } }
            }
        } primaryAction: { ids in
            if let id = ids.first, let t = liste.first(where: { $0.id == id }) { redigerer = t }
        }
        .overlay {
            if laster && liste.isEmpty { ProgressView() }
            else if liste.isEmpty {
                ContentUnavailableView("Alt er gjennomgått", systemImage: "checkmark.circle",
                                       description: Text("Nye transaksjoner fra banken dukker opp her med forslag til kategori."))
            }
        }
        .navigationTitle("Til gjennomgang")
        .navigationSubtitle("\(liste.count) transaksjoner")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Toggle(isOn: $husk) { Label("Husk valget", systemImage: "wand.and.rays") }
                    .help("Når du velger en annen kategori: bruk den alltid for samme mottaker")
                Button { Task { await godkjenn(Array(valgte)) } } label: { Label("Godta valgte", systemImage: "checkmark.circle") }
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(valgte.isEmpty)
                SynkKnapp()
            }
        }
        .task { await last() }
        .onChange(of: store.oversikt?.ikke_godkjent) { _, _ in Task { await last() } }
        .sheet(item: $redigerer, onDismiss: { Task { await last() } }) { t in MacTransaksjonEditor(eksisterende: t, kontoId: nil) }
        .alert("Ny kategori", isPresented: Binding(get: { nyKategoriFor != nil }, set: { if !$0 { nyKategoriFor = nil } })) {
            TextField("Navn", text: $nyttNavn)
            Button("Variable kostnader") { nyGruppe = "Variable kostnader"; Task { await lagNy() } }
            Button("Faste kostnader") { nyGruppe = "Faste kostnader"; Task { await lagNy() } }
            Button("Avbryt", role: .cancel) {}
        } message: { Text("Hvilken gruppe skal den nye kategorien ligge i?") }
    }

    private func rad(_ t: Transaksjon) -> some View {
        HStack(spacing: 10) {
            Image(systemName: t.erForslag ? "sparkles" : "questionmark.circle")
                .foregroundStyle(t.erForslag ? Color.purple : Color.orange)
            VStack(alignment: .leading, spacing: 1) {
                Text(t.tittel).lineLimit(1)
                Text("\(Fmt.kortDato(t.dato)) · \(t.konto ?? "")").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Text(Fmt.belop(t.belop, presis: true)).monospacedDigit()
                .foregroundStyle(t.belop > 0 ? Color.green : Color.primary)
                .frame(width: 110, alignment: .trailing)
            if t.kategori_id != nil {
                Button("Godta") { Task { await godkjenn([t.id]) } }
            }
            Menu("Endre") {
                if let a = t.forslag?.alternativer, !a.isEmpty {
                    Section("Andre forslag") { ForEach(a) { alt in Button(alt.navn) { Task { await sett([t.id], alt.id, motpart: t.motpart) } } } }
                }
                if let ny = t.forslag?.ny_kategori, !ny.isEmpty {
                    Button("Gjør «\(ny)» til egen kategori") { Task { await skillUt(t, ny) } }
                }
                Divider()
                ForEach(store.valgbareGrupper) { g in
                    Menu(g.gruppe.navn) { ForEach(g.kategorier) { k in Button(k.navn) { Task { await sett([t.id], k.id, motpart: t.motpart) } } } }
                }
                if let inn = store.inntektKategori { Button("Inntekt – klar til fordeling") { Task { await sett([t.id], inn.id, motpart: t.motpart) } } }
                Menu("Overføring til/fra") {
                    ForEach((store.oversikt?.kontoer ?? []).filter { $0.id != t.konto_id }) { k in
                        Button(k.navn) { Task { await overforing(t, k.id) } }
                    }
                }
                Divider()
                Button("Ny kategori …") { nyttNavn = t.forslag?.ny_kategori ?? ""; nyKategoriFor = t }
                Button("Rediger …") { redigerer = t }
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
        .padding(.vertical, 2)
    }

    func last() async {
        laster = true
        defer { laster = false }
        var alle: [Transaksjon] = []
        var offset = 0
        while true {
            let side = await store.transaksjoner(["ikke_godkjent": true, "limit": 1000, "offset": offset])
            alle += side
            if side.count < 1000 { break }
            offset += 1000
        }
        let uten = await store.transaksjoner(["ukategorisert": true, "limit": 500])
        let ider = Set(alle.map(\.id))
        liste = alle + uten.filter { !ider.contains($0.id) }
        valgte = valgte.filter { ider.contains($0) }
    }

    private func godkjenn(_ ids: [String]) async {
        guard !ids.isEmpty else { return }
        liste.removeAll { ids.contains($0.id) && $0.kategori_id != nil }
        await store.godkjenn(ids)
        await store.last()
    }

    private func sett(_ ids: [String], _ id: String?, motpart: String? = nil) async {
        await store.settKategori(ids, id, husk: husk ? motpart : nil)
        await store.godkjenn(ids)
        liste.removeAll { ids.contains($0.id) }
        await store.last()
    }

    private func overforing(_ t: Transaksjon, _ konto: String) async {
        var f: [String: Any] = ["id": t.id, "konto_id": t.konto_id, "dato": t.dato, "belop": t.belop,
                                "motpart": jsonVerdi(t.motpart), "tekst": jsonVerdi(t.tekst), "notat": jsonVerdi(t.notat),
                                "overforing_konto_id": konto]
        f["deler"] = [[String: Any]]()
        if await store.lagre(f) { await store.godkjenn([t.id]); liste.removeAll { $0.id == t.id }; await store.last() }
    }

    private func skillUt(_ t: Transaksjon, _ navn: String) async {
        do {
            try await API.shared.kall("skill_ut", ["detalj": t.detalj ?? navn, "navn": navn])
            await store.last(); await last()
        } catch { store.vis(error) }
    }

    private func lagNy() async {
        guard let t = nyKategoriFor else { return }
        let navn = nyttNavn.trimmingCharacters(in: .whitespaces)
        guard !navn.isEmpty, let g = store.grupper.first(where: { $0.navn == nyGruppe }) else { return }
        do {
            let data = try await API.shared.kall("kategori_lagre", ["gruppe_id": g.id, "navn": navn, "sortering": 99])
            struct Svar: Decodable { var id: String }
            let id = try JSONDecoder().decode(Svar.self, from: data).id
            await store.last()
            await sett([t.id], id, motpart: t.motpart)
        } catch { store.vis(error) }
        nyKategoriFor = nil
    }
}

// MARK: - Ny eller endre transaksjon

struct MacTransaksjonEditor: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    let eksisterende: Transaksjon?
    let kontoId: String?

    @State private var konto = ""
    @State private var dato = Date()
    @State private var ut = true
    @State private var belopTekst = ""
    @State private var motpart = ""
    @State private var notat = ""
    @State private var valg = ""          // kategori-id, "o:<konto>" for overføring, "" for ingen
    @State private var splitt = false
    @State private var deler: [Del] = []
    @State private var husk = false
    @State private var lagrer = false
    @State private var bekreftSlett = false

    private var belop: Double? { tolkBelop(belopTekst).map { ut ? -abs($0) : abs($0) } }
    private var rest: Double { (belop ?? 0) - deler.reduce(0) { $0 + $1.belop } }
    private var alleKontoer: [Konto] { store.oversikt?.kontoer ?? [] }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    Picker("Konto", selection: $konto) {
                        ForEach(alleKontoer) { k in Text(k.navn).tag(k.id) }
                    }
                    DatePicker("Dato", selection: $dato, displayedComponents: .date)
                    Picker("Type", selection: $ut) {
                        Text("Utgift").tag(true)
                        Text("Inntekt").tag(false)
                    }
                    .pickerStyle(.segmented)
                    TextField("Beløp", text: $belopTekst)
                    TextField("Mottaker", text: $motpart)
                    if let t = eksisterende?.tekst, !t.isEmpty, t != motpart {
                        LabeledContent("Tekst fra banken") { Text(t).foregroundStyle(.secondary).textSelection(.enabled) }
                    }
                }
                Section {
                    Toggle("Del opp på flere kategorier", isOn: $splitt)
                    if splitt {
                        ForEach($deler) { $d in
                            HStack {
                                Picker("", selection: Binding(get: { d.kategori_id ?? "" }, set: { d.kategori_id = $0.isEmpty ? nil : $0 })) {
                                    Text("Velg kategori").tag("")
                                    kategoriValg
                                }
                                .labelsHidden()
                                .frame(minWidth: 180)
                                TextField("Beløp", text: Binding(get: { Fmt.kolonne(abs(d.belop)) },
                                                                 set: { d.belop = (tolkBelop($0).map { ut ? -abs($0) : abs($0) }) ?? 0 }))
                                    .frame(width: 100)
                                TextField("Notat", text: Binding(get: { d.notat ?? "" }, set: { d.notat = $0.isEmpty ? nil : $0 }))
                                Button { deler.removeAll { $0.id == d.id } } label: { Image(systemName: "minus.circle") }
                                    .buttonStyle(.borderless)
                                    .accessibilityLabel("Fjern delen")
                            }
                        }
                        HStack {
                            Button("Legg til del") { deler.append(Del(delId: nil, kategori_id: nil, belop: rest, notat: nil)) }
                            Spacer()
                            Text("Igjen: \(Fmt.belop(rest, presis: true))").monospacedDigit()
                                .foregroundStyle(abs(rest) > 0.004 ? Color.orange : Color.secondary)
                        }
                    } else {
                        Picker("Kategori", selection: $valg) {
                            Text("Ingen").tag("")
                            if let inn = store.inntektKategori { Text("Inntekt – klar til fordeling").tag(inn.id) }
                            kategoriValg
                            Divider()
                            ForEach(alleKontoer.filter { $0.id != konto }) { k in
                                Text("Overføring \(ut ? "til" : "fra") \(k.navn)").tag("o:" + k.id)
                            }
                        }
                        if !valg.isEmpty && !valg.hasPrefix("o:") && !motpart.isEmpty {
                            Toggle("Bruk alltid for «\(motpart)»", isOn: $husk)
                        }
                    }
                }
                Section {
                    TextField("Notat", text: $notat, axis: .vertical).lineLimit(1...4)
                }
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                if eksisterende != nil {
                    Button("Slett", role: .destructive) { bekreftSlett = true }
                }
                Spacer()
                Button("Avbryt") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(eksisterende == nil ? "Legg til" : "Lagre") { Task { await lagre() } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(belop == nil || konto.isEmpty || lagrer || (splitt && abs(rest) > 0.004))
            }
            .padding(14)
        }
        .frame(width: 560, height: 560)
        .onAppear(perform: fyll)
        .confirmationDialog("Slette transaksjonen?", isPresented: $bekreftSlett) {
            Button("Slett", role: .destructive) {
                Task { if let t = eksisterende, await store.slett(t.id) { await store.last(); dismiss() } }
            }
        }
    }

    @ViewBuilder
    private var kategoriValg: some View {
        ForEach(store.valgbareGrupper) { g in
            Section(g.gruppe.navn) {
                ForEach(g.kategorier) { k in Text(k.navn).tag(k.id) }
            }
        }
    }

    private func fyll() {
        guard let t = eksisterende else {
            konto = kontoId ?? store.budsjettKontoer.first?.id ?? alleKontoer.first?.id ?? ""
            return
        }
        konto = t.konto_id
        dato = Fmt.dag(t.dato) ?? Date()
        ut = t.belop < 0
        belopTekst = String(format: "%.2f", abs(t.belop)).replacingOccurrences(of: ".", with: ",")
        motpart = t.motpart ?? ""
        notat = t.notat ?? ""
        if let o = t.overforing_konto_id { valg = "o:" + o } else { valg = t.kategori_id ?? "" }
        if let d = t.deler, !d.isEmpty { splitt = true; deler = d }
    }

    private func lagre() async {
        guard let b = belop else { return }
        lagrer = true
        defer { lagrer = false }
        var f: [String: Any] = [
            "konto_id": konto, "dato": Fmt.iso(dato), "belop": b,
            "motpart": jsonVerdi(motpart.isEmpty ? nil : motpart),
            "notat": jsonVerdi(notat.isEmpty ? nil : notat),
            "tekst": jsonVerdi(eksisterende?.tekst),
            "kategori_id": NSNull(), "overforing_konto_id": NSNull(),
        ]
        if let id = eksisterende?.id { f["id"] = id }
        if splitt {
            f["deler"] = deler.filter { abs($0.belop) > 0.004 }.map { d -> [String: Any] in
                ["kategori_id": jsonVerdi(d.kategori_id), "belop": d.belop, "notat": jsonVerdi(d.notat)]
            }
        } else {
            f["deler"] = [[String: Any]]()
            if valg.hasPrefix("o:") { f["overforing_konto_id"] = String(valg.dropFirst(2)) }
            else if !valg.isEmpty { f["kategori_id"] = valg }
        }
        if await store.lagre(f) {
            if !splitt, husk, !valg.isEmpty, !valg.hasPrefix("o:"), let t = eksisterende, !motpart.isEmpty {
                await store.settKategori([t.id], valg, husk: motpart)
            }
            if let t = eksisterende, !t.godkjent { await store.godkjenn([t.id]) }
            await store.last()
            dismiss()
        }
    }
}
