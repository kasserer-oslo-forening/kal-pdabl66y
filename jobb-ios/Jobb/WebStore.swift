import SwiftUI
import WebKit
import UserNotifications

/// Holder ett nettvindu per jobbside i live, så du kan hoppe mellom fanene
/// uten at sidene lastes på nytt.
@MainActor
final class WebStore: NSObject, ObservableObject {
    @Published var selected: Site = .dagsverk {
        // GTPS: vis hvor loket er nå hver gang fanen åpnes, ikke der det var sist
        didSet { if selected == .gtps, oldValue != .gtps { views[.gtps]?.evaluateJavaScript("window.__jobbVisLok && window.__jobbVisLok()", in: nil, in: .page, completionHandler: nil) } }
    }
    @Published var loading: [Site: Bool] = [:]
    @Published var phonebookCount: Int = Phonebook.load().count

    private(set) var views: [Site: WKWebView] = [:]
    private var pendingTrain: (id: String, date: String)?
    private var phonebookPending = false
    @Published var phonebookStatus: String = ""
    @Published var contactsStatus: String = ""
    @Published var skjema: SkjemaRequest?
    var skjemaSender: SkjemaSender?
    @Published var skjemaResult = 0
    @Published var sporvalg: SporValg?
    /// Koder og telefonnumre per sted (nøkkelringen). `stederFokus` != nil: arket er åpent.
    @Published var steder: [Sted] = StedLager.load()
    @Published var stederFokus: String?
    /// FIDO-merker per stasjon for neste tog (K+, ubetjent, kunngjøringer) og status til Innstillinger
    @Published var fidoStatus = ""
    var fidoStasjoner: [String: Any] = [:]
    /// SharePoint-fanen viser en PDF (vognopptak): ATC-tabellen vises i et ark under
    @Published var spPdf: URL?
    @Published var atcHidden = false
    @Published var tpo: TPOSnapshot? = TPOStore.load()
    @Published var tpoStatus: String = ""
    @Published var tpoFetchedAt: Date?
    private var tpoPending = false
    private var tpoURLWatch: NSKeyValueObservation?

    // Brief før jobb (Briefing.swift)
    var nextTrains: [NextTrain] = []
    @Published var trainInfo: [String: TrainInfo] = [:]
    @Published var lokSummary: String = ""
    var briefingRunning = false
    var lokRefreshing = false
    /// Lok lest fra vendingslista per tog (tekstgjenkjenning er treg, så den gjøres ikke på nytt ved hver oppfrisking)
    var vendingShorts: [String: [String]] = [:]
    var lastBriefing: Date?
    /// Har du selv gått et annet sted i FIDO/GTPS? Da lar appen den være.
    var fidoUserNavigated = false
    var gtpsUserNavigated = false

    func view(for site: Site) -> WKWebView {
        if let v = views[site] { return v }
        let v = makeWebView(for: site)
        views[site] = v
        if site == .tpo {
            // TPO er en enkeltside-app: etter innlogging byttes adressen uten ny sidelasting
            tpoURLWatch = v.observe(\.url, options: [.new]) { [weak self] wv, _ in
                Task { @MainActor in
                    guard let self, self.tpoPending, self.isTPOLoggedIn(wv.url) else { return }
                    try? await Task.sleep(for: .seconds(1)) // la TPO lagre innloggingen først
                    self.runTPOFetch(in: wv)
                }
            }
        }
        v.load(URLRequest(url: site.home))
        return v
    }

    /// Bytt fane, og åpne eventuelt en bestemt adresse der.
    func open(_ url: URL, in site: Site) {
        selected = site
        let v = view(for: site)
        if v.url != url { v.load(URLRequest(url: url)) }
    }

    func goHome(_ site: Site) {
        if site.topasView != nil { return refreshTopas(site, fallback: site.home) }
        // FIDO: til ruta for toget ditt, ikke startsiden (skiftemodus brukes nesten bare på Alnabru)
        if site == .fido, let url = fidoRouteURL() {
            fidoUserNavigated = false
            view(for: site).load(URLRequest(url: url))
            return
        }
        view(for: site).load(URLRequest(url: site.home))
    }
    func reload(_ site: Site) {
        if site.topasView != nil { return refreshTopas(site, fallback: nil) }
        view(for: site).reload()
    }

    /// TOPAS-fanene: be skallet hente nye data, så vanlig TOPAS aldri glimter fram.
    /// Bare hvis skallet ikke kjører (innlogging o.l.) lastes siden på vanlig måte.
    private func refreshTopas(_ site: Site, fallback: URL?) {
        let v = view(for: site)
        v.evaluateJavaScript("window.__jobbRefresh ? window.__jobbRefresh() : false", in: nil, in: .page) { result in
            if case .success(let ok) = result, (ok as? Bool) == true { return }
            Task { @MainActor in
                if let fallback { v.load(URLRequest(url: fallback)) } else { v.reload() }
            }
        }
    }
    /// Ruta i FIDO for toget du kjører nå eller skal kjøre.
    func fidoRouteURL() -> URL? {
        guard let t = nextTrains.first else { return nil }
        let p = t.date.split(separator: "-")
        guard p.count == 3 else { return nil }
        return URL(string: "https://fido.banenor.no/Rolle/Rute/\(p[2]).\(p[1]).\(p[0])/\(t.id)")
    }

    /// Siste gang appen logget inn selv på et nettsted (stopper hvis passordet er feil, så den ikke går i ring)
    private var autoLogin: [String: Date] = [:]

    private func innlogging(_ host: String, _ d: [String: Any]) {
        if d["lagre"] as? Bool == true {
            let user = d["user"] as? String ?? ""
            Innlogginger.lagre(host, user: user, pass: d["pass"] as? String)
            return
        }
        guard d["trenger"] as? Bool == true, let k = Innlogginger.hent(host) else { return }
        let harPassordfelt = d["harPassordfelt"] as? Bool ?? false
        if harPassordfelt && k.pass == nil { return }
        var send = Innlogginger.automatisk
        if let sist = autoLogin[host], Date().timeIntervalSince(sist) < 120 { send = false }   // innloggingen feilet nettopp
        if send { autoLogin[host] = Date() }
        guard let args = try? JSONSerialization.data(withJSONObject: [k.user, harPassordfelt ? (k.pass ?? "") : "", send]),
              let json = String(data: args, encoding: .utf8) else { return }
        for v in views.values where v.url?.host == host {
            v.evaluateJavaScript("window.__jobbFyllInn && window.__jobbFyllInn(...\(json))", in: nil, in: .page, completionHandler: nil)
        }
    }

    /// Dine tog i dag og de neste (fra Dagsverk) til SharePoint-snarveien («Vognopptak i dag – Dine tog»)
    func pushMineTog() {
        let ids = Array(NSOrderedSet(array: nextTrains.prefix(4).map(\.id))) as? [String] ?? []
        UserDefaults.standard.set(ids, forKey: "mineTog")
        guard let d = try? JSONSerialization.data(withJSONObject: ids), let json = String(data: d, encoding: .utf8) else { return }
        views[.vognopptak]?.evaluateJavaScript("window.__jobbMineTog = \(json); window.__jobbSetMineTog && window.__jobbSetMineTog(\(json))", in: nil, in: .page, completionHandler: nil)
    }

    /// Fortell FIDO-drakten hvilket tog som er ditt, så togfeltet i søket ikke står med et gammelt nummer.
    func fillFIDOTrain() {
        guard let t = nextTrains.first, let v = views[.fido],
              let d = try? JSONSerialization.data(withJSONObject: ["tog": t.id, "dato": t.date]),
              let json = String(data: d, encoding: .utf8) else { return }
        v.evaluateJavaScript("window.__jobbTog = \(json); window.__jobbFyllTog && window.__jobbFyllTog();", in: nil, in: .page, completionHandler: nil)
    }

    /// Les K+, ubetjent og kunngjøringer per stasjon fra ruta i FIDO-fanen, og gi det til Tog-fanen.
    func fetchFIDOStations(_ t: NextTrain) async {
        let p = t.date.split(separator: "-")
        guard p.count == 3 else { return }
        let sti = "/Rolle/Rute/\(p[2]).\(p[1]).\(p[0])/\(t.id)"
        guard let res = try? await runJS(.fido, file: "fido-stasjoner", world: .page, ready: { $0.path.hasPrefix(sti) }) as? [String: Any],
              let st = res["stasjoner"] as? [[String: Any]], !st.isEmpty else {
            fidoStatus = "Fikk ikke lest ruta for \(t.id) i FIDO (innlogget? står FIDO-fanen på ruta?)"
            return
        }
        let k = st.filter { $0["kpluss"] as? Bool == true }.count
        let u = st.filter { $0["ubetjent"] as? Bool == true }.count
        let kg = st.reduce(0) { $0 + ($1["kunngj"] as? Int ?? 0) }
        let f = DateFormatter(); f.dateFormat = "HH:mm"
        fidoStatus = "Sist lest \(f.string(from: Date())) for \(t.id): \(st.count) stasjoner, K+ på \(k), ubetjent på \(u), \(kg) kunngjøringer"
        fidoStasjoner = ["tog": t.id, "dato": t.date, "stasjoner": st]
        pushFido()
    }

    func pushFido() {
        let i = Innstillinger.shared
        var o = fidoStasjoner
        o["vis"] = ["k": i.fidoKpluss, "u": i.fidoUbetjent, "kg": i.fidoKunngjoringer]
        guard let d = try? JSONSerialization.data(withJSONObject: o), let json = String(data: d, encoding: .utf8) else { return }
        for site in [Site.tog, .dagsverk] {
            views[site]?.evaluateJavaScript("window.__jobbSetFido && window.__jobbSetFido(\(json))", in: nil, in: .page, completionHandler: nil)
        }
    }

    func back(_ site: Site) { if view(for: site).canGoBack { view(for: site).goBack() } }

    /// Hent telefonlisten fra SharePoint (i SharePoint-fanen, der innloggingen er).
    /// Kjøres når appen starter/kommer fram og lista er eldre enn et døgn, eller når du ber om det.
    func refreshPhonebook(force: Bool = false) {
        guard force || Phonebook.isStale else { return }
        phonebookPending = true
        phonebookStatus = "Henter telefonliste …"
        let v = view(for: .vognopptak)
        if !v.isLoading, v.url?.host?.lowercased() == "nsbas.sharepoint.com" { runPhonebookFetch(in: v) }
    }

    private func runPhonebookFetch(in v: WKWebView) {
        guard phonebookPending, let js = Phonebook.extractorJS else { return }
        phonebookPending = false
        v.callAsyncJavaScript(js, arguments: [:], in: nil, in: .page) { [weak self] result in
            Task { @MainActor in
                guard let self else { return }
                switch result {
                case .success(let value):
                    let dict = value as? [String: Any]
                    let lines = dict?["linjer"] as? [String] ?? []
                    let source = dict?["kilde"] as? String ?? ""
                    if lines.isEmpty {
                        self.phonebookStatus = "Fant ingen navn i telefonlisten"
                    } else {
                        let changed = Phonebook.save(lines, source: source)
                        self.phonebookStatus = "Telefonliste: \(lines.count) personer"
                        if changed { self.phonebookChanged() }
                        self.syncContacts(userInitiated: false)
                    }
                case .failure(let error):
                    self.phonebookStatus = "Telefonliste: \(error.localizedDescription)"
                }
            }
        }
    }

    // MARK: TPO

    /// Hent et nytt øyeblikksbilde fra TPO så snart TPO-vinduet er innlogget.
    func refreshTPO(force: Bool = false) {
        if !force, let d = tpo?.hentetDato, Date().timeIntervalSince(d) < 15 * 60 { return }
        tpoPending = true
        let v = view(for: .tpo)
        if !v.isLoading, isTPOLoggedIn(v.url) { runTPOFetch(in: v) }
        else { tpoStatus = "Logg inn i TPO, så henter appen dataene med en gang." }
    }

    private func isTPOLoggedIn(_ url: URL?) -> Bool {
        guard let url, url.host?.lowercased() == "tpowebservice.nsb.no" else { return false }
        return url.path.hasPrefix("/app/") && !url.path.hasPrefix("/app/login")
    }

    private func runTPOFetch(in v: WKWebView) {
        guard tpoPending, let js = TPOStore.script else { return }
        tpoPending = false
        tpoStatus = "Henter fra TPO …"
        v.callAsyncJavaScript(js, arguments: [:], in: nil, in: .page) { [weak self] result in
            Task { @MainActor in
                guard let self else { return }
                switch result {
                case .success(let value):
                    do {
                        guard let json = value as? String else { throw NSError(domain: "Jobb", code: 2) }
                        self.tpo = try TPOStore.save(json: json)
                        self.tpoStatus = "Lagret fra TPO \(TPOFormat.ago(Date()))"
                        self.tpoFetchedAt = Date()
                        self.varsleTPOEndringer()
                    } catch {
                        self.tpoStatus = "Klarte ikke lese svaret fra TPO"
                    }
                case .failure(let error):
                    self.tpoStatus = "TPO: \(error.localizedDescription)"
                    self.tpoPending = true // prøv igjen når du har logget inn
                }
            }
        }
    }

    /// Nye avvik mellom TPO og jobbkalenderen, og nye svar på henvendelser: varsling på telefonen.
    func varsleTPOEndringer() {
        guard let snap = tpo else { return }
        let avvik = TPOAvvik.finn(snap, PrivateCalendar.load())
        let svar = (snap.varselListe ?? []).map(TPOVarsel.fra).filter { $0.status != nil }
        let d = UserDefaults.standard
        let kjent = Set(d.stringArray(forKey: "tpo.varslet") ?? [])
        let nyeAvvik = avvik.filter { !kjent.contains($0) }
        let nyeSvar = svar.filter { !kjent.contains($0.id) }
        d.set(Array(Array(kjent.union(avvik).union(svar.map(\.id))).suffix(300)), forKey: "tpo.varslet")
        guard !nyeAvvik.isEmpty || !nyeSvar.isEmpty else { return }
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { ok, _ in
            guard ok else { return }
            if !nyeAvvik.isEmpty {
                let c = UNMutableNotificationContent()
                c.title = nyeAvvik.count == 1 ? "Endret tjeneste i TPO" : "\(nyeAvvik.count) endrede tjenester i TPO"
                c.body = nyeAvvik.prefix(4).joined(separator: "\n")
                c.categoryIdentifier = JobbVarsler.kategori
                center.add(UNNotificationRequest(identifier: "tpo-avvik-\(Date().timeIntervalSince1970)", content: c, trigger: nil))
            }
            for v in nyeSvar.prefix(3) {
                let c = UNMutableNotificationContent()
                c.title = "Henvendelse \(v.status?.lowercased() ?? "")"
                c.body = v.tekst
                c.categoryIdentifier = JobbVarsler.kategori
                center.add(UNNotificationRequest(identifier: "tpo-svar-\(v.id.hashValue)", content: c, trigger: nil))
            }
        }
    }

    /// Appen kommer fram etter en stund borte (på vei til jobb): vis toget du skal kjøre
    /// i Tog og FIDO, oppdater TOPAS og hent lok/vognopptak på nytt.

    /// Toget vognopptaket i SharePoint gjelder (tognummer i filnavnet), ellers neste tog.
    func atcTrain() -> (String?, VognInfo?) {
        let name = spPdf?.lastPathComponent.removingPercentEncoding ?? ""
        if let hit = trainInfo.first(where: { k, v in v.vogn != nil && name.range(of: "(^|[^0-9])\(k)([^0-9]|$)", options: .regularExpression) != nil }) {
            return (hit.key, hit.value.vogn)
        }
        if let t = nextTrains.first { return (t.id, trainInfo[t.id]?.vogn) }
        return (nil, nil)
    }

    /// Interne adresser er endret: legg inn skriptene på nytt og last sidene som bruker dem.
    func oppsettEndret() {
        for (site, v) in views where site == .vognopptak || site.topasView != nil {
            installScripts(in: v.configuration.userContentController, for: site)
            if site == .vognopptak { v.load(URLRequest(url: Oppsett.spURL)) } else { v.reload() }
        }
    }

    /// Fyll ut og send «Lok til stamme»-skjemaet i bakgrunnen, og vis resultatet på raden i Dagsverk.
    func sendSkjema(_ req: SkjemaRequest) {
        guard skjemaSender == nil else { return }
        guard Oppsett.skjemaURL != nil else {
            pushSkjemaStatus(req.key, ["status": "feil", "svar": req.svar, "msg": "Legg inn skjemalenken under Innstillinger → Interne adresser"])
            return
        }
        pushSkjemaStatus(req.key, ["status": "sender", "svar": req.svar])
        let sender = SkjemaSender()
        skjemaSender = sender
        sender.send(req) { [weak self] ok, msg, sum in
            guard let self else { return }
            self.skjemaSender = nil
            let f = DateFormatter(); f.dateFormat = "HH:mm"
            self.pushSkjemaStatus(req.key, ["status": ok ? "sendt" : "feil", "svar": req.svar, "tid": f.string(from: Date()), "msg": ok ? sum : msg])
            self.skjemaResult += ok ? 1 : 0
        }
    }

    private func pushSkjemaStatus(_ key: String, _ st: [String: String]) {
        guard let data = try? JSONSerialization.data(withJSONObject: [key, st]), let args = String(data: data, encoding: .utf8) else { return }
        let js = "window.__jobbSkjemaStatus && window.__jobbSkjemaStatus(...\(args))"
        for site in [Site.dagsverk, .tog] { views[site]?.evaluateJavaScript(js, in: nil, in: .page, completionHandler: nil) }
    }

    func saveSteder() {
        StedLager.save(steder)
        pushSteder()
    }

    /// Bare steder med noe utfylt sendes til Dagsverk; navnene på tomme steder sendes for «Legg inn»-lenken.
    func pushSteder() {
        let list: [[String: Any]] = steder.map { s in
            ["navn": s.navn, "felt": s.felt.filter { !$0.verdi.trimmingCharacters(in: .whitespaces).isEmpty }.map { ["navn": $0.navn, "type": $0.type, "verdi": $0.verdi] }]
        }
        guard let d = try? JSONSerialization.data(withJSONObject: list), let json = String(data: d, encoding: .utf8) else { return }
        let js = "window.__jobbSetSteder && window.__jobbSetSteder(\(json))"
        for site in [Site.dagsverk, .tog] { views[site]?.evaluateJavaScript(js, in: nil, in: .page, completionHandler: nil) }
    }

    /// Sporet du valgte i arket: tilbake til Dagsverk-siden.
    func setSpor(_ v: SporValg, _ spor: String) {
        guard let k = try? JSONSerialization.data(withJSONObject: [v.key, v.felt, spor]),
              let args = String(data: k, encoding: .utf8) else { return }
        let js = "window.__jobbSetSpor && window.__jobbSetSpor(...\(args))"
        for site in [Site.dagsverk, .tog] { views[site]?.evaluateJavaScript(js, in: nil, in: .page, completionHandler: nil) }
    }

    func wakeUp(after seconds: TimeInterval) {
        if seconds > 30 * 60 {
            fidoUserNavigated = false
            gtpsUserNavigated = false
            views[.tog]?.evaluateJavaScript("window.__jobbResetTrain && window.__jobbResetTrain()", in: nil, in: .page, completionHandler: nil)
            views[.dagsverk]?.evaluateJavaScript("window.__jobbRefresh && window.__jobbRefresh()", in: nil, in: .page, completionHandler: nil)
            runBriefing(force: true)
        } else {
            runBriefing()
        }
        // Rundt oppmøtet: står ikke loket klart, les lokparkering på nytt hver gang appen åpnes
        if !briefingRunning { refreshLok() }
    }

    /// Legg kollegaene inn i Kontakter som «Fornavn CN Etternavn». Første gang spør iOS om lov;
    /// etter det synkes det av seg selv hver gang telefonlista er hentet på nytt.
    func syncContacts(userInitiated: Bool) {
        guard userInitiated || ContactsSync.enabled else { return }
        let lines = Phonebook.load()
        guard !lines.isEmpty else { contactsStatus = "Telefonlista er ikke hentet ennå"; return }
        Task {
            guard await ContactsSync.requestAccess() else {
                contactsStatus = "Jobb har ikke tilgang til Kontakter (Innstillinger › Apper › Jobb)"
                return
            }
            ContactsSync.enabled = true
            contactsStatus = "Synker kontakter …"
            do {
                let r = try await Task.detached(priority: .utility) { try ContactsSync.sync(lines) }.value
                var deler: [String] = []
                if r.nye > 0 { deler.append("\(r.nye) nye") }
                if r.oppdatert > 0 { deler.append("\(r.oppdatert) oppdatert") }
                if r.finnesFraFor > 0 { deler.append("\(r.finnesFraFor) har du fra før") }
                contactsStatus = "Kontakter: " + (deler.isEmpty ? "alt er oppdatert" : deler.joined(separator: ", "))
            } catch {
                contactsStatus = "Kontakter: \(error.localizedDescription)"
            }
        }
    }

    /// Etter ny telefonliste: bygg skriptene på nytt og last TOPAS på nytt.
    func phonebookChanged() {
        phonebookCount = Phonebook.load().count
        for (site, v) in views {
            installScripts(in: v.configuration.userContentController, for: site)
            if site.topasView != nil { v.reload() }
        }
    }

    // MARK: - Oppsett

    private func makeWebView(for site: Site) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default() // felles og varig innlogging for alle fanene
        cfg.applicationNameForUserAgent = "Version/26.0 Mobile/15E148 Safari/604.1"
        cfg.allowsInlineMediaPlayback = true
        cfg.defaultWebpagePreferences.preferredContentMode = .mobile
        cfg.dataDetectorTypes = [.phoneNumber]
        installScripts(in: cfg.userContentController, for: site)
        cfg.userContentController.add(MessageProxy(self), name: "jobb")

        // Sidene må få en størrelse selv om fanen ikke vises (lokparkering leses ut fra oppsettet)
        let v = WKWebView(frame: CGRect(x: 0, y: 0, width: 393, height: 852), configuration: cfg)
        v.navigationDelegate = self
        v.uiDelegate = self
        v.allowsBackForwardNavigationGestures = true
        v.isInspectable = true
        v.scrollView.contentInsetAdjustmentBehavior = .automatic
        // Dra ned for å laste siden på nytt, som i Safari (design-review 30.11.2026)
        let rc = UIRefreshControl()
        rc.addAction(UIAction { [weak self, weak rc] _ in
            self?.reload(site)
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(0.8))
                rc?.endRefreshing()
            }
        }, for: .valueChanged)
        v.scrollView.refreshControl = rc
        return v
    }

    private func installScripts(in ucc: WKUserContentController, for site: Site) {
        ucc.removeAllUserScripts()
        // Interne adresser (SharePoint-område, mapper) fra nøkkelringen, i begge skriptverdenene
        for world in [WKContentWorld.page, .defaultClient] {
            ucc.addUserScript(WKUserScript(source: Oppsett.js, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: world))
        }
        // Hvilken TOPAS-visning denne fanen skal vise (skallet skjuler da sin egen meny)
        if let view = site.topasView {
            // Skjul vanlig TOPAS fra første stund; skallet (i egen shadow-host) vises likevel.
            ucc.addUserScript(WKUserScript(
                source: """
                if (location.hostname === 'tog.personell.vy.no') {
                  window.__jobbView = '\(view)';
                  if (!/^\\/login/.test(location.pathname) && !sessionStorage.getItem('topas-skall-av')) {
                    var st = document.createElement('style'); st.id = 'jobb-skjul';
                    st.textContent = 'body{visibility:hidden!important}';
                    document.documentElement.appendChild(st);
                  }
                }
                """,
                injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))
        }
        // Telefonlisten legges klar før TOPAS-skallet starter.
        let tlf = Phonebook.load().joined(separator: "\n")
        let tlfJSON = (try? String(data: JSONEncoder().encode(tlf), encoding: .utf8)) ?? "\"\""
        ucc.addUserScript(WKUserScript(
            source: "if (location.hostname === 'tog.personell.vy.no') { window.__jobbTlf = \(tlfJSON); }",
            injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))

        let mine = (try? String(data: JSONSerialization.data(withJSONObject: UserDefaults.standard.stringArray(forKey: "mineTog") ?? []), encoding: .utf8)) ?? "[]"
        ucc.addUserScript(WKUserScript(
            source: "if (/sharepoint\\.com$/.test(location.hostname)) { window.__jobbMineTog = \(mine); }",
            injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))

        // TPO-innloggingen: merk feltene for brukernavn og passord, så iOS kjenner igjen skjemaet
        // og fyller ut begge feltene når du velger innloggingen fra nøkkelknappen over tastaturet.
        ucc.addUserScript(WKUserScript(
            source: """
            if (location.hostname === 'tpowebservice.nsb.no') {
              const merk = () => {
                const pw = document.querySelector('input[type=password]');
                if (!pw) return;
                pw.setAttribute('autocomplete', 'current-password');
                const form = pw.closest('form') || document;
                const u = [...form.querySelectorAll('input:not([type=password]):not([type=hidden]):not([type=checkbox])')][0];
                if (u) { u.setAttribute('autocomplete', 'username'); u.setAttribute('autocapitalize', 'none'); u.setAttribute('autocorrect', 'off'); }
              };
              new MutationObserver(merk).observe(document.documentElement, { childList: true, subtree: true });
              document.addEventListener('DOMContentLoaded', merk);
            }
            """,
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

    /// Meldinger fra TOPAS-skallet: bytt fane, eller vis et tog i Tog-fanen.
    func handle(_ body: Any) {
        guard let msg = body as? [String: Any] else { return }
        if let list = msg["next"] as? [[String: Any]] {
            trainsChanged(list.compactMap { d in
                guard let id = d["id"] as? String, let date = d["date"] as? String else { return nil }
                return NextTrain(id: id, date: date, start: d["start"] as? String ?? "", end: d["end"] as? String ?? "", oppmote: d["oppmote"] as? String ?? "", park: d["park"] as? Bool ?? false,
                                 fra: d["fra"] as? String ?? "", til: d["til"] as? String ?? "", dv: d["dv"] as? String ?? "")
            })
            return
        }
        if let d = msg["innlogging"] as? [String: Any], let host = d["host"] as? String { innlogging(host, d); return }
        if let kart = msg["kart"] as? String { showOnMap(kart); return }
        if let sted = msg["steder"] as? String { stederFokus = sted; return }
        if let d = msg["sporvalg"] as? [String: Any], let key = d["key"] as? String, let felt = d["felt"] as? String {
            sporvalg = SporValg(key: key, felt: felt, valg: d["valg"] as? [String] ?? [], valgt: d["valgt"] as? String ?? "", tittel: d["tittel"] as? String ?? "Velg spor", totrinn: d["totrinn"] as? Bool ?? false)
            return
        }
        if let d = msg["skjema"] as? [String: Any] {
            let req = SkjemaRequest(svar: d["svar"] as? String ?? "ja", tog: d["tog"] as? String ?? "", dato: d["dato"] as? String ?? "")
            if d["aapne"] as? Bool == true { skjema = req } else { sendSkjema(req) }
            return
        }
        if let r = msg["lokRefresh"] {
            let d = r as? [String: Any]
            refreshLok(manual: true, id: d?["id"] as? String, date: d?["date"] as? String)
            return
        }
        if let go = msg["go"] as? String, let target = Site.fromTopasView(go) {
            selected = target
        } else if let t = msg["train"] as? [String: Any],
                  let id = t["id"] as? String, let date = t["date"] as? String {
            selected = .tog
            if let v = views[.tog], !v.isLoading {
                showTrain(id: id, date: date, in: v)
            } else {
                pendingTrain = (id, date)
                _ = view(for: .tog)
            }
        }
    }

    private func showTrain(id: String, date: String, in v: WKWebView) {
        let js = "window.__jobbShowTrain && window.__jobbShowTrain(\(jsString(id)), \(jsString(date)))"
        v.evaluateJavaScript(js, in: nil, in: .page, completionHandler: nil)
    }

    private func jsString(_ s: String) -> String {
        (try? String(data: JSONEncoder().encode(s), encoding: .utf8)) ?? "\"\""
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

        // Du har selv navigert i FIDO/GTPS: ikke flytt deg tilbake til neste tog
        if action.navigationType == .linkActivated || action.navigationType == .formSubmitted, let here = site(of: webView) {
            if here == .fido { fidoUserNavigated = true }
            if here == .gtps { gtpsUserNavigated = true }
        }

        // Lenke til en annen jobbside: bytt til den fanen i stedet
        let isMain = action.targetFrame?.isMainFrame ?? true
        if isMain, action.navigationType == .linkActivated,
           let target = Site.owner(of: url), let here = site(of: webView), !target.sameSite(as: here) {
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
            if let target = Site.owner(of: url), let here = site(of: webView), !target.sameSite(as: here) { open(url, in: target) }
            else { webView.load(action.request) }
        }
        return nil
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        if let s = site(of: webView) { loading[s] = true }
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        webView.scrollView.refreshControl?.endRefreshing()
        guard let s = site(of: webView) else { return }
        loading[s] = false
        if s == .vognopptak {
            let u = webView.url
            let isPdf = u.map { $0.pathExtension.lowercased() == "pdf" || $0.absoluteString.lowercased().contains(".pdf") } ?? false
            if isPdf, u != spPdf { atcHidden = false }
            spPdf = isPdf ? u : nil
        }
        // TOPAS-skallet starter litt etter at siden er lastet: gi det lok-/vognopptaksinfo
        if s.topasView != nil {
            Task { @MainActor in
                for delay in [1.5, 5.0] {
                    try? await Task.sleep(for: .seconds(delay))
                    if !self.trainInfo.isEmpty { self.pushInfoToTopas() }
                    self.pushSteder()
                    self.pushFido()
                }
            }
        }
        if s == .vognopptak { pushMineTog() }
        if s == .fido {
            fillFIDOTrain()
            if let t = nextTrains.first { Task { try? await Task.sleep(for: .seconds(2)); await self.fetchFIDOStations(t) } }
        }
        if s == .tpo, isTPOLoggedIn(webView.url) {
            if tpoPending || (tpo?.hentetDato).map({ Date().timeIntervalSince($0) > 15 * 60 }) ?? true {
                tpoPending = true
                runTPOFetch(in: webView)
            }
        }
        if s == .vognopptak, phonebookPending, webView.url?.host?.lowercased() == "nsbas.sharepoint.com" {
            runPhonebookFetch(in: webView)
        }
        if s == .tog, let t = pendingTrain {
            pendingTrain = nil
            showTrain(id: t.id, date: t.date, in: webView)
        }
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

/// Holder svak referanse til WebStore, så meldingskanalen ikke holder den i live.
final class MessageProxy: NSObject, WKScriptMessageHandler {
    weak var store: WebStore?
    init(_ store: WebStore) { self.store = store }
    func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage) {
        let body = message.body
        Task { @MainActor in self.store?.handle(body) }
    }
}
