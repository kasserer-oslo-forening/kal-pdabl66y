import Felles
import SwiftUI

@main
struct BudsjettApp: App {
    @StateObject var store = Store()
    @Environment(\.scenePhase) var fase

    init() { Krasjrapport.start(app: "budsjett") }

    var body: some Scene {
        WindowGroup {
            Group {
                if store.innlogget {
                    Hovedvisning()
                } else {
                    LoginView()
                }
            }
            .environmentObject(store)
            .alert("Noe gikk galt", isPresented: Binding(get: { store.feil != nil }, set: { if !$0 { store.feil = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(store.feil ?? "") }
            .onOpenURL { _ in Task { await store.last() } }
            .onChange(of: fase) { _, ny in
                if ny == .active { Task { await store.last() } }
            }
        }
    }
}

struct Hovedvisning: View {
    @EnvironmentObject var store: Store
    var body: some View {
        TabView {
            Tab("Budsjett", systemImage: "square.grid.2x2") { BudsjettView() }
            Tab("Kontoer", systemImage: "building.columns") { KontoerView() }
            Tab("Plan", systemImage: "chart.line.uptrend.xyaxis") { PlanView() }
        }
        .task { await store.last() }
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
            .navigationTitle("Budsjett")
        }
    }

    private func login() async {
        busy = true
        defer { busy = false }
        let mail = email.trimmingCharacters(in: .whitespaces).lowercased()
        do {
            try await API.shared.signIn(email: mail, password: password)
            UserDefaults.standard.set(mail, forKey: "email")
            store.innlogget = true
            await store.last()
        } catch {
            feil = error.localizedDescription
        }
    }
}

/// Tolker beløp som «1 200,50», «-300» eller «+500». `relativTil` gir regning som i YNAB («+500» legger til).
func tolkBelop(_ s: String, relativTil: Double? = nil) -> Double? {
    var t = s.replacingOccurrences(of: "kr", with: "")
        .replacingOccurrences(of: "\u{00a0}", with: "")
        .replacingOccurrences(of: " ", with: "")
        .replacingOccurrences(of: ",", with: ".")
        .trimmingCharacters(in: .whitespaces)
    guard !t.isEmpty else { return nil }
    var relativ = 0.0
    if let r = relativTil, t.hasPrefix("+") {
        relativ = r
        t.removeFirst()
    }
    guard let v = Double(t) else { return nil }
    return relativ + v
}
