import Foundation
import SwiftUI
import WebKit

/// Løs JSON fra Fiken-nettsiden. Strukturen er stor og udokumentert, så vi leser bare feltene vi trenger.
struct J: @unchecked Sendable {
    let v: Any?
    init(_ v: Any?) { self.v = v is NSNull ? nil : v }
    subscript(_ k: String) -> J { J((v as? [String: Any])?[k]) }
    subscript(_ i: Int) -> J { let a = v as? [Any] ?? []; return J(i < a.count ? a[i] : nil) }
    var s: String? { v as? String ?? (v as? NSNumber).map { $0.stringValue } }
    var d: Double? { (v as? NSNumber)?.doubleValue ?? (v as? String).flatMap(Double.init) }
    var i: Int? { (v as? NSNumber)?.intValue ?? (v as? String).flatMap { Int($0) } }
    var b: Bool { (v as? NSNumber)?.boolValue ?? false }
    var a: [J] { (v as? [Any] ?? []).map(J.init) }
    var finnes: Bool { v != nil }
}

/// Fikens egne nettside-kall (fiken.no/data/…), med Tors vanlige Fiken-innlogging lagret på telefonen.
/// Uoffisielt: Fiken kan endre dette. Oversikt over kallene: ctx «dok-fiken-web» i Supabase.
@MainActor
final class FikenWeb: ObservableObject {
    static let delt = FikenWeb()
    /// nil = ikke sjekket ennå
    @Published var innlogget: Bool?

    static let foretak = "lokomotivpersonalets-forening-oslo"
    private let rot = URL(string: "https://fiken.no")!

    struct Feil: LocalizedError { let errorDescription: String? }

    /// Samme identitet som Safari på iPhone, så Fiken behandler kallene som fra nettleseren
    static let nettleser = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"

    /// Kopierer informasjonskapslene fra innloggingsvinduet til appens nettverkskall
    func synkInformasjonskapsler() async {
        let alle = await WKWebsiteDataStore.default().httpCookieStore.allCookies()
        for c in alle where c.domain.contains("fiken.no") { HTTPCookieStorage.shared.setCookie(c) }
    }

    /// Sjekker innloggingen med et kall vi vet finnes (bankkontoene). «/data/bruker» fantes ikke,
    /// så sjekken svarte alltid «ikke innlogget» selv etter vellykket innlogging (feil 5.12.2026).
    /// forny: prøv «Husk meg» i bakgrunnen hvis sesjonen er gått ut (ved oppstart)
    func sjekk(forny: Bool = false) async {
        await synkInformasjonskapsler()
        do {
            let svar = try await kall("GET", "/data/foretak/\(Self.foretak)/bank/bkbf/kontoer", fornye: forny)
            innlogget = svar.finnes
        } catch {
            innlogget = false
        }
    }


    /// Fiken fornyer sesjonen med nye informasjonskapsler i svarene. De lagres også i nettvisningens lager,
    /// ellers ville neste oppstart kopiert gamle informasjonskapsler over de nye.
    private func lagreInformasjonskapsler() {
        let lager = WKWebsiteDataStore.default().httpCookieStore
        for c in HTTPCookieStorage.shared.cookies ?? [] where c.domain.contains("fiken.no") { lager.setCookie(c) }
    }

    private var fornyer: Task<Bool, Never>?

    /// Når et kall blir avvist: er innloggingen fortsatt gyldig? Hvis ikke, prøv å fornye den usynlig
    /// med «Husk meg» (åpner Fiken i en skjult nettvisning). Svarer true hvis innloggingen virker.
    func fornyHvisNodvendig() async -> Bool {
        if let f = fornyer { return await f.value }
        let t = Task<Bool, Never> { @MainActor in
            if (try? await self.kall("GET", "/data/foretak/\(Self.foretak)/bank/bkbf/kontoer", fornye: false))?.finnes == true { return true }
            await SkjultFornyelse().kjor()
            await self.synkInformasjonskapsler()
            return (try? await self.kall("GET", "/data/foretak/\(Self.foretak)/bank/bkbf/kontoer", fornye: false))?.finnes == true
        }
        fornyer = t
        let ok = await t.value
        fornyer = nil
        if ok { innlogget = true }
        return ok
    }

    func loggUt() async {
        let lager = WKWebsiteDataStore.default()
        let poster = await lager.dataRecords(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes())
        await lager.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), for: poster.filter { $0.displayName.contains("fiken") })
        for c in HTTPCookieStorage.shared.cookies ?? [] where c.domain.contains("fiken.no") { HTTPCookieStorage.shared.deleteCookie(c) }
        innlogget = false
    }

    /// Sti under /data/foretak/<foretak>/
    @discardableResult func get(_ sti: String) async throws -> J { try await kall("GET", "/data/foretak/\(Self.foretak)/\(sti)") }
    @discardableResult func post(_ sti: String, _ body: Any? = nil) async throws -> J { try await kall("POST", "/data/foretak/\(Self.foretak)/\(sti)", body) }
    @discardableResult func delete(_ sti: String) async throws -> J { try await kall("DELETE", "/data/foretak/\(Self.foretak)/\(sti)") }

    @discardableResult
    func kall(_ metode: String, _ sti: String, _ body: Any? = nil, fornye: Bool = true) async throws -> J {
        guard let url = URL(string: sti, relativeTo: rot) else { throw Feil(errorDescription: "Ugyldig adresse") }
        var req = URLRequest(url: url)
        req.httpMethod = metode
        req.timeoutInterval = 20
        req.httpShouldHandleCookies = true
        req.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        req.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
        // Fiken avviste POST fra appen med 403 selv med gyldig innlogging (5.12.2026, «Godkjenn» i Superføring).
        // Nettleseren sender Origin/Referer og nettleser-identitet; det gjør vi også, pluss XSRF-token hvis Fiken har satt et.
        req.setValue("https://fiken.no", forHTTPHeaderField: "Origin")
        req.setValue("https://fiken.no/foretak/\(Self.foretak)/", forHTTPHeaderField: "Referer")
        req.setValue(Self.nettleser, forHTTPHeaderField: "User-Agent")
        if let t = HTTPCookieStorage.shared.cookies?.first(where: { $0.domain.contains("fiken.no") && ["XSRF-TOKEN", "CSRF-TOKEN", "csrftoken"].contains($0.name) })?.value {
            req.setValue(t.removingPercentEncoding ?? t, forHTTPHeaderField: "X-XSRF-TOKEN")
        }
        if metode != "GET" {
            req.setValue("application/json;charset=UTF-8", forHTTPHeaderField: "Content-Type")
            if let body { req.httpBody = try JSONSerialization.data(withJSONObject: body) }
        }
        let (data, resp) = try await URLSession.shared.data(for: req)
        let http = resp as? HTTPURLResponse
        let kode = http?.statusCode ?? 0
        // Uten innlogging sender Fiken oss videre til innloggingssiden (HTML), ikke en feilkode
        let html = (http?.value(forHTTPHeaderField: "Content-Type") ?? "").contains("text/html")
        let tilInnlogging = http?.url?.path.contains("logg-inn") == true
        if kode == 403 && metode != "GET" && fornye {
            // Innloggingen kan godt være gyldig selv om Fiken avviser et skrivekall herfra.
            // Gjør da kallet inne i Fikens egen side (skjult nettvisning), akkurat som nettleseren gjør det.
            if await fornyHvisNodvendig() {
                return try await SkjultKall.delt.kjor(metode, sti, body)
            }
        }
        if kode == 401 || kode == 403 || tilInnlogging || (html && (200..<400).contains(kode)) {
            // Ett avvist kall betyr ikke at innloggingen er borte (Tor ble kastet ut midt i arbeidet 5.12.2026).
            // Sjekk innloggingen for seg, prøv å fornye den i bakgrunnen, og logg bare ut hvis begge feiler.
            guard fornye else {
                let tekst = String(data: data, encoding: .utf8).map { html ? "" : ": " + $0.prefix(200) } ?? ""
                throw Feil(errorDescription: "Fiken avviste kallet (\(kode))\(tekst).")
            }
            if await fornyHvisNodvendig() {
                return try await kall(metode, sti, body, fornye: false)
            }
            innlogget = false
            throw Feil(errorDescription: "Fiken-innloggingen har gått ut. Logg inn på Fiken igjen.")
        }
        lagreInformasjonskapsler()
        guard (200..<300).contains(kode) else {
            var melding = String(data: data, encoding: .utf8) ?? ""
            if let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                melding = (j["melding"] ?? j["message"] ?? j["feilmelding"] ?? j["error"]).map { "\($0)" } ?? melding
            }
            throw Feil(errorDescription: "Fiken svarte \(kode): \(melding.prefix(300))")
        }
        if data.isEmpty { return J(nil) }
        return J(try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]))
    }

    /// Henter en fil (bilag) med innloggingen, til visning
    func fil(_ sti: String) async throws -> Data {
        guard let url = URL(string: sti, relativeTo: rot) else { throw Feil(errorDescription: "Ugyldig adresse") }
        let (data, resp) = try await URLSession.shared.data(from: url)
        guard ((resp as? HTTPURLResponse)?.statusCode ?? 0) == 200 else { throw Feil(errorDescription: "Kunne ikke hente bilaget") }
        return data
    }
}

/// Fikens egen innloggingsside i appen. Logg inn med e-post og passord (+ kode).
/// Google-innlogging virker ikke inne i apper (Google sperrer det), så bruk passord her.
struct FikenInnlogging: View {
    var ferdig: () -> Void
    @Environment(\.dismiss) var lukk
    @EnvironmentObject var web: FikenWeb
    @State private var lukket = false
    @State private var sjekker = false

    private func sjekkOgLukk() async {
        guard !lukket, !sjekker else { return }
        sjekker = true
        defer { sjekker = false }
        await web.sjekk()
        if web.innlogget == true && !lukket {
            lukket = true
            ferdig()
            lukk()
        }
    }

    var body: some View {
        NavigationStack {
            FikenNettvisning { Task { await sjekkOgLukk() } }
                .ignoresSafeArea(edges: .bottom)
                .onDisappear { if !lukket { Task { await web.sjekk() } } }
                .navigationTitle("Logg inn på Fiken")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Avbryt") { lukk() } }
                }
        }
    }
}

private struct FikenNettvisning: UIViewRepresentable {
    var innePaaForetak: () -> Void

    func makeUIView(context: Context) -> WKWebView {
        let k = WKWebViewConfiguration()
        k.websiteDataStore = .default()
        let w = WKWebView(frame: .zero, configuration: k)
        w.navigationDelegate = context.coordinator
        w.allowsBackForwardNavigationGestures = true
        // Fiken bytter side uten full sidelasting etter innlogging (didFinish kommer ikke alltid),
        // så vi reagerer også når adressen eller informasjonskapslene endrer seg
        context.coordinator.adresse = w.observe(\.url, options: [.new]) { [weak c = context.coordinator] w, _ in
            DispatchQueue.main.async { c?.vurder(w.url) }
        }
        k.websiteDataStore.httpCookieStore.add(context.coordinator)
        w.load(URLRequest(url: URL(string: "https://fiken.no/logg-inn/")!, timeoutInterval: 20))
        return w
    }
    func updateUIView(_ w: WKWebView, context: Context) {}
    static func dismantleUIView(_ w: WKWebView, coordinator: Delegat) {
        coordinator.adresse = nil
        w.configuration.websiteDataStore.httpCookieStore.remove(coordinator)
    }
    func makeCoordinator() -> Delegat { Delegat(innePaaForetak) }

    final class Delegat: NSObject, WKNavigationDelegate, WKHTTPCookieStoreObserver {
        let inne: () -> Void
        var adresse: NSKeyValueObservation?
        init(_ inne: @escaping () -> Void) { self.inne = inne }
        func vurder(_ url: URL?) {
            if let url, url.host?.contains("fiken.no") == true, !url.path.contains("logg-inn") { inne() }
        }
        func webView(_ w: WKWebView, didFinish navigation: WKNavigation!) { vurder(w.url) }
        func cookiesDidChange(in cookieStore: WKHTTPCookieStore) {
            DispatchQueue.main.async { self.inne() }
        }
    }
}

/// Åpner Fiken i en usynlig nettvisning, så «Husk meg» kan logge inn på nytt uten at Tor merker det
@MainActor
private final class SkjultFornyelse: NSObject, WKNavigationDelegate {
    private var w: WKWebView?
    private var ferdig: CheckedContinuation<Void, Never>?

    func kjor() async {
        let k = WKWebViewConfiguration()
        k.websiteDataStore = .default()
        let w = WKWebView(frame: .zero, configuration: k)
        w.navigationDelegate = self
        self.w = w
        await withCheckedContinuation { c in
            ferdig = c
            w.load(URLRequest(url: URL(string: "https://fiken.no/foretak/\(FikenWeb.foretak)/")!, timeoutInterval: 15))
            Task { try? await Task.sleep(for: .seconds(15)); self.slutt() }
        }
        self.w = nil
    }

    private func slutt() { ferdig?.resume(); ferdig = nil }

    nonisolated func webView(_ w: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in
            // La Fikens egen side få tid til å fornye sesjonen
            try? await Task.sleep(for: .seconds(2))
            self.slutt()
        }
    }
    nonisolated func webView(_ w: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in self.slutt() }
    }
    nonisolated func webView(_ w: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in self.slutt() }
    }
}

/// Gjør et Fiken-kall inne i Fikens egen side i en skjult nettvisning (fetch med nettleserens innlogging,
/// Origin og eventuelle sikkerhetstokens). Reserve når Fiken avviser skrivekall fra appen med 403 (5.12.2026).
@MainActor
final class SkjultKall: NSObject, WKNavigationDelegate {
    static let delt = SkjultKall()
    private var w: WKWebView?
    private var klar = false
    private var venter: [CheckedContinuation<Void, Never>] = []

    private func side() async -> WKWebView {
        if let w, klar { return w }
        let w = self.w ?? {
            let k = WKWebViewConfiguration()
            k.websiteDataStore = .default()
            let n = WKWebView(frame: .zero, configuration: k)
            n.navigationDelegate = self
            n.customUserAgent = FikenWeb.nettleser
            self.w = n
            n.load(URLRequest(url: URL(string: "https://fiken.no/foretak/\(FikenWeb.foretak)/")!, timeoutInterval: 20))
            Task { try? await Task.sleep(for: .seconds(20)); self.ferdigLastet() }
            return n
        }()
        if !klar { await withCheckedContinuation { venter.append($0) } }
        return w
    }

    private func ferdigLastet() {
        klar = true
        let v = venter; venter = []
        v.forEach { $0.resume() }
    }

    nonisolated func webView(_ w: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in self.ferdigLastet() }
    }
    nonisolated func webView(_ w: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in self.ferdigLastet() }
    }
    nonisolated func webView(_ w: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in self.ferdigLastet() }
    }

    func kjor(_ metode: String, _ sti: String, _ body: Any?) async throws -> J {
        let w = await side()
        var tekst: String? = nil
        if let body { tekst = String(data: try JSONSerialization.data(withJSONObject: body), encoding: .utf8) }
        let js = """
        const c = document.cookie.split('; ').find(x => /^(XSRF-TOKEN|CSRF-TOKEN|csrftoken)=/.test(x));
        const m = document.querySelector('meta[name="_csrf"], meta[name="csrf-token"]');
        const h = {'Accept': 'application/json, text/plain, */*', 'X-Requested-With': 'XMLHttpRequest'};
        if (c) h['X-XSRF-TOKEN'] = decodeURIComponent(c.split('=').slice(1).join('='));
        if (m) h[document.querySelector('meta[name="_csrf_header"]')?.content || 'X-CSRF-TOKEN'] = m.content;
        if (body !== null) h['Content-Type'] = 'application/json;charset=UTF-8';
        const r = await fetch(sti, {method: metode, headers: h, body: body, credentials: 'include'});
        return {kode: r.status, tekst: await r.text()};
        """
        let svar = try await w.callAsyncJavaScript(js, arguments: ["metode": metode, "sti": sti, "body": tekst ?? NSNull()], contentWorld: .page)
        let d = svar as? [String: Any]
        let kode = (d?["kode"] as? NSNumber)?.intValue ?? 0
        let innhold = d?["tekst"] as? String ?? ""
        guard (200..<300).contains(kode) else {
            if kode == 401 || kode == 403 { klar = false; self.w = nil }
            throw FikenWeb.Feil(errorDescription: "Fiken avviste kallet (\(kode))\(innhold.isEmpty || innhold.hasPrefix("<") ? "" : ": " + innhold.prefix(200)).")
        }
        if innhold.isEmpty { return J(nil) }
        return J(try? JSONSerialization.jsonObject(with: Data(innhold.utf8), options: [.fragmentsAllowed]))
    }
}
