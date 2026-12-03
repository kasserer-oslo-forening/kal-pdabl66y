import SwiftUI

/// Endre programmet og sakslista underveis: flytte tider, legge til eller ta bort punkter, stryke og legge til saker (Tor 3.12.2026)
struct ProgramRedigering: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var lukk
    let moteId: String

    struct Punkt: Identifiable, Hashable {
        let id = UUID()
        var tid: Date
        var tekst: String
        var type: String
        var saker: [String]
    }

    @State private var punkter: [Punkt] = []
    @State private var nyNr = ""
    @State private var nyTittel = ""
    @State private var nyType = "vedtak"
    @State private var lagrer = false
    @State private var hentet = false

    private var saker: [Sak] { store.saker[moteId] ?? [] }
    private static let typer: [(String, String)] = [("sak", "Sak"), ("pause", "Pause"), ("maltid", "Måltid"), ("slutt", "Slutt for dagen")]
    private static let saksTyper: [(String, String)] = [("vedtak", "Vedtak"), ("orientering", "Orientering"), ("diskusjon", "Diskusjon"), ("valg", "Valg"), ("annet", "Annet")]

    var body: some View {
        Form {
            Section {
                ForEach($punkter) { $p in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            DatePicker("Tid", selection: $p.tid, displayedComponents: [.date, .hourAndMinute]).labelsHidden()
                            Picker("Type", selection: $p.type) {
                                ForEach(Self.typer, id: \.0) { Text($0.1).tag($0.0) }
                            }
                            .labelsHidden().fixedSize()
                        }
                        TextField("Hva skjer", text: $p.tekst)
                        if p.type == "sak" && !saker.isEmpty {
                            Menu {
                                ForEach(saker) { s in
                                    Toggle((s.nr.map { $0 + " " } ?? "") + s.tittel, isOn: Binding(
                                        get: { s.nr.map { p.saker.contains($0) } ?? false },
                                        set: { på in
                                            guard let nr = s.nr else { return }
                                            if på { if !p.saker.contains(nr) { p.saker.append(nr) } } else { p.saker.removeAll { $0 == nr } }
                                        }))
                                }
                            } label: {
                                Label(p.saker.isEmpty ? "Velg saker" : "Sak " + p.saker.joined(separator: ", "), systemImage: "list.number")
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
                .onDelete { punkter.remove(atOffsets: $0) }
                Button("Legg til punkt", systemImage: "plus.circle") {
                    let siste = punkter.map(\.tid).max() ?? (store.mote(moteId)?.startDato ?? Date())
                    punkter.append(Punkt(tid: siste.addingTimeInterval(30 * 60), tekst: "", type: "sak", saker: []))
                }
            } header: {
                Text("Programmet")
            } footer: {
                Text("Punktene sorteres etter tid når du lagrer. Sveip eller høyreklikk for å ta bort et punkt.")
            }

            Section("Sakene") {
                ForEach(saker) { s in
                    HStack {
                        Text((s.nr.map { $0 + "  " } ?? "") + s.tittel)
                            .strikethrough(s.status == "trukket")
                            .foregroundStyle(s.status == "trukket" ? .secondary : .primary)
                        Spacer()
                        Button(s.status == "trukket" ? "Ta inn igjen" : "Stryk") {
                            store.oppdaterSak(s, ["status": s.status == "trukket" ? "aktiv" : "trukket"])
                        }
                        .buttonStyle(.borderless)
                        .tint(s.status == "trukket" ? .accentColor : .red)
                    }
                }
            }

            Section("Ny sak") {
                TextField("Nummer (valgfritt)", text: $nyNr)
                TextField("Tittel", text: $nyTittel)
                Picker("Type", selection: $nyType) { ForEach(Self.saksTyper, id: \.0) { Text($0.1).tag($0.0) } }
                Button("Legg til saken", systemImage: "plus") {
                    let nr = nyNr.trimmingCharacters(in: .whitespaces), tittel = nyTittel.trimmingCharacters(in: .whitespaces)
                    Task { await store.nySak(moteId: moteId, nr: nr.isEmpty ? nil : nr, tittel: tittel, type: nyType); nyNr = ""; nyTittel = "" }
                }
                .disabled(nyTittel.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Program og saker")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Avbryt") { lukk() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Lagre") {
                    lagrer = true
                    let plan = punkter.sorted { $0.tid < $1.tid }.map {
                        Programpunkt(tid: Dato.skriv($0.tid), tekst: $0.tekst.isEmpty ? (Self.typer.first { t in t.0 == $0.type }?.1 ?? "") : $0.tekst,
                                     type: $0.type, saker: $0.type == "sak" ? $0.saker : nil)
                    }
                    store.lagreTidsplan(moteId, plan)
                    lukk()
                }
                .disabled(lagrer)
            }
        }
        .onAppear {
            guard !hentet else { return }
            hentet = true
            punkter = (store.mote(moteId)?.tidsplan ?? []).compactMap { p in
                Dato.les(p.tid).map { Punkt(tid: $0, tekst: p.tekst, type: p.type ?? "sak", saker: p.saker ?? []) }
            }.sorted { $0.tid < $1.tid }
        }
        #if os(macOS)
        .frame(minWidth: 560, minHeight: 640)
        #endif
    }
}
