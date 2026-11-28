import SwiftUI
import WebKit

/// Holder ett nettvindu per jobbside i live, så du kan hoppe mellom fanene
/// uten at sidene lastes på nytt.
@MainActor
final class WebStore: NSObject, ObservableObject {
    @Published var selected: Site = .topas
    @Published var loading: [Site: Bool] = [:]
    @Published var phonebookCount: Int = Phonebook.load().count

    private(set) var views: [Site: WKWebView] = [:]

    func view(for site: Site) -> WKWebView {
        if let v = views[site] { return v }
        let v = makeWebView()
        views[site] = v
        v.load(URLRequest(url: site.home))
        return v
    }

    /// Bytt fane, og åpne eventuelt en bestemt adresse der.
    func open(_ url: URL, in site: Site) {
        selected = site
        let v = view(for: site)
        if v.url != url { v.load(URLRequest(url: url)) }
    }

    func goHome(_ site: Site) { view(for: site).load(URLRequest(url: site.home)) }
    func reload(_ site: Site) { view(for: site).reload() }
    func back(_ site: Site) { if view(for: site).canGoBack { view(for: site).goBack() } }

    /// Etter ny telefonliste: bygg skriptene på nytt og last TOPAS på nytt.
    func phonebookChanged() {
        phonebookCount = Phonebook.load().count
        for (site, v) in views {
            installScripts(in: v.configuration.userContentController)
            if site == .topas { v.reload() }
        }
    }

    // MARK: - Oppsett

    private func makeWebView() -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default() // felles og varig innlogging for alle fanene
        cfg.applicationNameForUserAgent = "Version/26.0 Mobile/15E148 Safari/604.1"
        cfg.allowsInlineMediaPlayback = true
        cfg.defaultWebpagePreferences.preferredContentMode = .mobile
        cfg.dataDetectorTypes = [.phoneNumber]
        installScripts(in: cfg.userContentController)

        let v = WKWebView(frame: .zero, configuration: cfg)
        v.navigationDelegate = self
        v.uiDelegate = self
        v.allowsBackForwardNavigationGestures = true
        v.isInspectable = true
        v.scrollView.contentInsetAdjustmentBehavior = .automatic
        return v
    }

    private func installScripts(in ucc: WKUserContentController) {
        ucc.removeAllUserScripts()
        // Telefonlisten legges klar før TOPAS-skallet starter.
        let tlf = Phonebook.load().joined(separator: "\n")
        let tlfJSON = (try? String(data: JSONEncoder().encode(tlf), encoding: .utf8)) ?? "\"\""
        ucc.addUserScript(WKUserScript(
            source: "if (location.hostname === 'tog.personell.vy.no') { window.__jobbTlf = \(tlfJSON); }",
            injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))

        for s in PageScript.all {
            guard let src = s.source else { continue }
            ucc.addUserScript(WKUserScript(
                source: src,
                injectionTime: s.atStart ? .atDocumentStart : .atDocumentEnd,
                forMainFrameOnly: true,
                in: s.world == .page ? .page : .defaultClient))
        }
    }

    private func site(of webView: WKWebView) -> Site? {
        views.first(where: { $0.value === webView })?.key
    }
}

extension WebStore: WKNavigationDelegate, WKUIDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url else { return decisionHandler(.allow) }

        // Telefon, e-post o.l. til iOS
        if let scheme = url.scheme?.lowercased(), !["http", "https", "about", "blob", "data"].contains(scheme) {
            UIApplication.shared.open(url)
            return decisionHandler(.cancel)
        }

        // Lenke til en annen jobbside: bytt til den fanen i stedet
        let isMain = action.targetFrame?.isMainFrame ?? true
        if isMain, action.navigationType == .linkActivated,
           let target = Site.owner(of: url), let here = site(of: webView), target != here {
            decisionHandler(.cancel)
            open(url, in: target)
            return
        }
        decisionHandler(.allow)
    }

    // target="_blank" og window.open: åpne i riktig fane i stedet for nytt vindu
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url {
            if let target = Site.owner(of: url) { open(url, in: target) }
            else { webView.load(action.request) }
        }
        return nil
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        if let s = site(of: webView) { loading[s] = true }
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if let s = site(of: webView) { loading[s] = false }
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if let s = site(of: webView) { loading[s] = false }
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if let s = site(of: webView) { loading[s] = false }
    }

    // Prosessen bak en side kan bli stengt av iOS i bakgrunnen – last på nytt
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { webView.reload() }

    // Enkle JavaScript-dialoger (alert/confirm) som sidene bruker
    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        present(message, cancel: nil) { _ in completionHandler() }
    }
    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        present(message, cancel: "Avbryt") { completionHandler($0) }
    }

    private func present(_ message: String, cancel: String?, done: @escaping (Bool) -> Void) {
        let a = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        if let cancel { a.addAction(UIAlertAction(title: cancel, style: .cancel) { _ in done(false) }) }
        a.addAction(UIAlertAction(title: "OK", style: .default) { _ in done(true) })
        guard let root = UIApplication.shared.connectedScenes
            .compactMap({ ($0 as? UIWindowScene)?.keyWindow?.rootViewController }).first else { return done(false) }
        var top = root
        while let p = top.presentedViewController { top = p }
        top.present(a, animated: true)
    }
}
