import SwiftUI

struct InnstillingerView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var henter = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Hvem bruker den", selection: $store.hvem) {
                        Text("Tor").tag("Tor")
                        Text("Elisabeth").tag("Elisabeth")
                    }
                    Picker("Visning", selection: $store.visning) {
                        Text("Vanlig").tag("auto")
                        Text("Veggskjerm").tag("vegg")
                    }
                } header: {
                    Text("Denne enheten")
                } footer: {
                    Text("Veggskjerm holder skjermen på og viser alle uleste beskjeder som nye. På iPaden kan du låse den til appen med Veiledet tilgang (Innstillinger → Tilgjengelighet).")
                }

                Section {
                    if let s = store.sted {
                        LabeledContent("Posisjon", value: s.navn ?? "Lagret")
                    }
                    Button {
                        Task { henter = true; await store.settPosisjon(); henter = false }
                    } label: {
                        HStack { Text("Bruk posisjonen til denne enheten"); if henter { Spacer(); ProgressView() } }
                    }
                } header: {
                    Text("Været")
                } footer: {
                    Text("Trykk her mens du er hjemme. Posisjonen deles av alle enhetene. Værdata fra MET Norway (yr).")
                }

                Section {
                    LabeledContent("Innlogget som", value: API.shared.email ?? "")
                    Button("Logg ut", role: .destructive) { store.loggUt(); dismiss() }
                }

                Section {
                    LabeledContent("Versjon", value: (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "") + " (" + (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") + ")")
                }
            }
            .navigationTitle("Innstillinger")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Ferdig") { dismiss() } }
            }
        }
    }
}
