import SwiftUI
import WebKit
import PDFKit
import SwiftMail

// Fiken-skallet, del 1 (Tor 1.12.2026): «Betal via Fiken» fra en faktura i Brev.
// Claude leser fakturaen, skallet åpner Fiken (husket økt) og logger inn med det som ligger i
// nøkkelringen, også hos Aritma. Feltene fra fakturaen fylles inn med ett trykk der du står, og
// koden fra Aritma kommer rett inn (fra forslaget over tastaturet eller fra Snarveier: brev://kode?k=123456).
// Selve godkjenningen gjør du. Automatisk utfylling av hele kjøpet kommer når sidene er kartlagt
// («Kartlegg siden» sender feltnavn og knapper, aldri verdier, til tabellen brev_sidekart).

// MARK: - Innlogginger i nøkkelringen

enum FikenInnlogging {
    enum Tjeneste: String { case fiken, aritma }
    struct Konto: Codable, Equatable { var bruker = ""; var passord = "" }

    static func hent(_ t: Tjeneste) -> Konto? {
        Keychain.data(for: "skall.\(t.rawValue)").flatMap { try? JSONDecoder().decode(Konto.self, from: $0) }
    }

    static func lagre(_ k: Konto, for t: Tjeneste) {
        if k.bruker.isEmpty && k.passord.isEmpty { Keychain.delete("skall.\(t.rawValue)"); return }
        if let data = try? JSONEncoder().encode(k) { Keychain.setData(data, for: "skall.\(t.rawValue)") }
    }
}

struct FikenInnloggingView: View {
    @State private var fiken = FikenInnlogging.hent(.fiken) ?? .init()
    @State private var aritma = FikenInnlogging.hent(.aritma) ?? .init()

    var body: some View {
        Form {
            Section {
                TextField("Brukernavn (e-post)", text: $fiken.bruker)
                    .textContentType(.username).textInputAutocapitalization(.never).autocorrectionDisabled()
                SecureField("Passord", text: $fiken.passord).textContentType(.password)
            } header: { Text("Fiken") } footer: {
                Text("Koden Fiken ber om hver 90. dag, taster du selv. Skallet husker innloggingen imellom.")
            }
            Section {
                TextField("Brukernavn", text: $aritma.bruker)
                    .textContentType(.username).textInputAutocapitalization(.never).autocorrectionDisabled()
                SecureField("Passord", text: $aritma.passord).textContentType(.password)
            } header: { Text("Aritma (betaling)") } footer: {
                Text("Lagres i nøkkelringen på telefonen, aldri på en server. Koden fra SMS-en taster eller sender du selv.")
            }
        }
        .navigationTitle("Fiken-innlogging")
        .onChange(of: fiken) { _, k in FikenInnlogging.lagre(k, for: .fiken) }
        .onChange(of: aritma) { _, k in FikenInnlogging.lagre(k, for: .aritma) }
    }
}

// MARK: - Koden fra Aritma (Snarveier → brev://kode?k=123456)

@MainActor
final class FikenKode: ObservableObject {
    static let shared = FikenKode()
    @Published var kode: String?

    /// brev://kode?k=123456 (eller hele SMS-teksten i k: seks siffer på rad plukkes ut)
    @discardableResult
    func ta(imot url: URL) -> Bool {
        guard url.scheme == "brev", url.host == "kode",
              let k = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "k" })?.value
        else { return false }
        if let r = k.range(of: #"\d{4,8}"#, options: .regularExpression) { kode = String(k[r]) }
        return true
    }
}

// MARK: - Claude leser fakturaen

struct FakturaFelt: Codable, Equatable {
    var er_faktura: Bool = true
    var leverandor: String = ""
    var fakturanummer: String?
    var belop: Double = 0
    var valuta: String?
    var fakturadato: String?
    var forfall: String = ""
    var kid: String?
    var kontonummer: String?
    var melding: String?
    var beskrivelse: String?
    var sikkerhet: String = "lav"

    var belopTekst: String {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "nb_NO"); f.numberStyle = .decimal
        f.minimumFractionDigits = 2; f.maximumFractionDigits = 2
        return f.string(from: NSNumber(value: belop)) ?? String(belop)
    }

    /// 1234.56.78901 → 1234 56 78901
    var kontoTekst: String {
        let d = (kontonummer ?? "").filter(\.isNumber)
        guard d.count == 11 else { return kontonummer ?? "" }
        let a = d.prefix(4), b = d.dropFirst(4).prefix(2), c = d.suffix(5)
        return "\(a) \(b) \(c)"
    }
}

enum FakturaAI {
    @MainActor
    static func les(tekst: String, emne: String, fra: String, filnavn: String) async throws -> FakturaFelt {
        guard let tilgang = await GjorelisteInnlogging.tilgang() else { throw RuleAI.Feil.ikkeInnlogget }
        guard let url = URL(string: Secrets.supabaseURL + "/functions/v1/brev-faktura") else { throw RuleAI.Feil.server("ugyldig adresse") }
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue(Secrets.supabaseAnonKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer " + tilgang, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "tekst": String(tekst.prefix(12000)), "emne": emne, "fra": fra, "filnavn": filnavn,
        ])
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let melding = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["feil"] as? String
            throw RuleAI.Feil.server(melding ?? "Claude svarte ikke (\(status))")
        }
        return try JSONDecoder().decode(FakturaFelt.self, from: data)
    }

    /// Kontonummer per leverandør: varsel når det er nytt eller endret (vanligste fakturasvindel)
    enum KontoSjekk: Equatable { case somSist, ny, endret(fra: String), mangler }

    static func sjekkKonto(_ f: FakturaFelt) -> KontoSjekk {
        let nr = (f.kontonummer ?? "").filter(\.isNumber)
        guard !nr.isEmpty else { return .mangler }
        let alle = UserDefaults.standard.dictionary(forKey: "brev.fiken.kontonr") as? [String: String] ?? [:]
        guard let gammelt = alle[f.leverandor.lowercased()] else { return .ny }
        return gammelt == nr ? .somSist : .endret(fra: gammelt)
    }

    static func huskKonto(_ f: FakturaFelt) {
        let nr = (f.kontonummer ?? "").filter(\.isNumber)
        guard !nr.isEmpty, !f.leverandor.isEmpty else { return }
        var alle = UserDefaults.standard.dictionary(forKey: "brev.fiken.kontonr") as? [String: String] ?? [:]
        alle[f.leverandor.lowercased()] = nr
        UserDefaults.standard.set(alle, forKey: "brev.fiken.kontonr")
    }
}

// MARK: - Nettleseren i skallet

@MainActor
final class FikenSkall: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    enum Steg: Int, CaseIterable { case logger, innlogget, betaling, kode }
    @Published var ferdige: Set<Steg> = []
    @Published var vert = ""
    @Published var tittel = ""
    @Published var melding: String?
    /// Faktura-PDF-en fra e-posten, som lastes opp under «Dokumentasjon» i Fiken (Tor 2.12.2026)
    var pdf: (data: Data, navn: String)?
    @Published var pdfLastetOpp = false
    /// Nytt vindu som siden åpner (for eksempel godkjenning i banken). Vises i stedet for hovedsiden til det lukkes.
    @Published var vindu: WKWebView?
    /// Siden som vises nå: det nye vinduet hvis det er åpent, ellers Fiken
    var aktiv: WKWebView { vindu ?? web }

    let web: WKWebView
    private var innloggetForsok: Set<String> = []

    override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()   // husker innloggingen mellom gangene
        web = WKWebView(frame: .zero, configuration: config)
        super.init()
        web.navigationDelegate = self
        web.uiDelegate = self
        web.allowsBackForwardNavigationGestures = true
    }

    // MARK: Nye vinduer og dialoger (uten dette står «Godkjenn utbetaling» og spinner, Tor 2.12.2026)

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        // Samme konfigurasjon, så vinduet deler innlogging og kan snakke med Fiken-siden som åpnet det
        let nytt = WKWebView(frame: .zero, configuration: configuration)
        nytt.navigationDelegate = self
        nytt.uiDelegate = self
        nytt.allowsBackForwardNavigationGestures = true
        vindu = nytt
        return nytt
    }

    func webViewDidClose(_ webView: WKWebView) {
        if webView === vindu { lukkVindu() }
    }

    func lukkVindu() {
        vindu?.stopLoading()
        vindu = nil
        vert = web.url?.host() ?? ""
        tittel = web.title ?? ""
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        melding = message
        completionHandler()
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        // Tor har selv trykket knappen som spør; vis spørsmålet og svar ja
        melding = message
        completionHandler(true)
    }

    func start() {
        guard web.url == nil, let url = URL(string: "https://fiken.no/") else { return }
        web.load(URLRequest(url: url))
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard webView === aktiv else { return }
        vert = webView.url?.host() ?? ""
        tittel = webView.title ?? ""
        Task { await etterLasting(webView) }
    }

    private func tjeneste(for vert: String) -> FikenInnlogging.Tjeneste? {
        if vert.hasSuffix("fiken.no") { return .fiken }
        if vert.contains("aritma") { return .aritma }
        return nil
    }

    /// Fyller inn brukernavn og passord på innloggingssider (én gang per side), og merker steg
    private func etterLasting(_ web: WKWebView) async {
        let side = (web.url?.absoluteString ?? "")
        let harPassord = (try? await web.evaluateJavaScript("!!document.querySelector('input[type=password]')")) as? Bool ?? false
        if !harPassord, tjeneste(for: vert) == .fiken { ferdige.insert(.innlogget) }
        guard harPassord, let t = tjeneste(for: vert), let konto = FikenInnlogging.hent(t),
              !innloggetForsok.contains(side) else { return }
        innloggetForsok.insert(side)
        ferdige.insert(.logger)
        let js = """
        (function(u, p) {
          function sett(el, v) {
            var d = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value');
            d.set.call(el, v); el.dispatchEvent(new Event('input', {bubbles: true})); el.dispatchEvent(new Event('change', {bubbles: true}));
          }
          var pw = document.querySelector('input[type=password]'); if (!pw) return 'ingen';
          var rot = pw.form || document;
          var u1 = rot.querySelector('input[type=email], input[autocomplete=username], input[name*=user i], input[name*=mail i], input[id*=user i], input[type=text]');
          if (u1 && !u1.value) sett(u1, u);
          if (!pw.value) sett(pw, p);
          var knapp = rot.querySelector('button[type=submit], input[type=submit]') || rot.querySelector('button');
          if (knapp) setTimeout(function() { knapp.click(); }, 300);
          return 'ok';
        })(\(Self.js(konto.bruker)), \(Self.js(konto.passord)));
        """
        _ = try? await web.evaluateJavaScript(js)
        if t == .aritma { ferdige.insert(.betaling) }
    }

    /// Legger faktura-PDF-en i opplastingsfeltet på siden (Dokumentasjon → Last opp), uten filvelger.
    /// `bareHvisDokumentasjon`: brukes av den automatiske sjekken, så den bare slår til på kjøpssiden.
    @discardableResult
    func lastOppPDF(bareHvisDokumentasjon: Bool = false) async -> Bool {
        guard let pdf, !(bareHvisDokumentasjon && pdfLastetOpp) else { return false }
        let js = """
        (function(b64, navn, krev) {
          var inn = Array.prototype.slice.call(document.querySelectorAll('input[type=file]'));
          if (!inn.length) return 'ingen';
          var tekst = (document.body ? document.body.innerText : '');
          if (krev && !/Dokumentasjon|Legg ved dokumentasjon/i.test(tekst)) return 'ikke kjøp';
          var feltet = inn.find(function (i) { return !i.accept || /pdf|\\*/i.test(i.accept); }) || inn[0];
          if (feltet.files && feltet.files.length) return 'har fil';
          var bin = atob(b64), arr = new Uint8Array(bin.length);
          for (var i = 0; i < bin.length; i++) arr[i] = bin.charCodeAt(i);
          var fil = new File([arr], navn, { type: 'application/pdf' });
          var dt = new DataTransfer(); dt.items.add(fil);
          feltet.files = dt.files;
          feltet.dispatchEvent(new Event('input', { bubbles: true }));
          feltet.dispatchEvent(new Event('change', { bubbles: true }));
          return 'ok';
        })(\(Self.js(pdf.data.base64EncodedString())), \(Self.js(pdf.navn)), \(bareHvisDokumentasjon ? "true" : "false"));
        """
        let svar = (try? await web.evaluateJavaScript(js)) as? String
        if svar == "ok" {
            pdfLastetOpp = true
            melding = nil
            return true
        }
        if !bareHvisDokumentasjon {
            melding = svar == "ingen" ? "Fant ikke opplastingsfeltet på denne siden. Gå til kjøpet (Dokumentasjon) og trykk igjen."
                : svar == "har fil" ? "Kjøpet har allerede et vedlegg." : "Fikk ikke lastet opp PDF-en."
        }
        return false
    }

    /// Trykker på Fikens «Gjenkjent: …»-forslag (leverandør, datoer, fakturanummer) etter at PDF-en er lest.
    /// Hopper over felt som alt har en verdi. Gir antall forslag som ble trykket.
    @discardableResult
    func godtaForslag() async -> Int {
        let js = """
        (function() {
          var n = 0;
          var alle = document.querySelectorAll('button, [role=button], a');
          Array.prototype.forEach.call(alle, function(el) {
            var t = (el.innerText || '').trim();
            if (!/^Gjenkjent:/i.test(t) || el.dataset.brevTrykket) return;
            var boks = el.parentElement;
            for (var i = 0; i < 4 && boks && !boks.querySelector('input'); i++) boks = boks.parentElement;
            var felt = boks ? boks.querySelector('input') : null;
            if (felt && felt.value && felt.value.trim()) { el.dataset.brevTrykket = '1'; return; }
            el.dataset.brevTrykket = '1';
            el.click(); n++;
          });
          return n;
        })();
        """
        return (try? await web.evaluateJavaScript(js)) as? Int ?? 0
    }

    /// Setter tekst i feltet du har trykket på i Fiken (beløp, KID, kontonummer …)
    func fyllInn(_ tekst: String) async {
        let js = """
        (function(v) {
          var el = document.activeElement;
          if (!el || !('value' in el)) return 'ingen';
          var proto = el.tagName === 'TEXTAREA' ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
          Object.getOwnPropertyDescriptor(proto, 'value').set.call(el, v);
          el.dispatchEvent(new Event('input', {bubbles: true})); el.dispatchEvent(new Event('change', {bubbles: true}));
          return 'ok';
        })(\(Self.js(tekst)));
        """
        let svar = (try? await aktiv.evaluateJavaScript(js)) as? String
        melding = svar == "ok" ? nil : "Trykk først på feltet i Fiken, så på verdien."
    }

    /// Legger koden fra Aritma i kodefeltet. Sendes først når du trykker «Godkjenn».
    func fyllKode(_ kode: String, send: Bool) async {
        let js = """
        (function(k, send) {
          function sett(el, v) {
            Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set.call(el, v);
            el.dispatchEvent(new Event('input', {bubbles: true})); el.dispatchEvent(new Event('change', {bubbles: true}));
          }
          var felt = document.querySelector('input[autocomplete=one-time-code]') || Array.prototype.find.call(
            document.querySelectorAll('input'), function(i) {
              var t = (i.name || '') + (i.id || '') + (i.placeholder || '') + (i.getAttribute('aria-label') || '');
              return /kode|code|otp|verif|sms/i.test(t);
            }) || document.activeElement;
          if (!felt || !('value' in felt)) return 'ingen';
          sett(felt, k);
          if (send) {
            var rot = felt.form || document;
            var knapp = rot.querySelector('button[type=submit], input[type=submit]');
            if (knapp) knapp.click();
          }
          return 'ok';
        })(\(Self.js(kode)), \(send ? "true" : "false"));
        """
        let svar = (try? await aktiv.evaluateJavaScript(js)) as? String
        if svar == "ok", send { ferdige.insert(.kode) }
        melding = svar == "ok" ? nil : "Fant ikke kodefeltet på siden. Trykk på det, og prøv igjen."
    }

    /// Kart over skjemaet på siden: etiketter, feltnavn, typer og knapper. Aldri verdiene.
    func kartlegg() async -> Bool {
        let js = """
        (function() {
          function etikett(el) {
            if (el.id) { var l = document.querySelector('label[for="' + el.id + '"]'); if (l) return l.innerText.trim().slice(0, 80); }
            var p = el.closest('label'); if (p) return p.innerText.trim().slice(0, 80);
            return (el.getAttribute('aria-label') || el.placeholder || '').slice(0, 80);
          }
          var felt = Array.prototype.map.call(document.querySelectorAll('input, select, textarea'), function(el) {
            return { tag: el.tagName.toLowerCase(), type: el.type || '', name: el.name || '', id: el.id || '',
                     autocomplete: el.getAttribute('autocomplete') || '', etikett: etikett(el),
                     testid: el.getAttribute('data-testid') || '' };
          });
          var knapper = Array.prototype.map.call(document.querySelectorAll('button, a[role=button], input[type=submit]'), function(el) {
            return { tekst: (el.innerText || el.value || el.getAttribute('aria-label') || '').trim().slice(0, 60),
                     id: el.id || '', testid: el.getAttribute('data-testid') || '', type: el.type || '' };
          }).filter(function(k) { return k.tekst || k.id || k.testid; });
          var overskrifter = Array.prototype.map.call(document.querySelectorAll('h1, h2, h3'), function(h) { return h.innerText.trim().slice(0, 80); });
          return JSON.stringify({ felt: felt.slice(0, 120), knapper: knapper.slice(0, 120), overskrifter: overskrifter.slice(0, 20) });
        })();
        """
        guard let tekst = (try? await aktiv.evaluateJavaScript(js)) as? String,
              let kart = try? JSONSerialization.jsonObject(with: Data(tekst.utf8)),
              let url = aktiv.url,
              let tilgang = await GjorelisteInnlogging.tilgang(),
              let mål = URL(string: Secrets.supabaseURL + "/rest/v1/brev_sidekart") else { return false }
        var request = URLRequest(url: mål)
        request.httpMethod = "POST"
        request.setValue(Secrets.supabaseAnonKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer " + tilgang, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: [
            "vert": url.host() ?? "", "sti": url.path(), "tittel": aktiv.title ?? "", "kart": kart,
        ])
        let status = ((try? await URLSession.shared.data(for: request))?.1 as? HTTPURLResponse)?.statusCode ?? 0
        return (200..<300).contains(status)
    }

    private static func js(_ s: String) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: [s])) ?? Data("[\"\"]".utf8)
        let arr = String(decoding: data, as: UTF8.self)
        return String(arr.dropFirst().dropLast())
    }
}

struct FikenWebView: UIViewRepresentable {
    let web: WKWebView
    func makeUIView(context: Context) -> WKWebView { web }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

// MARK: - Arket «Betal via Fiken»

struct FikenSkallView: View {
    let item: MailItem
    @EnvironmentObject var mail: MailStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @StateObject private var skall = FikenSkall()
    @ObservedObject private var kodeBoks = FikenKode.shared

    enum Fase { case leser, sjekk, fiken }
    @State private var fase: Fase = .leser
    @State private var felt = FakturaFelt()
    @State private var feil: String?
    @State private var kode = ""
    @State private var kartSendt = false
    /// Kort beskjed etter «Lagre siden for Claude»
    @State private var kartMelding: String?
    @FocusState private var kodeFokus: Bool

    var body: some View {
        NavigationStack {
            Group {
                switch fase {
                case .leser:
                    ContentUnavailableView {
                        Label("Claude leser fakturaen …", systemImage: "doc.text.magnifyingglass")
                    } description: {
                        Text(feil ?? item.subject)
                    } actions: {
                        if feil != nil { Button("Fyll inn selv") { fase = .sjekk } }
                    }
                case .sjekk:
                    sjekkSkjema
                case .fiken:
                    fikenSide
                }
            }
            .navigationTitle(fase == .fiken ? "Fiken" : "Betal via Fiken")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    // Er et nytt vindu åpent (bankgodkjenning), lukker krysset bare det, som en fane i Safari
                    Button { if skall.vindu != nil { skall.lukkVindu() } else { dismiss() } } label: {
                        Label(skall.vindu != nil ? "Lukk vinduet" : "Lukk", systemImage: "xmark")
                    }
                }
                if fase == .fiken {
                    ToolbarItem(placement: .topBarTrailing) {
                        // Lagrer hvordan siden er bygget (feltnavn og knapper, aldri verdier), så Claude kan
                        // lage automatisk utfylling. Sier tydelig fra hva som skjedde (Tor 2.12.2026).
                        Button {
                            Task {
                                kartSendt = await skall.kartlegg()
                                kartMelding = kartSendt ? "Siden er lagret for Claude. Gå videre til neste side og trykk igjen."
                                                        : "Fikk ikke lagret siden. Prøv igjen."
                                try? await Task.sleep(for: .seconds(4))
                                kartSendt = false
                                kartMelding = nil
                            }
                        } label: {
                            Label(kartSendt ? "Lagret" : "Lagre siden for Claude",
                                  systemImage: kartSendt ? "checkmark.circle" : "map")
                        }
                        .accessibilityHint("Lagrer hvordan siden er bygget, ikke det du har skrevet")
                    }
                }
            }
            .task { await lesFakturaen() }
            // Fiken bytter side uten å laste på nytt: se etter kjøpssiden hvert halvannet sekund og legg inn PDF-en der
            .task(id: fase == .fiken) {
                guard fase == .fiken else { return }
                while !Task.isCancelled && !skall.pdfLastetOpp {
                    try? await Task.sleep(for: .seconds(1.5))
                    await skall.lastOppPDF(bareHvisDokumentasjon: true)
                }
                // Når Fiken har lest PDF-en, kommer «Gjenkjent: …»-forslag. Trykk på dem i et halvt minutt.
                for _ in 0..<20 where !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(1.5))
                    await skall.godtaForslag()
                }
            }
            .onChange(of: kodeBoks.kode) { _, ny in
                if let ny { kode = ny; kodeBoks.kode = nil; Task { await skall.fyllKode(ny, send: false) } }
            }
            .sensoryFeedback(.success, trigger: skall.ferdige.contains(.kode))
        }
    }

    // MARK: Sjekk feltene

    private var sjekkSkjema: some View {
        Form {
            Section {
                LabeledContent("Til") { TextField("Leverandør", text: $felt.leverandor).multilineTextAlignment(.trailing) }
                LabeledContent("Beløp") {
                    TextField("0,00", value: $felt.belop, format: .number.precision(.fractionLength(2)))
                        .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                }
                LabeledContent("Forfall") { TextField("ÅÅÅÅ-MM-DD", text: $felt.forfall).multilineTextAlignment(.trailing) }
                LabeledContent("KID") {
                    TextField("Ingen", text: Binding(get: { felt.kid ?? "" }, set: { felt.kid = $0 }))
                        .keyboardType(.numberPad).multilineTextAlignment(.trailing)
                }
                LabeledContent("Kontonummer") {
                    TextField("", text: Binding(get: { felt.kontoTekst }, set: { felt.kontonummer = $0 }))
                        .keyboardType(.numberPad).multilineTextAlignment(.trailing)
                }
                if (felt.kid ?? "").isEmpty, let m = felt.melding, !m.isEmpty {
                    LabeledContent("Melding", value: m)
                }
            } header: {
                Text("Claude har lest fakturaen")
            } footer: {
                if felt.sikkerhet != "høy" { Text("Claude er ikke helt sikker på alle feltene. Sjekk dem mot PDF-en.") }
            }

            kontoVarsel

            Section {
                Button {
                    FakturaAI.huskKonto(felt)
                    fase = .fiken
                    skall.start()
                } label: {
                    Label("Betal via Fiken", systemImage: "arrow.right")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .tint(.green)
                .listRowInsets(EdgeInsets())
                .disabled(felt.belop == 0 || felt.forfall.isEmpty)
            } footer: {
                Text("Skallet åpner Fiken og logger inn. Du fyller feltene med ett trykk og godkjenner betalingen selv.")
            }
        }
    }

    @ViewBuilder
    private var kontoVarsel: some View {
        switch FakturaAI.sjekkKonto(felt) {
        case .endret(let fra):
            Section {
                Label("Kontonummeret er ENDRET siden forrige faktura fra \(felt.leverandor) (var \(fra)). Ring leverandøren og sjekk før du betaler.",
                      systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
        case .ny:
            Section {
                Label("Første faktura fra \(felt.leverandor) i Brev. Sjekk at kontonummeret stemmer.", systemImage: "info.circle")
                    .foregroundStyle(.secondary)
            }
        case .somSist:
            Section { Label("Samme kontonummer som sist", systemImage: "checkmark.seal.fill").foregroundStyle(.green) }
        case .mangler:
            EmptyView()
        }
    }

    // MARK: Fiken i skallet

    private var fikenSide: some View {
        VStack(spacing: 0) {
            if let kartMelding {
                Label(kartMelding, systemImage: kartSendt ? "checkmark.circle.fill" : "exclamationmark.circle")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(kartSendt ? .green : .orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .transition(.opacity)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    steg("Innlogget", ferdig: skall.ferdige.contains(.innlogget))
                    if skall.pdf != nil {
                        // PDF-en legges inn av seg selv på kjøpssiden; knappen er for å gjøre det på nytt
                        Button { Task { await skall.lastOppPDF() } } label: {
                            Label(skall.pdfLastetOpp ? "PDF lastet opp" : "Last opp PDF",
                                  systemImage: skall.pdfLastetOpp ? "checkmark.circle.fill" : "doc.badge.arrow.up")
                                .font(.subheadline.weight(.semibold))
                                .frame(minHeight: 44)
                        }
                        .buttonStyle(.bordered)
                        .tint(skall.pdfLastetOpp ? .green : Theme.accent)
                    }
                    verdi("Beløp", felt.belopTekst)
                    if let kid = felt.kid, !kid.isEmpty { verdi("KID", kid) }
                    if !felt.kontoTekst.isEmpty { verdi("Konto", felt.kontoTekst) }
                    verdi("Forfall", felt.forfall)
                    verdi("Til", felt.leverandor)
                    if let nr = felt.fakturanummer, !nr.isEmpty { verdi("Faktura", nr) }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
            if let melding = skall.melding {
                Text(melding).font(.footnote).foregroundStyle(.orange).padding(.horizontal, 12).padding(.bottom, 4)
            }
            if skall.vert.contains("aritma") || !kode.isEmpty {
                kodeRad
            }
            if let vindu = skall.vindu {
                FikenWebView(web: vindu).id(ObjectIdentifier(vindu))
            } else {
                FikenWebView(web: skall.web)
            }
        }
    }

    private func steg(_ tekst: String, ferdig: Bool) -> some View {
        Label(tekst, systemImage: ferdig ? "checkmark.circle.fill" : "circle.dotted")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(ferdig ? .green : .secondary)
            .padding(.trailing, 4)
    }

    /// Trykk på et felt i Fiken, så på verdien her
    private func verdi(_ navn: String, _ tekst: String) -> some View {
        Button {
            Task { await skall.fyllInn(tekst) }
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                Text(navn).font(.caption2).foregroundStyle(.secondary)
                Text(tekst).font(.subheadline.weight(.semibold)).lineLimit(1)
            }
            .frame(minHeight: 44)
        }
        .buttonStyle(.bordered)
        .accessibilityLabel("Fyll inn \(navn): \(tekst)")
    }

    private var kodeRad: some View {
        HStack(spacing: 8) {
            TextField("Kode fra Aritma", text: $kode)
                .textContentType(.oneTimeCode)
                .keyboardType(.numberPad)
                .font(.title3.monospacedDigit())
                .focused($kodeFokus)
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
            Button {
                Task { await skall.fyllKode(kode, send: true) }
            } label: {
                Label("Godkjenn", systemImage: "checkmark")
                    .frame(minHeight: 34)
            }
            .buttonStyle(.borderedProminent)
            .tint(.green)
            .disabled(kode.count < 4)
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
        .onAppear { if kode.isEmpty { kodeFokus = true } }
    }

    // MARK: Lese PDF-en

    private func lesFakturaen() async {
        guard fase == .leser else { return }
        do {
            let message = try await mail.message(for: item)
            let pdf = message.attachments.first {
                ($0.filename?.lowercased().hasSuffix(".pdf") ?? false) || $0.contentType.lowercased().hasPrefix("application/pdf")
            }
            var tekst = ""
            if let pdf, let data = pdf.decodedData() {
                skall.pdf = (data, pdf.suggestedFilename)
                if let doc = PDFDocument(data: data) { tekst = doc.string ?? "" }
            }
            if tekst.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                tekst = message.textBody ?? message.htmlBody.map(HTMLText.plain) ?? ""
            }
            felt = try await FakturaAI.les(tekst: tekst, emne: item.subject,
                                           fra: "\(item.senderName) <\(item.senderAddress)>",
                                           filnavn: pdf?.suggestedFilename ?? "")
            if felt.leverandor.isEmpty { felt.leverandor = item.senderName }
            fase = .sjekk
        } catch {
            feil = error.localizedDescription
        }
    }
}
