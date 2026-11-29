import SwiftUI

struct TransaksjonEditor: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    let eksisterende: Transaksjon?
    let kontoId: String

    @State var konto = ""
    @State var dato = Date()
    @State var ut = true
    @State var belopTekst = ""
    @State var motpart = ""
    @State var notat = ""
    @State var valg: KategoriValg = .ingen
    @State var husk = true
    @State var splitt = false
    @State var deler: [Del] = []
    @State var lagrer = false
    @State var bekreftSlett = false

    private var fraBank: Bool { eksisterende?.kilde == "bank" }
    private var belop: Double? { tolkBelop(belopTekst).map { ut ? -abs($0) : abs($0) } }
    private var delSum: Double { deler.reduce(0) { $0 + $1.belop } }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Retning", selection: $ut) {
                        Text("Utgift").tag(true)
                        Text("Inntekt").tag(false)
                    }
                    .pickerStyle(.segmented)
                    .disabled(fraBank)
                    TextField("Beløp", text: $belopTekst)
                        .keyboardType(.decimalPad)
                        .font(.title2.monospacedDigit())
                        .disabled(fraBank)
                    TextField("Betalt til / fra", text: $motpart)
                }
                Section {
                    if !splitt {
                        NavigationLink {
                            KategoriVelger(valg: $valg, kontoId: konto)
                        } label: {
                            LabeledContent("Kategori") {
                                Text(valg.tekst(store)).foregroundStyle(valg == .ingen ? Color.orange : Color.secondary)
                            }
                        }
                        if case .kategori = valg, !motpart.isEmpty, eksisterende != nil {
                            Toggle("Bruk alltid for «\(motpart)»", isOn: $husk)
                        }
                    }
                    Toggle("Splitt på flere kategorier", isOn: $splitt.animation())
                        .onChange(of: splitt) { _, p in
                            if p && deler.isEmpty, let b = belop {
                                var forste = Del(delId: nil, kategori_id: nil, belop: b, notat: nil)
                                if case .kategori(let id) = valg { forste.kategori_id = id }
                                deler = [forste, Del(delId: nil, kategori_id: nil, belop: 0, notat: nil)]
                            }
                        }
                }
                if splitt {
                    Section {
                        ForEach($deler) { $d in
                            DelRad(del: $d, ut: ut)
                        }
                        .onDelete { deler.remove(atOffsets: $0) }
                        Button { deler.append(Del(delId: nil, kategori_id: nil, belop: 0, notat: nil)) } label: {
                            Label("Legg til del", systemImage: "plus")
                        }
                    } header: { Text("Deler") } footer: {
                        if let b = belop, abs(delSum - b) > 0.005 {
                            Text("Delene må bli \(Fmt.belop(b, presis: true)). Det mangler \(Fmt.belop(b - delSum, presis: true)).").foregroundStyle(.orange)
                        }
                    }
                }
                Section {
                    Picker("Konto", selection: $konto) {
                        ForEach(store.oversikt?.kontoer ?? []) { k in Text(k.navn).tag(k.id) }
                    }
                    .disabled(fraBank)
                    DatePicker("Dato", selection: $dato, displayedComponents: .date)
                        .disabled(fraBank)
                    TextField("Notat", text: $notat, axis: .vertical)
                }
                if let t = eksisterende, let tekst = t.tekst, !tekst.isEmpty, tekst != t.motpart {
                    Section("Fra banken") { Text(tekst).font(.callout).foregroundStyle(.secondary).textSelection(.enabled) }
                }
                if let t = eksisterende, t.kilde != "bank" {
                    Section {
                        Button("Slett transaksjonen", role: .destructive) { bekreftSlett = true }
                    }
                }
            }
            .navigationTitle(eksisterende == nil ? "Ny transaksjon" : "Transaksjon")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Avbryt") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Lagre") { Task { await lagre() } }
                        .disabled(belop == nil || lagrer || (splitt && abs(delSum - (belop ?? 0)) > 0.005))
                }
            }
            .confirmationDialog("Slette transaksjonen?", isPresented: $bekreftSlett, titleVisibility: .visible) {
                Button("Slett", role: .destructive) {
                    Task { if let t = eksisterende, await store.slett(t.id) { dismiss() } }
                }
            }
            .onAppear(perform: fyllUt)
            .sensoryFeedback(.success, trigger: lagrer) { gammel, ny in gammel && !ny }
        }
    }

    private func fyllUt() {
        konto = kontoId
        guard let t = eksisterende else { return }
        dato = Fmt.dag(t.dato) ?? Date()
        ut = t.belop < 0
        belopTekst = String(format: "%.2f", abs(t.belop)).replacingOccurrences(of: ".", with: ",")
        motpart = t.motpart ?? ""
        notat = t.notat ?? ""
        if let o = t.overforing_konto_id { valg = .overforing(o) }
        else if let k = t.kategori_id { valg = .kategori(k) }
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
            switch valg {
            case .kategori(let id): f["kategori_id"] = id
            case .overforing(let k): f["overforing_konto_id"] = k
            case .ingen: break
            }
        }
        if await store.lagre(f) {
            if case .kategori(let id) = valg, !splitt, husk, let t = eksisterende, !motpart.isEmpty {
                await store.settKategori([t.id], id, husk: motpart)
            }
            dismiss()
        }
    }
}

enum KategoriValg: Hashable {
    case ingen
    case kategori(String)
    case overforing(String)

    @MainActor func tekst(_ store: Store) -> String {
        switch self {
        case .ingen: return "Velg"
        case .kategori(let id): return store.kategoriNavn(id) ?? "Ukjent"
        case .overforing(let k): return "Overføring: " + (store.oversikt?.kontoer.first { $0.id == k }?.navn ?? "konto")
        }
    }
}

struct DelRad: View {
    @EnvironmentObject var store: Store
    @Binding var del: Del
    let ut: Bool
    @State var tekst = ""
    @State var valg: KategoriValg = .ingen

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            NavigationLink {
                KategoriVelger(valg: $valg, kontoId: nil)
            } label: {
                Text(valg.tekst(store)).foregroundStyle(valg == .ingen ? Color.orange : Color.primary)
            }
            TextField("Beløp", text: $tekst)
                .keyboardType(.decimalPad)
                .monospacedDigit()
        }
        .onAppear {
            tekst = abs(del.belop) < 0.005 ? "" : String(format: "%.2f", abs(del.belop)).replacingOccurrences(of: ".", with: ",")
            if let k = del.kategori_id { valg = .kategori(k) }
        }
        .onChange(of: tekst) { _, n in del.belop = (tolkBelop(n) ?? 0) * (ut ? -1 : 1) }
        .onChange(of: valg) { _, n in if case .kategori(let id) = n { del.kategori_id = id } else { del.kategori_id = nil } }
    }
}

struct KategoriVelger: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    @Binding var valg: KategoriValg
    let kontoId: String?
    @State var sok = ""

    private func tilgjengelig(_ id: String) -> Double? { store.alleKategorierIBudsjett.first { $0.id == id }?.tilgjengelig }

    var body: some View {
        List {
            if sok.isEmpty, let inn = store.inntektKategori {
                Section {
                    rad(.kategori(inn.id), "Inntekt – klar til fordeling", nil)
                }
            }
            ForEach(store.valgbareGrupper) { par in
                let treff = par.kategorier.filter { sok.isEmpty || $0.navn.localizedCaseInsensitiveContains(sok) }
                if !treff.isEmpty {
                    Section(par.gruppe.navn) {
                        ForEach(treff) { k in rad(.kategori(k.id), k.navn, tilgjengelig(k.id)) }
                    }
                }
            }
            if let kontoId {
                let andre = (store.oversikt?.kontoer ?? []).filter { $0.id != kontoId && (sok.isEmpty || $0.navn.localizedCaseInsensitiveContains(sok)) }
                if !andre.isEmpty {
                    Section("Overføring til eller fra konto") {
                        ForEach(andre) { k in rad(.overforing(k.id), k.navn, nil) }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .searchable(text: $sok, placement: .navigationBarDrawer(displayMode: .always), prompt: "Søk")
        .navigationTitle("Kategori")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private func rad(_ v: KategoriValg, _ navn: String, _ belop: Double?) -> some View {
        Button {
            valg = v
            dismiss()
        } label: {
            HStack {
                Text(navn).foregroundStyle(.primary)
                Spacer()
                if let belop {
                    Text(Fmt.belop(belop)).monospacedDigit().foregroundStyle(belop < 0 ? Color.red : Color.secondary)
                }
                if valg == v { Image(systemName: "checkmark").foregroundStyle(.tint) }
            }
        }
    }
}
