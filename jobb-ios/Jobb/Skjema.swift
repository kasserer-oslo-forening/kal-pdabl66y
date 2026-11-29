import SwiftUI
import WebKit

/// «I rute til stammen»-skjemaet (Microsoft Forms) som fylles ut under klargjøring, 40 min før avgang.
/// Åpnes i et ark med samme innlogging som SharePoint. Skriptet «skjema-utfyll.js» krysser av
/// Ja/Nei og fyller inn tog og dato der det finner slike felt. Du kontrollerer og trykker Send selv.
struct SkjemaRequest: Identifiable {
    let id = UUID()
    let svar: String   // "ja" / "nei"
    let tog: String
    let dato: String   // ÅÅÅÅ-MM-DD

    static let url = URL(string: "https://forms.cloud.microsoft/Pages/ResponsePage.aspx?id=8s9UHilkFEq7GVBLZ5BAWlrXGsutSWVJguRl__BL1fBUMVoxVUlDMVRXNjZPRk5JS01PVVNHTUxZSyQlQCN0PWcu")!
}

struct SkjemaSheet: View {
    let req: SkjemaRequest
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            SkjemaWeb(req: req)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle("I rute til stammen")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Ferdig") { dismiss() } } }
        }
        .presentationDragIndicator(.visible)
    }
}

private struct SkjemaWeb: UIViewRepresentable {
    let req: SkjemaRequest

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()   // samme Microsoft-innlogging som SharePoint-fanen
        cfg.applicationNameForUserAgent = "Version/26.0 Mobile/15E148 Safari/604.1"
        let data = (try? JSONSerialization.data(withJSONObject: ["svar": req.svar, "tog": req.tog, "dato": req.dato])) ?? Data("{}".utf8)
        let ucc = cfg.userContentController
        ucc.addUserScript(WKUserScript(source: "window.__jobbSkjema = \(String(decoding: data, as: UTF8.self));",
                                       injectionTime: .atDocumentStart, forMainFrameOnly: true))
        if let url = Bundle.main.url(forResource: "skjema-utfyll", withExtension: "js") ?? Bundle.main.url(forResource: "skjema-utfyll", withExtension: "js", subdirectory: "Scripts"),
           let js = try? String(contentsOf: url, encoding: .utf8) {
            ucc.addUserScript(WKUserScript(source: js, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        }
        let v = WKWebView(frame: .zero, configuration: cfg)
        v.allowsBackForwardNavigationGestures = true
        v.load(URLRequest(url: SkjemaRequest.url))
        return v
    }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
