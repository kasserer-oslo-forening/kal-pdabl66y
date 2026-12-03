import Felles
import SwiftUI

/// Møter for Mac. Bruker de samme skjermene og dataene som iPhone-appen (mote-ios/Mote),
/// så alt du gjør på Macen er på telefonen med en gang, og omvendt (samme Supabase).
@main
struct MoteMacApp: App {
    @State private var store = Store()
    @State private var innlogget = API.shared.isLoggedIn
    @State private var importFil: URL?
    @Environment(\.scenePhase) private var fase

    init() { Krasjrapport.start(app: "mote") }

    var body: some Scene {
        WindowGroup("Møter", id: "hoved") {
            Group {
                if innlogget {
                    Hovedvisning()
                        .task { await store.lastMoter() }
                        // Hent nytt hvert 2. minutt mens appen er åpen (nye sakspapirer, standpunkt fra telefonen).
                        .task {
                            while !Task.isCancelled {
                                try? await Task.sleep(for: .seconds(120))
                                await store.lastMoter()
                            }
                        }
                } else {
                    LoginView { innlogget = true }
                        .frame(width: 440, height: 400)
                }
            }
            .environment(store)
            .frame(minWidth: 820, minHeight: 540)
            .onReceive(NotificationCenter.default.publisher(for: .loggetUt)) { _ in innlogget = false }
            .onChange(of: fase) { _, f in
                if f == .active, innlogget { Task { await store.lastMoter() } }
            }
            // Filer som slippes på Dock-ikonet eller åpnes med Møter: velg møtet, så leser Claude dem inn.
            .onOpenURL { url in
                if url.isFileURL { importFil = url }
            }
            .sheet(item: $importFil) { fil in
                ImportArk(fil: fil).environment(store)
            }
        }
        .defaultSize(width: 1280, height: 820)
        .commands { MoteKommandoer(store: store, innlogget: innlogget) }

        Settings {
            MacInnstillinger(innlogget: $innlogget)
                .environment(store)
        }
    }
}

/// Menylinja: Nytt møte, Oppdater og hurtigtaster til fanene.
struct MoteKommandoer: Commands {
    let store: Store
    let innlogget: Bool

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Nytt møte") {
                NotificationCenter.default.post(name: .visFane, object: "moter")
                NotificationCenter.default.post(name: .nyttMote, object: nil)
            }
            .keyboardShortcut("n")
            .disabled(!innlogget)
        }
        CommandGroup(after: .sidebar) {
            Button("Oppdater") { Task { await store.lastMoter() } }
                .keyboardShortcut("r")
                .disabled(!innlogget)
            Divider()
            Button("Møter") { NotificationCenter.default.post(name: .visFane, object: "moter") }
                .keyboardShortcut("1")
            Button("Ta stilling") { NotificationCenter.default.post(name: .visFane, object: "stilling") }
                .keyboardShortcut("2")
            Button("Spør") { NotificationCenter.default.post(name: .visFane, object: "spor") }
                .keyboardShortcut("3")
            Button("Søk") { NotificationCenter.default.post(name: .visFane, object: "sok") }
                .keyboardShortcut("f", modifiers: [.command, .shift])
        }
    }
}

/// Innstillinger (⌘,): hvem som er logget inn, og logg ut. Alt annet stilles inne i appen.
struct MacInnstillinger: View {
    @Binding var innlogget: Bool

    var body: some View {
        Form {
            Section("Konto") {
                LabeledContent("Logget inn som", value: API.shared.email ?? "–")
                Button("Logg ut", role: .destructive) {
                    API.shared.signOut()
                    NotificationCenter.default.post(name: .loggetUt, object: nil)
                    innlogget = false
                }
                .disabled(!innlogget)
            }
            Section {
                Picker("Vis sakene", selection: Binding(get: { MacVisning.shared.standard }, set: { MacVisning.shared.standard = $0 })) {
                    ForEach(SakVisning.allCases) { Text($0.navn).tag($0) }
                }
                .pickerStyle(.radioGroup)
            } header: {
                Text("Saksliste")
            } footer: {
                Text("Standard for alle møter. Du kan velge noe annet for ett møte med «Visning» i verktøylinja i møtet.")
            }
            Section {
                Text("Møter på Macen og iPhonen bruker de samme dataene. Standpunkt, notater og nye dokumenter synkes med en gang.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .padding(.vertical)
    }
}
