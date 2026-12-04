import SwiftUI
import Security
import WidgetKit
import WebKit
import SwiftMail

@main
struct BrevApp: App {
    @UIApplicationDelegateAdaptor(BrevAppDelegate.self) private var appDelegate
    @StateObject private var accounts: AccountStore
    @StateObject private var settings: SettingsStore
    @StateObject private var mail: MailStore
    @StateObject private var calendar: CalendarStore
    @StateObject private var tasks: TaskStore
    @StateObject private var weather: WeatherStore
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(Theme.darkStyleKey) private var darkStyle = Theme.DarkStyle.spark.rawValue
    @AppStorage(Theme.fontStyleKey) private var fontStyle = Theme.FontStyle.spark.rawValue

    init() {
        BrevFelles.start()
        let store = AccountStore()
        let prefs = SettingsStore()
        _accounts = StateObject(wrappedValue: store)
        _settings = StateObject(wrappedValue: prefs)
        let mailStore = MailStore(accounts: store, settings: prefs)
        _mail = StateObject(wrappedValue: mailStore)
        let kalender = CalendarStore(accounts: store, settings: prefs)
        _calendar = StateObject(wrappedValue: kalender)
        // Forslag fra e-post sjekkes mot kalenderen før de vises (Tor 3.12.2026)
        HendelseAI.kalender = { [weak kalender] in kalender?.utdrag() ?? [] }
        EventDetector.finnesIKalender = { [weak kalender] s in await kalender?.finnes(s) }
        let gjoremal = TaskStore(settings: prefs)
        _tasks = StateObject(wrappedValue: gjoremal)
        // Poeng i Brev, i samme system som Gjøreliste (Tor 3.12.2026)
        PoengStore.shared.tasks = gjoremal
        NesteGjoremalStore.shared.tasks = gjoremal
        _weather = StateObject(wrappedValue: WeatherStore(settings: prefs))
        // Gjør Brev til mottaker av varseltrykk, og gir varselhandlingene (arkiver/svar) tilgang til kontoene
        NotificationManager.shared.configure(accounts: store, mail: mailStore)
        Self.ryddFikenSkall()
    }

    /// Fiken-skallet er tatt bort (Tor 2.12.2026: videresending eller API i stedet for autoutfylling).
    /// Slett innloggingene det lagret i nøkkelringen og økten fra Fiken og Aritma, én gang.
    private static func ryddFikenSkall() {
        let nøkkel = "brev.fikenSkallRyddet"
        guard !UserDefaults.standard.bool(forKey: nøkkel) else { return }
        Keychain.delete("skall.fiken")
        Keychain.delete("skall.aritma")
        Task { @MainActor in
            let lager = WKWebsiteDataStore.default()
            let typer = WKWebsiteDataStore.allWebsiteDataTypes()
            let poster = await lager.dataRecords(ofTypes: typer)
            let fiken = poster.filter { $0.displayName.contains("fiken") || $0.displayName.contains("aritma") }
            await lager.removeData(ofTypes: typer, for: fiken)
            UserDefaults.standard.set(true, forKey: nøkkel)
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(accounts)
                .environmentObject(settings)
                .environmentObject(mail)
                .environmentObject(calendar)
                .environmentObject(tasks)
                .environmentObject(weather)
                // Brevs tillegg i de felles kalenderskjermene: kontakter fra e-posten, og forslaget fjernes når hendelsen er lagt inn
                .environment(\.kalenderTillegg, KalenderTillegg(
                    kontakter: { [mail] tekst in
                        var sett = Set<String>()
                        return mail.items.compactMap { item -> (navn: String, adresse: String)? in
                            let adresse = item.senderAddress.lowercased()
                            guard adresse.contains(tekst) || item.senderName.lowercased().contains(tekst),
                                  sett.insert(adresse).inserted else { return nil }
                            return (navn: item.senderName, adresse: item.senderAddress)
                        }.prefix(4).map { $0 }
                    },
                    lagret: { [mail] draft in
                        if let kilde = draft.sourceItemID { mail.dismissSuggestion(kilde) }
                    }))
                .tint(Theme.accent)
                .preferredColorScheme(colorScheme)
                .background(Theme.background.ignoresSafeArea())
                .fontDesign((Theme.FontStyle(rawValue: fontStyle) ?? .spark).design)
                .id(darkStyle)   // tegner på nytt med den valgte mørke bakgrunnen
                // «Del til Brev» fra andre apper: brev://del?id=… (Tor 2.12.2026)
                .onOpenURL { url in
                    guard url.scheme == "brev", url.host() == "del",
                          let id = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "id" })?.value,
                          let pakke = DelPakke.hent(id) else { return }
                    var c = ComposeContext.new(accountID: mail.defaultAccountID)
                    c.body = (pakke.tekst + pakke.lenker).joined(separator: "\n\n")
                    c.attachments = pakke.filer.map { Attachment(filename: $0.navn, mimeType: $0.mime, data: $0.data) }
                    if pakke.filer.count == 1, let f = pakke.filer.first { c.subject = f.navn }
                    mail.reopenCompose = c
                }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                NotificationManager.shared.scheduleBackgroundRefresh()
                // Send det som står i angre-fasen og utfør køen før iOS fryser appen
                mail.finishBeforeSuspend()
                Task { await mail.dropConnections() }
            }
            if phase == .active {
                accounts.syncFromCloud()
                Task { await EktePush.shared.oppstart(accounts: accounts, settings: settings) }
            }
            if phase == .active, !mail.outbox.isEmpty || !mail.pendingActions.isEmpty {
                Task { await mail.flushOutbox() }
            }
        }
        .backgroundTask(.appRefresh(NotificationManager.refreshTaskID)) {
            await NotificationManager.shared.checkForNewMail(accounts: accounts, settings: settings)
        }
    }

    private var colorScheme: ColorScheme? {
        switch settings.appearance {
        case "light": return .light
        case "dark": return .dark
        default: return nil
        }
    }
}

struct RootView: View {
    @EnvironmentObject var accounts: AccountStore
    @EnvironmentObject var mail: MailStore
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var calendar: CalendarStore
    @EnvironmentObject var tasks: TaskStore
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if accounts.accounts.isEmpty {
                WelcomeView()
            } else {
                InboxView()
            }
        }

        .onChange(of: scenePhase) { _, phase in
            if phase == .active, !accounts.accounts.isEmpty {
                Task { await refreshAll() }
            }
        }
        .task {
            await NotificationManager.shared.refreshStatus()
            if settings.eventAlerts { await calendar.ensureLoaded(around: Date()) }
        }
    }

    private func refreshAll() async {
        await mail.refresh()
        await tasks.refresh(for: mail.items)
        await tasks.autoSuggest(items: mail.items, accounts: accounts) { mail.cachedText(for: $0) }
        NotificationManager.shared.updateBadge(unread: mail.items.filter { !$0.isSeen }.count,
                                               enabled: settings.badgeUnread)
        publiserWidget()
    }

    /// Uleste i innboksen, og de nyeste fra ekte personer (ikke nyhetsbrev og «noreply»), til widgeten.
    private func publiserWidget() {
        let uleste = mail.items.filter { !$0.isSeen && $0.folder == "INBOX" }
        let maskin = ["noreply", "no-reply", "donotreply", "do-not-reply", "nyhetsbrev", "newsletter", "mailer", "notification",
                      "varsel", "info@", "post@", "kundeservice", "bounce", "support@"]
        let personer = uleste.filter { m in
            let a = m.senderAddress.lowercased()
            return !a.isEmpty && !maskin.contains { a.contains($0) }
        }.sorted { $0.date > $1.date }
        let d = BrevWidgetData(uleste: uleste.count,
                               fraPersoner: personer.prefix(4).map { BrevWidgetPost(fra: $0.senderName, emne: $0.subject, dato: $0.date) })
        guard d != BrevWidgetData.les(), let data = try? JSONEncoder().encode(d) else { return }
        BrevWidgetData.skriv(data)
        WidgetCenter.shared.reloadAllTimelines()
    }
}

// MARK: - Felles med widgeten (samme definisjon ligger i BrevWidgets/BrevWidgets.swift og Brev/BrevApp.swift – hold dem like)

struct BrevWidgetPost: Codable, Equatable {
    var fra: String
    var emne: String
    var dato: Date
}

struct BrevWidgetData: Codable, Equatable {
    var uleste: Int = 0
    var fraPersoner: [BrevWidgetPost] = []
    /// Lagres i en egen delt nøkkelring-gruppe (bare denne enheten), ikke i en app-gruppe:
    /// appen signeres i skyen ved opplasting, og det tåler ikke app-grupper (1.12.2026).
    static let gruppe = "58JTXHRBED.no.sparhell.brev.widget"
    private static var sok: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "no.sparhell.brev.widget",
         kSecAttrAccount as String: "widget", kSecAttrAccessGroup as String: gruppe]
    }
    static func lesData() -> Data? {
        var q = sok; q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        var r: AnyObject?
        return SecItemCopyMatching(q as CFDictionary, &r) == errSecSuccess ? r as? Data : nil
    }
    static func skriv(_ d: Data) {
        let st = SecItemUpdate(sok as CFDictionary, [kSecValueData as String: d] as CFDictionary)
        if st == errSecItemNotFound {
            var q = sok; q[kSecValueData as String] = d; q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            SecItemAdd(q as CFDictionary, nil)
        }
    }
    static func les() -> BrevWidgetData {
        guard let d = lesData(),
              let v = try? JSONDecoder().decode(BrevWidgetData.self, from: d) else { return BrevWidgetData() }
        return v
    }
}
