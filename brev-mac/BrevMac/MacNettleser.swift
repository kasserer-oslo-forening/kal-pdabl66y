import SwiftUI
import WebKit

/// Nettleser i Brev (Tor 3.12.2026): lenker fra e-post åpnes i et eget Brev-vindu, så du kan f.eks.
/// godkjenne en EHF-faktura i Fiken uten å forlate appen. Innloggingen huskes (Brevs egen nettleserlagring).
/// Verktøylinja som i Safari: tilbake, frem, last inn på nytt, adressen, del og «Åpne i Safari».
struct MacNettleser: View {
    let start: URL
    @StateObject private var side = NettleserSide()
    @Environment(\.openURL) private var openURL

    var body: some View {
        NettleserVisning(side: side, start: start)
            .navigationTitle(side.tittel.isEmpty ? (start.host ?? "Nettside") : side.tittel)
            .navigationSubtitle(side.url?.host ?? start.host ?? "")
            .toolbar {
                ToolbarItemGroup(placement: .navigation) {
                    Button { side.webView?.goBack() } label: { Label("Tilbake", systemImage: "chevron.left") }
                        .disabled(!side.kanTilbake)
                        .keyboardShortcut("[", modifiers: .command)
                    Button { side.webView?.goForward() } label: { Label("Frem", systemImage: "chevron.right") }
                        .disabled(!side.kanFrem)
                        .keyboardShortcut("]", modifiers: .command)
                }
                ToolbarItemGroup {
                    if side.laster {
                        ProgressView().controlSize(.small)
                    }
                    Button { side.webView?.reload() } label: { Label("Last inn på nytt", systemImage: "arrow.clockwise") }
                        .keyboardShortcut("r", modifiers: .command)
                    ShareLink(item: side.url ?? start) { Label("Del", systemImage: "square.and.arrow.up") }
                    Button { openURL(side.url ?? start) } label: { Label("Åpne i Safari", systemImage: "safari") }
                        .help("Åpne siden i nettleseren din")
                }
            }
            .frame(minWidth: 700, minHeight: 500)
    }
}

@MainActor
final class NettleserSide: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    @Published var tittel = ""
    @Published var url: URL?
    @Published var kanTilbake = false
    @Published var kanFrem = false
    @Published var laster = false
    weak var webView: WKWebView?
    private var observasjoner: [NSKeyValueObservation] = []

    func koble(_ w: WKWebView) {
        webView = w
        observasjoner = [
            w.observe(\.title) { [weak self] w, _ in Task { @MainActor in self?.tittel = w.title ?? "" } },
            w.observe(\.url) { [weak self] w, _ in Task { @MainActor in self?.url = w.url } },
            w.observe(\.canGoBack) { [weak self] w, _ in Task { @MainActor in self?.kanTilbake = w.canGoBack } },
            w.observe(\.canGoForward) { [weak self] w, _ in Task { @MainActor in self?.kanFrem = w.canGoForward } },
            w.observe(\.isLoading) { [weak self] w, _ in Task { @MainActor in self?.laster = w.isLoading } },
        ]
    }

    /// Lenker som vil åpne nytt vindu (target=_blank), åpnes i samme vindu
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url { webView.load(URLRequest(url: url)) }
        return nil
    }

    /// mailto:, tel: og andre apper går til systemet
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        if let url = action.request.url, let s = url.scheme?.lowercased(),
           !["http", "https", "about", "blob", "data"].contains(s) {
            NSWorkspace.shared.open(url)
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    /// Nedlastinger (f.eks. en PDF fra Fiken) lagres i Nedlastinger
    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
                 decisionHandler: @escaping @MainActor (WKNavigationResponsePolicy) -> Void) {
        decisionHandler(navigationResponse.canShowMIMEType ? .allow : .download)
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }
}

extension NettleserSide: WKDownloadDelegate {
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String,
                  completionHandler: @escaping @MainActor (URL?) -> Void) {
        let mappe = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        completionHandler(mappe?.appendingPathComponent(suggestedFilename))
    }
}

private struct NettleserVisning: NSViewRepresentable {
    let side: NettleserSide
    let start: URL

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()   // innloggingen huskes mellom gangene
        let w = WKWebView(frame: .zero, configuration: config)
        w.navigationDelegate = side
        w.uiDelegate = side
        w.allowsBackForwardNavigationGestures = true
        w.allowsMagnification = true
        side.koble(w)
        w.load(URLRequest(url: start))
        return w
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {}
}
