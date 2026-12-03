import Felles
import SwiftUI
import AppIntents

@main
struct HjemApp: App {
    @UIApplicationDelegateAdaptor(HjemAppDelegate.self) private var appDelegate
    @StateObject var store = Store.shared
    @Environment(\.scenePhase) var fase

    init() { Krasjrapport.start(app: "hjem") }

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
                Varsler.shared.start()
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

// MARK: - Siri og Snarveier (design-review 30.11.2026)

/// «Legg melk på handlelista» / «Legg til på handlelista i Hjem».
struct LeggPaaHandlelistaIntent: AppIntent {
    static var title: LocalizedStringResource = "Legg på handlelista"
    static var description = IntentDescription("Legger en vare på handlelista i Hjem.")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "Vare", requestValueDialog: "Hva skal på handlelista?")
    var vare: String

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let v = vare.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !v.isEmpty else { return .result(dialog: "Jeg fikk ikke med meg noen vare.") }
        await Store.shared.leggTil(v, liste: "handle", frist: nil)
        return .result(dialog: "La \(v) på handlelista.")
    }
}

/// «Husk … i Hjem»: noe dere må huske i dag.
struct HuskIntent: AppIntent {
    static var title: LocalizedStringResource = "Husk i dag"
    static var description = IntentDescription("Legger noe på huskelista for i dag i Hjem.")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "Hva", requestValueDialog: "Hva skal dere huske?")
    var tekst: String

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let t = tekst.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return .result(dialog: "Jeg fikk ikke med meg noe å huske.") }
        await Store.shared.leggTil(t, liste: "huske", frist: Dato.idag)
        return .result(dialog: "Lagt på huskelista for i dag.")
    }
}

struct HjemShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: LeggPaaHandlelistaIntent(),
                    phrases: ["Legg til på handlelista i \(.applicationName)", "Handleliste i \(.applicationName)"],
                    shortTitle: "Legg på handlelista", systemImageName: "cart.badge.plus")
        AppShortcut(intent: HuskIntent(),
                    phrases: ["Husk i \(.applicationName)", "Legg til på huskelista i \(.applicationName)"],
                    shortTitle: "Husk i dag", systemImageName: "checklist")
    }
}
