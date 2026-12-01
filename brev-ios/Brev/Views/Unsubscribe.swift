import SwiftUI
import WebKit
import SwiftMail

// Avmelding i bakgrunnen (Tor 1.12.2026): trykker du på en avmeldingslenke i en e-post, åpnes ikke Safari.
// 1. Har e-posten «List-Unsubscribe» med ett-trykks avmelding (RFC 8058), sendes den med en gang.
// 2. Ellers åpnes lenken i en usynlig nettleser. Står det at du er avmeldt, er det ferdig;
//    ellers trykkes knappen for å bekrefte («Unsubscribe», «Meld av», «Bekreft» …), og siden sjekkes igjen.
// 3. Går ingen av delene, får du en knapp for å åpne siden selv.

@MainActor
final class Unsubscriber: NSObject, ObservableObject, WKNavigationDelegate {
    static let shared = Unsubscriber()

    enum Status: Equatable {
        case working
        case done(String)
        case needsPage(URL)
        case failed(String)
    }
    @Published private(set) var status: [String: Status] = [:]

    private var web: WKWebView?
    private var loaded: CheckedContinuation<Void, Never>?

    // MARK: Gjenkjenning

    static func headerLinks(_ info: MessageInfo) -> (https: [URL], mailto: [URL], oneClick: Bool) {
        let fields = info.additionalFields ?? [:]
        let raw = fields["list-unsubscribe"] ?? ""
        var https: [URL] = [], mailto: [URL] = []
        for part in raw.components(separatedBy: ",") {
            let value = part.trimmingCharacters(in: CharacterSet(charactersIn: " <>\t\r\n"))
            guard let url = URL(string: value) else { continue }
            if url.scheme == "https" || url.scheme == "http" { https.append(url) }
            if url.scheme == "mailto" { mailto.append(url) }
        }
        let oneClick = (fields["list-unsubscribe-post"] ?? "").lowercased().contains("one-click")
        return (https, mailto, oneClick)
    }

    private static let words = ["unsubscribe", "unsub", "avmeld", "avregistr", "meld-av", "meldav", "optout",
                                "opt-out", "opt_out", "remove-me", "abmelden", "afmeld", "avsluttabonnement"]

    /// Er lenken du trykket på en avmeldingslenke?
    static func isUnsubscribe(_ url: URL, info: MessageInfo) -> Bool {
        guard url.scheme == "https" || url.scheme == "http" else { return false }
        let s = url.absoluteString.lowercased()
        if words.contains(where: { s.contains($0) }) { return true }
        return headerLinks(info).https.contains { $0.absoluteString == url.absoluteString }
    }

    // MARK: Avmelding

    func unsubscribe(_ item: MailItem, info: MessageInfo, clicked: URL?) async {
        if case .working = status[item.id] { return }
        status[item.id] = .working
        let links = Self.headerLinks(info)
        let sender = item.senderName.isEmpty ? item.senderAddress : item.senderName

        // 1. Ett trykk (RFC 8058): POST «List-Unsubscribe=One-Click» til adressen i overskriften
        if links.oneClick, let target = links.https.first, await oneClick(target) {
            status[item.id] = .done("Du er meldt av \(sender)")
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            return
        }

        // 2. Lenken (den du trykket på, ellers den i overskriften) i en usynlig nettleser
        if let page = clicked ?? links.https.first {
            if await viaPage(page) {
                status[item.id] = .done("Du er meldt av \(sender)")
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            } else {
                status[item.id] = .needsPage(page)
            }
            return
        }
        status[item.id] = .failed("Fant ingen måte å melde av på automatisk.")
    }

    func dismiss(_ item: MailItem) { status[item.id] = nil }

    private func oneClick(_ url: URL) async -> Bool {
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data("List-Unsubscribe=One-Click".utf8)
        guard let (_, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse else { return false }
        return (200..<300).contains(http.statusCode)
    }

    private static let checkScript = """
    (function () {
      var t = (document.body ? document.body.innerText : '').toLowerCase();
      var ok = /(unsubscribed|you have been removed|you('|’)ll no longer|successfully|du er (nå )?(meldt av|avmeldt|fjernet)|avmeldingen er|er avmeldt|du vil ikke (lenger )?motta|abgemeldet)/.test(t);
      return ok ? 'ferdig' : 'nei';
    })();
    """

    private static let clickScript = """
    (function () {
      var re = /(unsubscribe|meld (meg )?av|avmeld|avslutt|bekreft|confirm|opt.?out|ja,|yes|remove|stopp|abmelden)/i;
      var els = Array.prototype.slice.call(document.querySelectorAll('button, input[type=submit], input[type=button], a[role=button], [role=button]'));
      for (var i = 0; i < els.length; i++) {
        var e = els[i], t = (e.innerText || e.value || e.getAttribute('aria-label') || '').trim();
        if (t && t.length < 60 && re.test(t)) { e.click(); return 'trykket'; }
      }
      var f = document.querySelector('form'); if (f) { f.submit(); return 'sendt'; }
      return 'ingen';
    })();
    """

    private func viaPage(_ url: URL) async -> Bool {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 800), configuration: config)
        view.navigationDelegate = self
        web = view
        defer { web = nil }
        await load { view.load(URLRequest(url: url, timeoutInterval: 20)) }
        if await check(view) { return true }
        let clicked = (try? await view.evaluateJavaScript(Self.clickScript)) as? String ?? "ingen"
        guard clicked != "ingen" else { return false }
        await load(waitOnly: true)
        try? await Task.sleep(for: .seconds(1.5))   // sider som bekrefter uten ny lasting
        return await check(view)
    }

    private func check(_ view: WKWebView) async -> Bool {
        ((try? await view.evaluateJavaScript(Self.checkScript)) as? String) == "ferdig"
    }

    /// Venter til siden er lastet (eller 15 sekunder)
    private func load(waitOnly: Bool = false, _ start: (() -> Void)? = nil) async {
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            loaded = c
            start?()
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(waitOnly ? 6 : 15))
                self?.finishLoad()
            }
        }
    }

    private func finishLoad() {
        loaded?.resume()
        loaded = nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finishLoad() }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { finishLoad() }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { finishLoad() }
}

/// Linjen øverst i e-posten mens Brev melder deg av, og resultatet
struct UnsubscribeStatusRow: View {
    let item: MailItem
    @ObservedObject private var unsubscriber = Unsubscriber.shared
    @Environment(\.openURL) private var openURL

    var body: some View {
        if let status = unsubscriber.status[item.id] {
            HStack(spacing: 10) {
                switch status {
                case .working:
                    ProgressView()
                    Text("Melder deg av …").foregroundStyle(.secondary)
                case .done(let text):
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text(text)
                case .needsPage(let url):
                    Image(systemName: "exclamationmark.circle").foregroundStyle(.orange)
                    Text("Siden må bekreftes").foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    Button("Åpne siden") { openURL(url) }
                case .failed(let text):
                    Image(systemName: "xmark.circle").foregroundStyle(.red)
                    Text(text).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .font(.subheadline)
            .frame(minHeight: 44)
            .padding(.horizontal, 12)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .accessibilityElement(children: .combine)
            .padding(.horizontal, 14)
        }
    }
}
