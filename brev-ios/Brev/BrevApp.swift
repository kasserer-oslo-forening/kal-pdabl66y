import SwiftUI
import WidgetKit

@main
struct BrevApp: App {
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
        Krasjrapport.start(app: "brev")
        let store = AccountStore()
        let prefs = SettingsStore()
        _accounts = StateObject(wrappedValue: store)
        _settings = StateObject(wrappedValue: prefs)
        let mailStore = MailStore(accounts: store, settings: prefs)
        _mail = StateObject(wrappedValue: mailStore)
        _calendar = StateObject(wrappedValue: CalendarStore(accounts: store, settings: prefs))
        _tasks = StateObject(wrappedValue: TaskStore(settings: prefs))
        _weather = StateObject(wrappedValue: WeatherStore(settings: prefs))
        // Gjør Brev til mottaker av varseltrykk, og gir varselhandlingene (arkiver/svar) tilgang til kontoene
        NotificationManager.shared.configure(accounts: store, mail: mailStore)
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
                .tint(Theme.accent)
                .preferredColorScheme(colorScheme)
                .background(Theme.background.ignoresSafeArea())
                .fontDesign((Theme.FontStyle(rawValue: fontStyle) ?? .spark).design)
                .id(darkStyle)   // tegner på nytt med den valgte mørke bakgrunnen
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                NotificationManager.shared.scheduleBackgroundRefresh()
                // Send det som står i angre-fasen og utfør køen før iOS fryser appen
                mail.finishBeforeSuspend()
                Task { await mail.dropConnections() }
            }
            if phase == .active { accounts.syncFromCloud() }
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
    static let gruppe = "group.no.sparhell.brev"
    static let nokkel = "widget"
    /// Lagres som fil i app-gruppa med filbeskyttelse og utenfor iCloud-sikkerhetskopien, som resten av appens data.
    static var fil: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: gruppe)?.appendingPathComponent("widget.json")
    }
    static func skriv(_ data: Data) {
        guard var f = fil else { return }
        try? data.write(to: f, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        var v = URLResourceValues(); v.isExcludedFromBackup = true
        try? f.setResourceValues(v)
    }
    static func les() -> BrevWidgetData {
        guard let f = fil, let d = try? Data(contentsOf: f),
              let v = try? JSONDecoder().decode(BrevWidgetData.self, from: d) else { return BrevWidgetData() }
        return v
    }
}
