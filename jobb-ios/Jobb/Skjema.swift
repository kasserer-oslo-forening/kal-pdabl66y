import SwiftUI
import WebKit

/// «Forsinkelser tog / Lok til stamme» (Microsoft Forms): fylles ut under klargjøring, 40 min før avgang.
/// Ja/Nei i Dagsverk fyller ut og sender skjemaet i bakgrunnen (SkjemaSender) og melder tilbake.
/// Går noe galt, kan du åpne det utfylte skjemaet i et ark og trykke Send selv.
struct SkjemaRequest: Identifiable {
    let id = UUID()
    let svar: String   // "ja" / "nei"
    let tog: String
    let dato: String   // ÅÅÅÅ-MM-DD
    var auto = false   // true: trykk Send og meld tilbake

    var key: String { "\(tog)|\(dato)" }

    static let url = URL(string: "https://forms.cloud.microsoft/Pages/ResponsePage.aspx?id=8s9UHilkFEq7GVBLZ5BAWlrXGsutSWVJguRl__BL1fBUMVoxVUlDMVRXNjZPRk5JS01PVVNHTUxZSyQlQCN0PWcu")!

    @MainActor
    func makeWebView(handler: WKScriptMessageHandler?) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()   // samme Microsoft-innlogging som SharePoint-fanen
        cfg.applicationNameForUserAgent = "Version/26.0 Mobile/15E148 Safari/604.1"
        let data = (try? JSONSerialization.data(withJSONObject: ["svar": svar, "tog": tog, "dato": dato, "auto": auto])) ?? Data("{}".utf8)
        let ucc = cfg.userContentController
        ucc.addUserScript(WKUserScript(source: "window.__jobbSkjema = \(String(decoding: data, as: UTF8.self));",
                                       injectionTime: .atDocumentStart, forMainFrameOnly: true))
        if let url = Bundle.main.url(forResource: "skjema-utfyll", withExtension: "js") ?? Bundle.main.url(forResource: "skjema-utfyll", withExtension: "js", subdirectory: "Scripts"),
           let js = try? String(contentsOf: url, encoding: .utf8) {
            ucc.addUserScript(WKUserScript(source: js, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        }
        if let handler { ucc.add(handler, name: "jobbSkjema") }
        let v = WKWebView(frame: CGRect(x: 0, y: 0, width: 393, height: 852), configuration: cfg)
        v.load(URLRequest(url: Self.url))
        return v
    }
}

/// Sender skjemaet i et usynlig nettvindu og gir svaret tilbake.
@MainActor
final class SkjemaSender: NSObject, WKScriptMessageHandler {
    private var web: WKWebView?
    private var done: ((Bool, String, String) -> Void)?
    private var timeout: Task<Void, Never>?

    func send(_ req: SkjemaRequest, done: @escaping (_ ok: Bool, _ melding: String, _ oppsummering: String) -> Void) {
        self.done = done
        var r = req; r.auto = true
        let v = r.makeWebView(handler: WeakHandler(self))
        // Siden må ligge i et vindu for at nedtrekkslisten skal få plass og tegnes
        v.alpha = 0.01
        v.isUserInteractionEnabled = false
        if let win = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first {
            win.insertSubview(v, at: 0)
        }
        web = v
        timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(60))
            self?.finish(false, "Tidsavbrudd – fikk ikke svar fra skjemaet", "")
        }
    }

    nonisolated func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage) {
        let d = message.body as? [String: Any] ?? [:]
        let ok = d["ok"] as? Bool ?? false, sendt = d["sendt"] as? Bool ?? false
        let msg = d["msg"] as? String ?? "", sum = d["oppsummering"] as? String ?? ""
        Task { @MainActor in self.finish(ok && sendt, msg, sum) }
    }

    private func finish(_ ok: Bool, _ msg: String, _ sum: String) {
        guard let done else { return }
        self.done = nil
        timeout?.cancel()
        web?.configuration.userContentController.removeScriptMessageHandler(forName: "jobbSkjema")
        web?.removeFromSuperview()
        web = nil
        done(ok, msg, sum)
    }
}

/// Unngår at nettvinduet holder på avsenderen.
final class WeakHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ t: WKScriptMessageHandler) { target = t }
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) { target?.userContentController(c, didReceive: m) }
}

/// Arket: skjemaet ferdig utfylt, du trykker Send selv.
struct SkjemaSheet: View {
    let req: SkjemaRequest
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            SkjemaWeb(req: req)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle("Lok til stamme – \(req.tog)")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Ferdig") { dismiss() } } }
        }
        .presentationDragIndicator(.visible)
    }
}

private struct SkjemaWeb: UIViewRepresentable {
    let req: SkjemaRequest
    func makeUIView(context: Context) -> WKWebView {
        var r = req; r.auto = false
        let v = r.makeWebView(handler: nil)
        v.allowsBackForwardNavigationGestures = true
        return v
    }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
