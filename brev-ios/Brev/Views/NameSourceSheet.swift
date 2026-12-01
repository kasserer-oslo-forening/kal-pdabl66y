import SwiftUI
import SwiftMail

/// Hvor kommer navnet fra? Viser navnet som står i e-posten, og lar deg gi adressen ditt eget navn (Tor 1.12.2026)
struct NameSourceSheet: View {
    let address: EmailAddress
    @Environment(\.dismiss) private var dismiss
    @State private var own = ""
    @State private var hadOwn = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Adresse", value: address.address)
                        .textSelection(.enabled)
                    LabeledContent("Navn i e-posten", value: NameBook.headerName(address) ?? "Ingen")
                } footer: {
                    Text(NameBook.headerName(address) == nil
                         ? "E-posten har bare adressen, uten navn."
                         : "Navnet står i selve e-posten. Det er avsenderen som har skrevet det (ofte fra sin egen adressebok), så det kan være feil.")
                }
                Section {
                    TextField(NameBook.headerName(address) ?? "Navn", text: $own)
                        .textContentType(.name)
                        .submitLabel(.done)
                        .onSubmit(save)
                } header: {
                    Text("Ditt navn på adressen")
                } footer: {
                    Text("Brukes overalt i Brev i stedet for navnet i e-posten.")
                }
                if hadOwn {
                    Section {
                        Button("Bruk navnet i e-posten igjen", role: .destructive) {
                            NameBook.set(nil, for: address.address)
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle("Navn")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Avbryt") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Lagre", action: save)
                        .disabled(own.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear {
                own = NameBook.name(for: address.address) ?? ""
                hadOwn = !own.isEmpty
            }
        }
    }

    private func save() {
        NameBook.set(own, for: address.address)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        dismiss()
    }
}
