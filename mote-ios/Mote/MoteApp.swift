import Felles
import SwiftUI

@main
struct MoteApp: App {
    @State private var store = Store()
    @State private var innlogget = API.shared.isLoggedIn
    @State private var importFil: URL?
    @Environment(\.scenePhase) private var fase

    init() { Krasjrapport.start(app: "mote") }

    var body: some Scene {
        WindowGroup {
            Group {
                if innlogget {
                    Hovedvisning()
                        .task { await store.lastMoter() }
                } else {
                    LoginView { innlogget = true }
                }
            }
            .environment(store)
            .onReceive(NotificationCenter.default.publisher(for: .loggetUt)) { _ in innlogget = false }
            .onChange(of: fase) { _, f in
                if f == .active, innlogget { Task { await store.lastMoter() } }
            }
            // «Del» → «Møter» fra Mail, Filer osv. Fila kopieres inn og Tor velger møtet.
            .onOpenURL { url in
                if url.isFileURL { importFil = url }
            }
            .sheet(item: $importFil) { fil in
                ImportArk(fil: fil).environment(store)
            }
        }
    }
}
