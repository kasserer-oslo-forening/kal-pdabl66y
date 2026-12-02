import SwiftUI

/// En rad i budsjett-tabellen: enten en gruppe (med kategorier under) eller en kategori.
struct BudsjettRad: Identifiable, Hashable {
    var id: String
    var navn: String
    var fordelt: Double
    var brukt: Double
    var tilgjengelig: Double
    var kategori: BudsjettKategori?
    var barn: [BudsjettRad]?
}

/// Budsjettet som et regneark, som YNAB på datamaskinen: grupper som kan felles sammen,
/// fordelt-kolonnen kan skrives rett i (også «+500»), og en inspektør til høyre for valgt kategori.
struct MacBudsjett: View {
    @EnvironmentObject var store: Store
    @State private var valgt: String?
    @State private var visInspektor = true
    @AppStorage("macSammenslatte") private var sammenslattRa = "Kredittkortbetalinger"

    private var sammenslatte: Set<String> { Set(sammenslattRa.split(separator: "|").map(String.init)) }

    private var rader: [BudsjettRad] {
        guard let ov = store.oversikt else { return [] }
        let grupper = ov.grupper.sorted { a, b in
            // Kredittkortene nederst, som på iPhone
            let ak = a.navn == "Kredittkortbetalinger", bk = b.navn == "Kredittkortbetalinger"
            if ak != bk { return bk }
            return (a.sortering ?? 0) < (b.sortering ?? 0)
        }
        return grupper.compactMap { g in
            let k = g.kategorier ?? []
            guard !k.isEmpty else { return nil }
            let barn = k.map { BudsjettRad(id: $0.id, navn: $0.navn, fordelt: $0.fordelt, brukt: $0.aktivitet,
                                           tilgjengelig: $0.tilgjengelig, kategori: $0, barn: nil) }
            return BudsjettRad(id: "g:" + g.id, navn: g.navn == "Kredittkortbetalinger" ? "Kredittkort" : g.navn,
                               fordelt: barn.reduce(0) { $0 + $1.fordelt }, brukt: barn.reduce(0) { $0 + $1.brukt },
                               tilgjengelig: barn.reduce(0) { $0 + $1.tilgjengelig }, kategori: nil, barn: barn)
        }
    }

    private func utvidet(_ gruppeNavn: String) -> Binding<Bool> {
        Binding(get: { !sammenslatte.contains(gruppeNavn) }, set: { apen in
            var s = sammenslatte
            if apen { s.remove(gruppeNavn) } else { s.insert(gruppeNavn) }
            sammenslattRa = s.sorted().joined(separator: "|")
        })
    }

    private var valgtKategori: BudsjettKategori? {
        guard let valgt else { return nil }
        return store.alleKategorierIBudsjett.first { $0.id == valgt }
    }

    var body: some View {
        VStack(spacing: 0) {
            KlarTilFordelingLinje()
            Table(of: BudsjettRad.self, selection: $valgt) {
                TableColumn("Kategori") { r in
                    if r.barn != nil {
                        Text(r.navn).font(.headline)
                    } else {
                        HStack(spacing: 6) {
                            Text(r.navn)
                            if let f = r.kategori?.malFremdrift {
                                ProgressView(value: f).progressViewStyle(.linear).frame(width: 46)
                                    .tint(f >= 1 ? .green : .yellow)
                            }
                        }
                        .contextMenu { hurtigMeny(r) }
                    }
                }
                .width(min: 200, ideal: 300)
                TableColumn("Fordelt") { r in
                    if let k = r.kategori {
                        FordeltCelle(kategori: k)
                    } else {
                        Text(Fmt.kolonne(r.fordelt)).monospacedDigit().fontWeight(.semibold)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
                .width(min: 90, ideal: 120)
                TableColumn("Brukt") { r in
                    Text(Fmt.kolonne(r.brukt)).monospacedDigit()
                        .foregroundStyle(.secondary)
                        .fontWeight(r.barn != nil ? .semibold : .regular)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .width(min: 90, ideal: 120)
                TableColumn("Tilgjengelig") { r in
                    HStack {
                        Spacer()
                        if let k = r.kategori {
                            Text(Fmt.kolonne(r.tilgjengelig))
                                .monospacedDigit().fontWeight(.medium)
                                .padding(.horizontal, 8).padding(.vertical, 1)
                                .background(k.status.farge.opacity(k.status == .null ? 0.12 : 0.25), in: Capsule())
                                .foregroundStyle(k.status == .null ? Color.secondary : Color.primary)
                        } else {
                            Text(Fmt.kolonne(r.tilgjengelig)).monospacedDigit().fontWeight(.semibold)
                        }
                    }
                }
                .width(min: 100, ideal: 130)
            } rows: {
                ForEach(rader) { g in
                    DisclosureTableRow(g, isExpanded: utvidet(g.kategori == nil && g.navn == "Kredittkort" ? "Kredittkortbetalinger" : g.navn)) {
                        ForEach(g.barn ?? []) { k in TableRow(k) }
                    }
                }
            }
            .tableStyle(.inset(alternatesRowBackgrounds: true))
            .overlay { if store.oversikt == nil && store.laster { ProgressView() } }
        }
        .navigationTitle(Fmt.manedNavn(store.maned))
        .navigationSubtitle(store.oversikt.map { "Inntekt denne måneden: \(Fmt.belop($0.inntekt_maned ?? 0))" } ?? "")
        .toolbar {
            MacManedVelger(store: store)
            budsjettVerktoy
        }
        .inspector(isPresented: $visInspektor) {
            Group {
                if let k = valgtKategori {
                    MacKategoriInspektor(kategori: k).id(k.id)
                } else {
                    ContentUnavailableView("Velg en kategori", systemImage: "square.grid.2x2",
                                           description: Text("Skriv beløp rett i Fordelt-kolonnen, eller velg en kategori for mål, flytting og transaksjoner."))
                }
            }
            .inspectorColumnWidth(min: 280, ideal: 320, max: 420)
        }
    }

    @ToolbarContentBuilder
    private var budsjettVerktoy: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Menu {
                Button("Fyll opp alle mål") { Task { await store.autoFordel("mal") } }
                Button("Som forrige måned") { Task { await store.autoFordel("forrige") } }
                Button("Det som ble brukt forrige måned") { Task { await store.autoFordel("brukt_forrige") } }
                Button("Snitt siste 12 måneder") { Task { await store.fordelSnitt12() } }
                Divider()
                Button("Nullstill fordelingen …", role: .destructive) { Kommando.send(.nullstill) }
            } label: { Label("Fordel automatisk", systemImage: "wand.and.stars") }
            .help("Fordel automatisk")
            SynkKnapp()
            Button { visInspektor.toggle() } label: { Label("Inspektør", systemImage: "sidebar.right") }
                .help("Vis eller skjul detaljer om kategorien")
        }
    }

    @ViewBuilder
    private func hurtigMeny(_ r: BudsjettRad) -> some View {
        if let k = r.kategori {
            ForEach(Hurtigvalg.liste(k)) { h in
                Button(h.tittel) { Task { await store.fordel(k.id, h.belop) } }
            }
        }
    }
}

/// Hurtigvalg for fordeling av én kategori (samme som på iPhone).
struct Hurtigvalg: Identifiable {
    let tittel: String
    let belop: Double
    var id: String { tittel }

    static func liste(_ k: BudsjettKategori) -> [Hurtigvalg] {
        var v: [Hurtigvalg] = []
        if let b = k.mal_behov, b > 0.5 { v.append(.init(tittel: "Fyll målet (\(Fmt.kolonne(k.fordelt + b)))", belop: k.fordelt + b)) }
        if let s = k.snitt12, s > 0.5, abs(s - k.fordelt) > 0.5 { v.append(.init(tittel: "Snitt siste 12 mnd (\(Fmt.kolonne(s)))", belop: s)) }
        if k.tilgjengelig < -0.5 { v.append(.init(tittel: "Dekk overforbruket (\(Fmt.kolonne(k.fordelt - k.tilgjengelig)))", belop: k.fordelt - k.tilgjengelig)) }
        if k.aktivitet < -0.5 && abs(-k.aktivitet - k.fordelt) > 0.5 { v.append(.init(tittel: "Brukt denne måneden (\(Fmt.kolonne(-k.aktivitet)))", belop: -k.aktivitet)) }
        if abs(k.fordelt) > 0.5 { v.append(.init(tittel: "Nullstill", belop: 0)) }
        return v
    }
}

/// Fordelt-cellen: skriv et beløp og trykk ↩ (eller gå ut av feltet). «+500» og «-200» regnes fra det som står.
struct FordeltCelle: View {
    @EnvironmentObject var store: Store
    let kategori: BudsjettKategori
    @State private var tekst = ""
    @FocusState private var fokus: Bool

    var body: some View {
        TextField("0", text: $tekst)
            .textFieldStyle(.plain)
            .multilineTextAlignment(.trailing)
            .monospacedDigit()
            .focused($fokus)
            .onAppear { tekst = Fmt.kolonne(kategori.fordelt) }
            .onChange(of: kategori.fordelt) { _, ny in if !fokus { tekst = Fmt.kolonne(ny) } }
            .onChange(of: fokus) { _, f in if !f { lagre() } else { tekst = tekst == "0" ? "" : tekst } }
            .onSubmit { lagre() }
    }

    private func lagre() {
        let t = tekst.trimmingCharacters(in: .whitespaces)
        guard let v = tolkBelop(t, relativTil: kategori.fordelt) else {
            tekst = Fmt.kolonne(kategori.fordelt); return
        }
        tekst = Fmt.kolonne(v)
        guard abs(v - kategori.fordelt) > 0.004 else { return }
        Task { await store.fordel(kategori.id, v) }
    }
}

struct KlarTilFordelingLinje: View {
    @EnvironmentObject var store: Store
    var body: some View {
        let klar = store.oversikt?.klar_til_fordeling ?? 0
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 0) {
                Text(Fmt.belop(klar)).font(.title2.bold()).monospacedDigit()
                Text(klar < -0.5 ? "Du har fordelt mer enn du har" : (klar > 0.5 ? "Klar til fordeling" : "Alle kronene har en jobb"))
                    .font(.caption)
            }
            Spacer()
            if let n = store.oversikt?.ukategorisert, n > 0 {
                Label("\(n) uten kategori", systemImage: "questionmark.circle").font(.callout)
            }
        }
        .foregroundStyle(klar < -0.5 ? Color.white : (klar > 0.5 ? Color.white : Color.primary))
        .padding(.horizontal, 16).padding(.vertical, 8)
        .background(klar < -0.5 ? Color.red : (klar > 0.5 ? Color.green : Color.secondary.opacity(0.12)))
    }
}

/// Månedsvelger i verktøylinja: piler med stor trykkflate, tittelen bytter med en gang og tallene kommer etter.
struct MacManedVelger: ToolbarContent {
    @ObservedObject var store: Store
    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            ControlGroup {
                Button { store.byttManed(-1) } label: { Label("Forrige måned", systemImage: "chevron.left") }
                    .help("Forrige måned (⌥⌘←)")
                Button { store.gaTilDenneManed() } label: { Text(Fmt.manedNavn(store.maned)).monospacedDigit().frame(minWidth: 110) }
                    .help("Gå til denne måneden (⌘T)")
                Button { store.byttManed(1) } label: { Label("Neste måned", systemImage: "chevron.right") }
                    .help("Neste måned (⌥⌘→)")
            }
        }
    }
}

struct SynkKnapp: View {
    @EnvironmentObject var store: Store
    var body: some View {
        Button { Task { await store.synk() } } label: {
            if store.synker { ProgressView().controlSize(.small) } else { Label("Hent fra banken", systemImage: "arrow.triangle.2.circlepath") }
        }
        .help("Hent nye transaksjoner fra banken (⇧⌘R)")
        .disabled(store.synker)
    }
}

// MARK: - Inspektør for én kategori

struct MacKategoriInspektor: View {
    @EnvironmentObject var store: Store
    let kategori: BudsjettKategori
    @State private var transaksjoner: [Transaksjon] = []
    @State private var flyttTekst = ""
    @State private var flyttInn = true
    @State private var flyttAndre = "klar"
    @State private var malType = "ingen"
    @State private var malBelop = ""
    @State private var malDato = Date()
    @State private var redigerer: Transaksjon?

    private var info: KategoriInfo? { store.kategorier.first { $0.id == kategori.id } }

    var body: some View {
        Form {
            Section {
                LabeledContent("Fordelt", value: Fmt.belop(kategori.fordelt)).monospacedDigit()
                LabeledContent("Brukt", value: Fmt.belop(kategori.aktivitet)).monospacedDigit()
                LabeledContent("Tilgjengelig") {
                    Text(Fmt.belop(kategori.tilgjengelig)).monospacedDigit().fontWeight(.semibold)
                        .foregroundStyle(kategori.status == .null ? Color.primary : kategori.status.farge)
                }
                if let s = kategori.snitt12, s > 0.5 {
                    LabeledContent("Snitt siste 12 mnd", value: Fmt.belop(s)).monospacedDigit()
                }
                if let n = kategori.notat, !n.isEmpty { Text(n).font(.callout).foregroundStyle(.secondary) }
            } header: { Text(kategori.navn).font(.title3.bold()) }

            let valg = Hurtigvalg.liste(kategori)
            if !valg.isEmpty {
                Section("Fordel") {
                    ForEach(valg) { h in
                        Button(h.tittel) { Task { await store.fordel(kategori.id, h.belop) } }
                    }
                }
            }

            Section("Flytt penger") {
                Picker("Retning", selection: $flyttInn) {
                    Text("Hent hit").tag(true)
                    Text("Gi bort").tag(false)
                }
                .pickerStyle(.segmented)
                Picker(flyttInn ? "Fra" : "Til", selection: $flyttAndre) {
                    Text("Klar til fordeling").tag("klar")
                    ForEach(store.alleKategorierIBudsjett.filter { $0.id != kategori.id }) { k in
                        Text("\(k.navn) (\(Fmt.kolonne(k.tilgjengelig)))").tag(k.id)
                    }
                }
                HStack {
                    TextField("Beløp", text: $flyttTekst).onSubmit { Task { await flytt() } }
                    Button("Flytt") { Task { await flytt() } }.disabled(tolkBelop(flyttTekst) == nil)
                }
            }

            Section("Mål") {
                Picker("Type", selection: $malType) {
                    Text("Ingen mål").tag("ingen")
                    Text("Fast beløp hver måned").tag("manedlig")
                    Text("Spar opp innen en dato").tag("innen_dato")
                    Text("Hold en saldo").tag("saldo")
                }
                if malType != "ingen" {
                    TextField("Beløp", text: $malBelop)
                    if malType == "innen_dato" {
                        DatePicker("Innen", selection: $malDato, displayedComponents: .date)
                    }
                    if let f = kategori.malFremdrift {
                        ProgressView(value: f) { Text("\(Int(f * 100)) % av målet") }
                    }
                }
                HStack { Spacer(); Button("Lagre mål") { Task { await lagreMal() } } }
            }

            Section("Transaksjoner i \(Fmt.manedNavn(store.maned).lowercased())") {
                if transaksjoner.isEmpty {
                    Text("Ingen").foregroundStyle(.secondary)
                }
                ForEach(transaksjoner) { t in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(t.tittel).lineLimit(1)
                            Text("\(Fmt.kortDato(t.dato)) · \(t.konto ?? "")").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(Fmt.kolonne(t.belop)).monospacedDigit()
                            .foregroundStyle(t.belop > 0 ? Color.green : Color.primary)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { redigerer = t }
                }
            }
        }
        .formStyle(.grouped)
        .task(id: "\(kategori.id)\(store.manedIso)\(kategori.aktivitet)") { await lastTransaksjoner() }
        .onAppear { fyllMal() }
        .sheet(item: $redigerer, onDismiss: { Task { await lastTransaksjoner(); await store.last() } }) { t in
            MacTransaksjonEditor(eksisterende: t, kontoId: nil)
        }
    }

    private func fyllMal() {
        malType = info?.mal_type ?? kategori.mal_type ?? "ingen"
        if let b = info?.mal_belop ?? kategori.mal_belop { malBelop = Fmt.kolonne(b) }
        if let d = (info?.mal_dato ?? kategori.mal_dato).flatMap(Fmt.dag) { malDato = d }
    }

    private func lastTransaksjoner() async {
        transaksjoner = await store.transaksjoner(["kategori_id": kategori.id, "maned": store.manedIso])
    }

    private func flytt() async {
        guard let b = tolkBelop(flyttTekst), b > 0 else { return }
        let andre: String? = flyttAndre == "klar" ? nil : flyttAndre
        if flyttInn { await store.flytt(fra: andre, til: kategori.id, b) } else { await store.flytt(fra: kategori.id, til: andre, b) }
        flyttTekst = ""
    }

    private func lagreMal() async {
        guard let i = info else { return }
        var b: [String: Any] = ["id": i.id, "navn": i.navn, "gruppe_id": jsonVerdi(i.gruppe_id), "skjult": i.skjult,
                                "sortering": i.sortering ?? 0, "notat": jsonVerdi(i.notat)]
        if malType == "ingen" || tolkBelop(malBelop) == nil {
            b["mal_type"] = NSNull(); b["mal_belop"] = NSNull(); b["mal_dato"] = NSNull()
        } else {
            b["mal_type"] = malType
            b["mal_belop"] = tolkBelop(malBelop)!
            b["mal_dato"] = jsonVerdi(malType == "innen_dato" ? Fmt.iso(malDato) : nil)
        }
        do {
            try await API.shared.kall("kategori_lagre", b)
            await store.last()
        } catch { store.vis(error) }
    }
}
