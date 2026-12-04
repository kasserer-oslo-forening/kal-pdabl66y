import SwiftUI

/// Utgangspunktet for en ny faktura – tom, for en kunde, eller kopi av en tidligere faktura
struct FakturaMal: Identifiable {
    let id = UUID()
    var kundeId: Int?
    var dagerForfall = 14
    var deresRef = ""
    var varRef = ""
    var tekst = ""
    var linjer: [LinjeUtkast] = [LinjeUtkast()]

    init(kundeId: Int? = nil) { self.kundeId = kundeId }

    init(fra f: Faktura) {
        kundeId = f.kunde_id
        if let u = dag(f.utstedt), let ff = dag(f.forfall) {
            dagerForfall = max(0, Calendar.current.dateComponents([.day], from: u, to: ff).day ?? 14)
        }
        deresRef = f.deres_ref ?? ""
        varRef = f.var_ref ?? ""
        tekst = f.tekst ?? ""
        linjer = f.linjer.isEmpty ? [LinjeUtkast()] : f.linjer.map {
            LinjeUtkast(tekst: $0.tekst ?? "", antall: tallTekst($0.antall), pris: belopTekst($0.enhetspris),
                        mva: MVA(rawValue: $0.mva ?? "") ?? .NONE, konto: $0.konto, produktId: $0.produkt_id)
        }
    }
}

struct LinjeUtkast: Identifiable, Equatable {
    let id = UUID()
    var tekst = ""
    var antall = "1"
    var pris = ""
    var mva = MVA.NONE
    var konto: String?
    var produktId: Int?

    var sum: Double { (tolkBelop(antall) ?? 0) * (tolkBelop(pris) ?? 0) }
}

/// Ny faktura. «Lag faktura» lager den i Fiken (etter bekreftelse), og så kan den sendes til kunden.
struct FakturaEditor: View {
    @State var mal: FakturaMal
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var lukk

    @State private var kunde: Kontakt?
    @State private var dato = Date()
    @State private var bekreftLag = false
    @State private var bekreftSend = false
    @State private var sender = false
    @State private var feil: String?
    @State private var lagetId: String?

    private var sum: Double { mal.linjer.reduce(0) { $0 + $1.sum } }
    private var klar: Bool { kunde != nil && !mal.linjer.isEmpty && mal.linjer.allSatisfy { !$0.tekst.isEmpty && $0.sum != 0 && ($0.konto != nil || $0.produktId != nil) } }

    /// Forrige faktura til samme kunde – vises som hjelp
    private var forrige: Faktura? { store.data.salg.first { $0.kunde_id == kunde?.id } }

    var body: some View {
        NavigationStack {
            Form {
                if let id = lagetId {
                    Section {
                        Label("Faktura laget i Fiken", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        Button("Send til \(kunde?.epost ?? kunde?.navn ?? "kunden") …", systemImage: "paperplane") { bekreftSend = true }
                            .disabled(sender)
                        Button("Ikke send nå") { lukk() }
                    } footer: {
                        Text("Faktura-id \(id). Fiken velger EHF eller e-post ut fra kunden.")
                    }
                }

                Section {
                    NavigationLink {
                        KontaktVelger(tittel: "Kunde", kontakter: store.kunder, valgt: $kunde, leverandor: false)
                    } label: {
                        LabeledContent("Kunde", value: kunde?.navn ?? "Velg")
                    }
                    DatePicker("Fakturadato", selection: $dato, displayedComponents: .date)
                    Stepper("Forfall om \(mal.dagerForfall) dager", value: $mal.dagerForfall, in: 0...90)
                    TextField("Deres referanse", text: $mal.deresRef)
                    TextField("Vår referanse", text: $mal.varRef)
                } footer: {
                    if let f = forrige {
                        Text("Sist fakturert \(datoTekst(f.utstedt)): \(kr(f.belop))\(f.deres_ref.map { ", deres ref. \($0)" } ?? "").")
                    }
                }

                ForEach($mal.linjer) { $l in
                    Section {
                        TextField("Beskrivelse", text: $l.tekst, axis: .vertical)
                        LabeledContent("Antall") {
                            TextField("1", text: $l.antall).keyboardType(.decimalPad).multilineTextAlignment(.trailing).monospacedDigit()
                        }
                        LabeledContent("Pris per stk. eks. mva") {
                            TextField("0,00", text: $l.pris).keyboardType(.decimalPad).multilineTextAlignment(.trailing).monospacedDigit()
                        }
                        Picker("MVA", selection: $l.mva) { ForEach(MVA.allCases) { Text($0.navn).tag($0) } }
                        Picker("Inntektskonto", selection: $l.konto) {
                            Text(l.produktId != nil ? "Fra produktet" : "Velg").tag(String?.none)
                            ForEach(store.inntektskontoer) { Text($0.visning).tag(String?.some($0.kode)) }
                        }
                        if mal.linjer.count > 1 {
                            Button("Fjern linjen", role: .destructive) { mal.linjer.removeAll { $0.id == l.id } }
                        }
                    } footer: {
                        Text("Sum \(kr(l.sum))").monospacedDigit()
                    }
                }

                Section {
                    Button("Legg til linje", systemImage: "plus") { mal.linjer.append(LinjeUtkast()) }
                }

                Section("Fakturatekst") {
                    TextField("Vises på fakturaen", text: $mal.tekst, axis: .vertical)
                }

                if let feil { Section { Text(feil).foregroundStyle(.red) } }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Ny faktura")
            .navigationBarTitleDisplayMode(.inline)
            .navigationSubtitle("Totalt \(kr(sum)) eks. mva")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Lukk") { lukk() } }
                if lagetId == nil {
                    ToolbarItem(placement: .confirmationAction) {
                        Button { bekreftLag = true } label: {
                            if sender { ProgressView() } else { Label("Lag faktura", systemImage: "checkmark") }
                        }
                        .disabled(!klar || sender)
                    }
                }
            }
            .confirmationDialog("Lage fakturaen i Fiken?", isPresented: $bekreftLag, titleVisibility: .visible) {
                Button("Lag faktura på \(kr(sum))") { Task { await lag() } }
                Button("Avbryt", role: .cancel) {}
            } message: {
                Text("\(kunde?.navn ?? "") får fakturanummer i Fiken. Den sendes ikke før du velger det.")
            }
            .confirmationDialog("Sende fakturaen?", isPresented: $bekreftSend, titleVisibility: .visible) {
                Button("Send til \(kunde?.navn ?? "kunden")") { Task { await send() } }
                Button("Avbryt", role: .cancel) {}
            } message: {
                Text("Fakturaen sendes fra Fiken. Det kan ikke angres.")
            }
        }
        .interactiveDismissDisabled(sender)
        .onAppear {
            if kunde == nil, let id = mal.kundeId { kunde = store.data.kontakter.first { $0.id == id } }
        }
    }

    private func lag() async {
        sender = true
        defer { sender = false }
        feil = nil
        guard let kunde else { return }
        let linjer: [[String: Any]] = mal.linjer.map { l in
            var x: [String: Any] = ["tekst": l.tekst, "antall": tolkBelop(l.antall) ?? 1, "enhetspris": tolkBelop(l.pris) ?? 0,
                                    "mva": l.mva.rawValue]
            if let k = l.konto { x["konto"] = k }
            if let p = l.produktId { x["produkt_id"] = p }
            return x
        }
        var body: [String: Any] = ["kunde_id": kunde.id, "dato": isoTekst(dato), "dager_forfall": mal.dagerForfall, "linjer": linjer]
        if !mal.deresRef.isEmpty { body["deres_ref"] = mal.deresRef }
        if !mal.varRef.isEmpty { body["var_ref"] = mal.varRef }
        if !mal.tekst.isEmpty { body["fakturatekst"] = mal.tekst }
        do {
            let svar = try await API.handling("lag_faktura", body)
            withAnimation { lagetId = svar.faktura_id ?? "?" }
            await store.last()
        } catch {
            feil = error.localizedDescription
        }
    }

    private func send() async {
        guard let id = lagetId else { return }
        sender = true
        defer { sender = false }
        do {
            _ = try await API.handling("send_faktura", ["faktura_id": id])
            store.melding = "Fakturaen er sendt."
            lukk()
        } catch {
            feil = error.localizedDescription
        }
    }
}
