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

    /// Kopierer informasjonskapslene fra innloggingsvinduet til appens nettverkskall
    func synkInformasjonskapsler() async {
        let alle = await WKWebsiteDataStore.default().httpCookieStore.allCookies()
        for c in alle where c.domain.contains("fiken.no") { HTTPCookieStorage.shared.setCookie(c) }
    }

    func sjekk() async {
        await synkInformasjonskapsler()
        do {
            _ = try await kall("GET", "/data/bruker")
            innlogget = true
        } catch {
            innlogget = false
        }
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
    func kall(_ metode: String, _ sti: String, _ body: Any? = nil) async throws -> J {
        guard let url = URL(string: sti, relativeTo: rot) else { throw Feil(errorDescription: "Ugyldig adresse") }
        var req = URLRequest(url: url)
        req.httpMethod = metode
        req.timeoutInterval = 20
        req.httpShouldHandleCookies = true
        req.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        req.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
        if metode != "GET" {
            req.setValue("application/json;charset=UTF-8", forHTTPHeaderField: "Content-Type")
            if let body { req.httpBody = try JSONSerialization.data(withJSONObject: body) }
        }
        let (data, resp) = try await URLSession.shared.data(for: req)
        let kode = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if kode == 401 || kode == 403 {
            innlogget = false
            throw Feil(errorDescription: "Fiken-innloggingen har gått ut. Logg inn på Fiken igjen i Bank-fanen.")
        }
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

    var body: some View {
        NavigationStack {
            FikenNettvisning { Task { await web.sjekk(); if web.innlogget == true { ferdig(); lukk() } } }
                .ignoresSafeArea(edges: .bottom)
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
        w.load(URLRequest(url: URL(string: "https://fiken.no/logg-inn/")!, timeoutInterval: 20))
        return w
    }
    func updateUIView(_ w: WKWebView, context: Context) {}
    func makeCoordinator() -> Delegat { Delegat(innePaaForetak) }

    final class Delegat: NSObject, WKNavigationDelegate {
        let inne: () -> Void
        init(_ inne: @escaping () -> Void) { self.inne = inne }
        func webView(_ w: WKWebView, didFinish navigation: WKNavigation!) {
            if w.url?.path.contains("/foretak/") == true { inne() }
        }
    }
}
