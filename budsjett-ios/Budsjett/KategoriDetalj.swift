import SwiftUI

struct KategoriDetalj: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    let kategoriId: String
    @State var fordeltTekst = ""
    @FocusState var fokus: Bool
    @State var transaksjoner: [Transaksjon] = []
    @State var redigerer: Transaksjon?
    @State var lagret = 0

    private var k: BudsjettKategori? { store.alleKategorierIBudsjett.first { $0.id == kategoriId } }

    var body: some View {
        NavigationStack {
            if let k {
                Form {
                    Section {
                        LabeledContent("Tilgjengelig") {
                            Text(Fmt.belop(k.tilgjengelig)).monospacedDigit().fontWeight(.semibold)
                                .foregroundStyle(k.status == .null ? Color.primary : k.status.farge)
                        }
                        HStack {
                            Text("Fordelt i \(Fmt.manedNavn(store.maned).lowercased())")
                            Spacer()
                            TextField("0", text: $fordeltTekst)
                                .keyboardType(.numbersAndPunctuation)
                                .multilineTextAlignment(.trailing)
                                .monospacedDigit()
                                .focused($fokus)
                                .submitLabel(.done)
                                .onSubmit { Task { await lagreFordelt(k) } }
                                .frame(maxWidth: 140)
                        }
                        LabeledContent("Aktivitet", value: Fmt.belop(k.aktivitet))
                            .monospacedDigit()
                    } footer: {
                        Text("Skriv «+500» for å legge til 500 kr.")
                    }

                    let hurtig = hurtigvalg(k)
                    if !hurtig.isEmpty {
                        Section("Hurtigvalg") {
                            ForEach(hurtig) { h in
                                Button {
                                    Task { await store.fordel(k.id, h.belop); lagret += 1; dismiss() }
                                } label: {
                                    LabeledContent(h.tittel, value: Fmt.belop(h.belop))
                                }
                            }
                        }
                    }

                    Section {
                        NavigationLink { FlyttPenger(kategori: k) } label: { Label("Flytt penger", systemImage: "arrow.left.arrow.right") }
                        if k.navn == "Diverse" {
                            NavigationLink { UndergrupperView() } label: { Label("Undergrupper i Diverse", systemImage: "square.stack.3d.down.right") }
                        }
                        if k.spesial == nil {
                            NavigationLink { MalEditor(kategoriId: k.id) } label: {
                                LabeledContent {
                                    Text(malTekst(k)).foregroundStyle(.secondary)
                                } label: { Label("Mål", systemImage: "target") }
                            }
                        }
                    }

                    if let notat = k.notat, !notat.isEmpty {
                        Section("Notat") { Text(notat).foregroundStyle(.secondary) }
                    }

                    Section("Denne måneden") {
                        if transaksjoner.isEmpty {
                            Text("Ingen transaksjoner").foregroundStyle(.secondary)
                        }
                        ForEach(transaksjoner) { t in
                            Button { redigerer = t } label: { TransaksjonRad(t: t, visKonto: true) }
                                .buttonStyle(.plain)
                        }
                    }
                }
                .navigationTitle(k.navn)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Ferdig") {
                            if fokus { Task { await lagreFordelt(k); dismiss() } } else { dismiss() }
                        }
                    }
                    ToolbarItemGroup(placement: .keyboard) {
                        Spacer()
                        Button("Lagre") { Task { await lagreFordelt(k) } }
                    }
                }
                .onAppear { oppdaterTekst() }
                .task(id: store.manedIso) { await lastTransaksjoner() }
                .sheet(item: $redigerer, onDismiss: { Task { await lastTransaksjoner(); await store.last() } }) { t in
                    TransaksjonEditor(eksisterende: t, kontoId: t.konto_id)
                }
                .sensoryFeedback(.success, trigger: lagret)
            } else {
                ProgressView()
            }
        }
    }

    private func oppdaterTekst() {
        if let k { fordeltTekst = abs(k.fordelt) < 0.005 ? "" : String(format: "%.0f", k.fordelt) }
    }

    private func lagreFordelt(_ k: BudsjettKategori) async {
        fokus = false
        guard let v = tolkBelop(fordeltTekst, relativTil: k.fordelt) ?? (fordeltTekst.isEmpty ? 0 : nil) else { oppdaterTekst(); return }
        if abs(v - k.fordelt) > 0.004 {
            await store.fordel(k.id, v)
            lagret += 1
        }
        oppdaterTekst()
    }

    private func lastTransaksjoner() async {
        transaksjoner = await store.transaksjoner(["kategori_id": kategoriId, "maned": store.manedIso])
    }

    struct Hurtig: Identifiable { let tittel: String; let belop: Double; var id: String { tittel } }
    private func hurtigvalg(_ k: BudsjettKategori) -> [Hurtig] {
        var v: [Hurtig] = []
        if let b = k.mal_behov, b > 0.5 { v.append(Hurtig(tittel: "Fyll målet", belop: k.fordelt + b)) }
        if let s = k.snitt12, s > 0.5, abs(s - k.fordelt) > 0.5 { v.append(Hurtig(tittel: "Snitt siste 12 mnd", belop: s)) }
        if k.tilgjengelig < -0.5 { v.append(Hurtig(tittel: "Dekk overforbruket", belop: k.fordelt - k.tilgjengelig)) }
        if k.aktivitet < -0.5 && abs(-k.aktivitet - k.fordelt) > 0.5 { v.append(Hurtig(tittel: "Brukt denne måneden", belop: -k.aktivitet)) }
        if abs(k.fordelt) > 0.5 { v.append(Hurtig(tittel: "Nullstill", belop: 0)) }
        return v
    }

    private func malTekst(_ k: BudsjettKategori) -> String {
        guard let t = k.mal_type, let b = k.mal_belop else { return "Ingen" }
        switch t {
        case "manedlig": return "\(Fmt.belop(b)) i måneden"
        case "saldo": return "Hold \(Fmt.belop(b))"
        case "innen_dato":
            if let d = k.mal_dato.flatMap(Fmt.dag) { return "\(Fmt.belop(b)) innen \(d.formatted(.dateTime.month(.abbreviated).year().locale(Locale(identifier: "nb_NO"))))" }
            return Fmt.belop(b)
        default: return "Ingen"
        }
    }
}

struct FlyttPenger: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    let kategori: BudsjettKategori
    @State var retningInn = true
    @State var annen: String = "klar"
    @State var belopTekst = ""
    @FocusState var fokus: Bool

    var body: some View {
        Form {
            Section {
                Picker("Retning", selection: $retningInn) {
                    Text("Hent penger hit").tag(true)
                    Text("Send penger herfra").tag(false)
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
            Section {
                TextField("Beløp", text: $belopTekst)
                    .keyboardType(.decimalPad)
                    .focused($fokus)
                    .font(.title2.monospacedDigit())
                Picker(retningInn ? "Fra" : "Til", selection: $annen) {
                    Text("Klar til fordeling (\(Fmt.belop(store.oversikt?.klar_til_fordeling ?? 0)))").tag("klar")
                    ForEach(store.oversikt?.grupper ?? []) { g in
                        ForEach((g.kategorier ?? []).filter { $0.id != kategori.id }) { k in
                            Text("\(k.navn) (\(Fmt.belop(k.tilgjengelig)))").tag(k.id)
                        }
                    }
                }
                .pickerStyle(.navigationLink)
            }
            if retningInn, kategori.tilgjengelig < 0 {
                Section {
                    Button("Bruk overforbruket (\(Fmt.belop(-kategori.tilgjengelig)))") {
                        belopTekst = String(format: "%.0f", -kategori.tilgjengelig)
                    }
                }
            }
            Section {
                Button("Flytt") { Task { await flytt() } }
                    .disabled(tolkBelop(belopTekst) == nil)
            }
        }
        .navigationTitle("Flytt penger")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { fokus = true }
    }

    private func flytt() async {
        guard let b = tolkBelop(belopTekst), b > 0 else { return }
        let andre: String? = annen == "klar" ? nil : annen
        if retningInn { await store.flytt(fra: andre, til: kategori.id, b) }
        else { await store.flytt(fra: kategori.id, til: andre, b) }
        dismiss()
    }
}

struct MalEditor: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    let kategoriId: String
    @State var type = "ingen"
    @State var belopTekst = ""
    @State var dato = Calendar.current.date(byAdding: .month, value: 6, to: Date())!

    private var info: KategoriInfo? { store.kategorier.first { $0.id == kategoriId } }

    var body: some View {
        Form {
            Section {
                Picker("Type", selection: $type) {
                    Text("Ingen mål").tag("ingen")
                    Text("Fast beløp hver måned").tag("manedlig")
                    Text("Spar opp innen en dato").tag("innen_dato")
                    Text("Hold en saldo").tag("saldo")
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } footer: {
                switch type {
                case "manedlig": Text("For regninger og lommepenger: samme beløp hver måned.")
                case "innen_dato": Text("For sanne utgifter som jul, ferie og forsikring: appen regner ut hvor mye du må sette av hver måned.")
                case "saldo": Text("For buffer: hold alltid minst dette beløpet i kategorien.")
                default: EmptyView()
                }
            }
            if type != "ingen" {
                Section {
                    TextField("Beløp", text: $belopTekst).keyboardType(.decimalPad)
                    if type == "innen_dato" {
                        DatePicker("Innen", selection: $dato, displayedComponents: .date)
                    }
                }
            }
        }
        .navigationTitle("Mål")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button("Lagre") { Task { await lagre() } } }
        }
        .onAppear {
            if let i = info {
                type = i.mal_type ?? "ingen"
                if let b = i.mal_belop { belopTekst = String(format: "%.0f", b) }
                if let d = i.mal_dato.flatMap(Fmt.dag) { dato = d }
            }
        }
    }

    private func lagre() async {
        guard let i = info else { return }
        var b: [String: Any] = ["id": i.id, "navn": i.navn, "gruppe_id": jsonVerdi(i.gruppe_id), "skjult": i.skjult,
                                "sortering": i.sortering ?? 0, "notat": jsonVerdi(i.notat)]
        if type == "ingen" || tolkBelop(belopTekst) == nil {
            b["mal_type"] = NSNull(); b["mal_belop"] = NSNull(); b["mal_dato"] = NSNull()
        } else {
            b["mal_type"] = type
            b["mal_belop"] = tolkBelop(belopTekst)!
            b["mal_dato"] = jsonVerdi(type == "innen_dato" ? Fmt.iso(dato) : nil)
        }
        do {
            try await API.shared.kall("kategori_lagre", b)
            await store.last()
            dismiss()
        } catch { store.vis(error) }
    }
}
