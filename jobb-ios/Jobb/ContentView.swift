import SwiftUI
import WebKit

/// Bruker Apples egne beholdere (TabView + NavigationStack med .toolbar), slik at
/// iOS selv legger fanene og knappene på høyre side på iPhone Duo og nederst/øverst
/// på vanlige iPhoner. En hjemmelaget fanelinje ville blitt liggende i bunnen.
struct ContentView: View {
    @StateObject private var store = WebStore()
    @Environment(\.scenePhase) private var scenePhase
    @State private var backgroundSince: Date?

    /// Trykk på fanen du allerede står i = gå til startsiden for den siden.
    private var selection: Binding<Site> {
        Binding(
            get: { store.selected },
            set: { new in
                if new == store.selected { store.goHome(new) } else { store.selected = new }
            })
    }

    var body: some View {
        TabView(selection: selection) {
            ForEach(Site.allCases) { site in
                Tab(site.title, systemImage: site.symbol, value: site) {
                    if site == .tpo { TPOPage(store: store) } else { SitePage(site: site, store: store) }
                }
            }
        }
        // Telefonlisten hentes fra SharePoint av seg selv (én gang i døgnet)
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active {
                store.refreshPhonebook()
                store.wakeUp(after: Date().timeIntervalSince(backgroundSince ?? .distantPast))
            } else if phase == .background {
                backgroundSince = Date()
            }
        }
        // Se etter vognopptaket jevnlig (det legges ut like før avgang)
        .alert("Alarmen ble ikke satt", isPresented: Binding(get: { store.alarmError != nil }, set: { if !$0 { store.alarmError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(store.alarmError ?? "") }
        .sensoryFeedback(.success, trigger: store.alarmSetCount)
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10 * 60))
                store.runBriefing()
            }
        }
    }

}

/// Én jobbside med sine knapper. Knappene ligger i systemets verktøylinje, så de
/// flyttes ut på siden sammen med fanene på iPhone Duo.
struct SitePage: View {
    let site: Site
    @ObservedObject var store: WebStore

    var body: some View {
        NavigationStack {
            WebViewHost(webView: store.view(for: site))
                .overlay(alignment: .top) {
                    if store.loading[site] == true {
                        ProgressView().progressViewStyle(.linear).tint(.orange)
                    }
                }
                .navigationTitle(site.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { store.back(site) } label: { Label("Tilbake", systemImage: "chevron.backward") }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { store.reload(site) } label: { Label("Last inn på nytt", systemImage: "arrow.clockwise") }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            Button { store.goHome(site) } label: { Label("Til start", systemImage: "house") }
                            if let url = store.views[site]?.url {
                                Button { UIApplication.shared.open(url) } label: { Label("Åpne i Safari", systemImage: "safari") }
                            }
                            Divider()
                            Button { store.refreshPhonebook(force: true) } label: {
                                Label(store.phonebookCount > 0 ? "Oppdater telefonliste (\(store.phonebookCount))" : "Hent telefonliste",
                                      systemImage: "person.crop.circle.badge.checkmark")
                            }
                            if !store.phonebookStatus.isEmpty { Text(store.phonebookStatus) }
                            Button { store.syncContacts(userInitiated: true) } label: {
                                Label("Synk kolleger til Kontakter", systemImage: "person.crop.circle.badge.plus")
                            }
                            if !store.contactsStatus.isEmpty { Text(store.contactsStatus) }
                        } label: {
                            Label("Mer", systemImage: "ellipsis.circle")
                        }
                    }
                }
        }
    }
}

/// Viser et eksisterende nettvindu i SwiftUI uten å lage det på nytt.
struct WebViewHost: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
