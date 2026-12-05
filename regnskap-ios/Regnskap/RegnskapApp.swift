import Felles
import SwiftUI

@main
struct RegnskapApp: App {
    @StateObject var store = Store()
    @StateObject var web = FikenWeb.delt
    @StateObject var superforing = SuperforingModell()
    @Environment(\.scenePhase) var fase

    @StateObject var disk = GoogleDisk.delt

    init() {
        Krasjrapport.start(app: "regnskap")
        GoogleDisk.start()
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if store.innlogget {
                    Hovedvisning()
                } else {
                    LoggInnView()
                }
            }
            .environmentObject(store)
            .environmentObject(web)
            .environmentObject(superforing)
            .environmentObject(disk)
            .alert("Noe gikk galt", isPresented: Binding(get: { store.feil != nil }, set: { if !$0 { store.feil = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(store.feil ?? "") }
            .alert(store.melding ?? "", isPresented: Binding(get: { store.melding != nil }, set: { if !$0 { store.melding = nil } })) {
                Button("OK", role: .cancel) {}
            }
            .onChange(of: fase) { _, ny in
                if ny == .active { Task { await store.last() } }
            }
        }
    }
}

struct Hovedvisning: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var web: FikenWeb
    @EnvironmentObject var superforing: SuperforingModell
    @State private var fikenInnlogging = false

    var body: some View {
        TabView(selection: $store.fane) {
            Tab("Superføring", systemImage: "building.columns", value: Store.Fane.superforing) { SuperforingView() }
                .badge(superforing.linjer.filter { !$0.ignorert }.count)
            Tab("Innboks", systemImage: "tray", value: Store.Fane.innboks) { InnboksView() }
                .badge(store.innboksAntall)
            Tab("Salg", systemImage: "doc.text", value: Store.Fane.salg) { SalgView() }
            Tab("Oversikt", systemImage: "chart.bar.doc.horizontal", value: Store.Fane.oversikt) { OversiktView() }
        }
        .overlay(alignment: .bottom) { AngreBoble().padding(.bottom, 56) }
        .task {
            await store.last()
            // Fiken-innloggingen trengs for banklinjer og Superføring: spør ved oppstart hvis den mangler
            await web.sjekk(forny: true)
            if web.innlogget == false { fikenInnlogging = true }
        }
        .sheet(isPresented: $fikenInnlogging) { FikenInnlogging {} }
    }
}

struct LoggInnView: View {
    @EnvironmentObject var store: Store
    @State private var epost = UserDefaults.standard.string(forKey: "epost") ?? ""
    @State private var passord = ""
    @State private var jobber = false
    @State private var feil: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("E-post", text: $epost)
                        .textContentType(.username)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Passord", text: $passord)
                        .textContentType(.password)
                } footer: {
                    Text("Bruk samme innlogging som i Gjøreliste. Uten den kan ikke appen hente foreningens Fiken.")
                }
                Section {
                    Button {
                        Task { await loggInn() }
                    } label: {
                        HStack { Text("Logg inn"); if jobber { Spacer(); ProgressView() } }
                    }
                    .disabled(epost.isEmpty || passord.isEmpty || jobber)
                }
                if let feil { Section { Text(feil).foregroundStyle(.red) } }
            }
            .navigationTitle("Regnskap")
        }
    }

    private func loggInn() async {
        jobber = true
        defer { jobber = false }
        do {
            try await API.innlogging.loggInn(epost: epost, passord: passord)
            UserDefaults.standard.set(epost.lowercased(), forKey: "epost")
            store.innlogget = true
            await store.last()
        } catch {
            feil = error.localizedDescription
        }
    }
}
