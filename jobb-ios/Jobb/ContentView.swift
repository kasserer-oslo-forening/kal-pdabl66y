import SwiftUI
import WebKit
import UniformTypeIdentifiers

struct ContentView: View {
    @StateObject private var store = WebStore()
    @State private var opened: Set<Site> = [.topas]
    @State private var importing = false
    @State private var message: String?

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                // Alle åpnede faner ligger oppå hverandre og holdes i live
                ForEach(Site.allCases) { site in
                    if opened.contains(site) {
                        WebViewHost(webView: store.view(for: site))
                            .opacity(store.selected == site ? 1 : 0)
                            .allowsHitTesting(store.selected == site)
                    }
                }
                if store.loading[store.selected] == true {
                    VStack { ProgressView().progressViewStyle(.linear).tint(.orange); Spacer() }
                }
            }
            bar
        }
        .onChange(of: store.selected) { _, s in opened.insert(s) }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.plainText, .commaSeparatedText, .text]) { result in
            importPhonebook(result)
        }
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) {}
        }
    }

    // MARK: - Fanelinje

    private var bar: some View {
        HStack(spacing: 0) {
            ForEach(Site.allCases) { site in
                Button {
                    if store.selected == site { store.goHome(site) } // trykk igjen = til start
                    else { store.selected = site; opened.insert(site) }
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: site.symbol).font(.system(size: 17, weight: .semibold))
                        Text(site.title).font(.system(size: 10, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .foregroundStyle(store.selected == site ? Color.orange : Color.secondary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            menu
        }
        .padding(.top, 4)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    private var menu: some View {
        Menu {
            Button { store.reload(store.selected) } label: { Label("Last inn på nytt", systemImage: "arrow.clockwise") }
            Button { store.back(store.selected) } label: { Label("Tilbake", systemImage: "chevron.backward") }
            Button { store.goHome(store.selected) } label: { Label("Til start (\(store.selected.title))", systemImage: "house") }
            if let url = store.views[store.selected]?.url {
                Button { UIApplication.shared.open(url) } label: { Label("Åpne i Safari", systemImage: "safari") }
            }
            Divider()
            Button { importing = true } label: {
                Label(store.phonebookCount > 0 ? "Bytt telefonliste (\(store.phonebookCount))" : "Importer telefonliste", systemImage: "person.crop.circle.badge.plus")
            }
        } label: {
            VStack(spacing: 2) {
                Image(systemName: "ellipsis.circle").font(.system(size: 17, weight: .semibold))
                Text("Mer").font(.system(size: 10, weight: .semibold))
            }
            .frame(width: 52, height: 44)
            .foregroundStyle(Color.secondary)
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

/// Viser et eksisterende nettvindu i SwiftUI uten å lage det på nytt.
struct WebViewHost: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
