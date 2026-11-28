import SwiftUI
import WebKit
import UniformTypeIdentifiers

/// Bruker Apples egne beholdere (TabView + NavigationStack med .toolbar), slik at
/// iOS selv legger fanene og knappene på høyre side på iPhone Duo og nederst/øverst
/// på vanlige iPhoner. En hjemmelaget fanelinje ville blitt liggende i bunnen.
struct ContentView: View {
    @StateObject private var store = WebStore()
    @State private var importing = false
    @State private var message: String?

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
                    SitePage(site: site, store: store, importing: $importing)
                }
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.plainText, .commaSeparatedText, .text]) { result in
            importPhonebook(result)
        }
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) {}
        }
    }

    private func importPhonebook(_ result: Result<URL, Error>) {
        do {
            let url = try result.get()
            let ok = url.startAccessingSecurityScopedResource()
            defer { if ok { url.stopAccessingSecurityScopedResource() } }
            let text = try String(contentsOf: url, encoding: .utf8)
            let n = try Phonebook.importText(text)
            store.phonebookChanged()
            message = "Telefonlisten er lagret på telefonen (\(n) personer)."
        } catch {
            message = "Klarte ikke lese fila: \(error.localizedDescription)"
        }
    }
}

/// Én jobbside med sine knapper. Knappene ligger i systemets verktøylinje, så de
/// flyttes ut på siden sammen med fanene på iPhone Duo.
struct SitePage: View {
    let site: Site
    @ObservedObject var store: WebStore
    @Binding var importing: Bool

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
                            Button { importing = true } label: {
                                Label(store.phonebookCount > 0 ? "Bytt telefonliste (\(store.phonebookCount))" : "Importer telefonliste",
                                      systemImage: "person.crop.circle.badge.plus")
                            }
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
