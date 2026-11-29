import SwiftUI

@main
struct HjemApp: App {
    @StateObject var store = Store()
    @Environment(\.scenePhase) var fase

    var body: some Scene {
        WindowGroup {
            Group {
                if store.innlogget {
                    HjemView()
                } else {
                    LoginView()
                }
            }
            .environmentObject(store)
            .alert("Noe gikk galt", isPresented: Binding(get: { store.feil != nil }, set: { if !$0 { store.feil = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(store.feil ?? "") }
            // Henter nytt hvert 20. sekund mens appen er åpen, så beskjeder dukker opp raskt.
            .task(id: fase) {
                guard fase == .active else { return }
                store.oppdaterSkjermlas()
                while !Task.isCancelled {
                    await store.last()
                    try? await Task.sleep(for: .seconds(20))
                }
            }
        }
    }
}

struct LoginView: View {
    @EnvironmentObject var store: Store
    @State var email = UserDefaults.standard.string(forKey: "email") ?? ""
    @State var password = ""
    @State var busy = false
    @State var feil: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("E-post", text: $email)
                        .textContentType(.username)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Passord", text: $password)
                        .textContentType(.password)
                        .onSubmit { Task { await login() } }
                } footer: {
                    Text("Bruk samme innlogging som i Gjøreliste.")
                }
                Section {
                    Button {
                        Task { await login() }
                    } label: {
                        HStack { Text("Logg inn"); if busy { Spacer(); ProgressView() } }
                    }
                    .disabled(email.isEmpty || password.isEmpty || busy)
                }
                if let feil { Section { Text(feil).foregroundStyle(.red) } }
            }
            .navigationTitle("Hjem")
        }
    }

    private func login() async {
        guard !email.isEmpty, !password.isEmpty else { return }
        busy = true
        defer { busy = false }
        let mail = email.trimmingCharacters(in: .whitespaces).lowercased()
        do {
            try await API.shared.signIn(email: mail, password: password)
            UserDefaults.standard.set(mail, forKey: "email")
            store.innlogget = true
            await store.last()
        } catch {
            feil = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}
