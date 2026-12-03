import SwiftUI

/// Almanakk for Mac (Tor 2.12.2026). Deler kalender-, konto-, vær- og synkkoden med iPhone-appen
/// (`almanakk-ios/Almanakk/Models` og `Services`), mens skjermene er egne Mac-skjermer.
@main
struct AlmanakkMacApp: App {
    @StateObject private var accounts: AccountStore
    @StateObject private var settings: SettingsStore
    @StateObject private var calendar: CalendarStore
    @StateObject private var weather: WeatherStore
    @StateObject private var ui = MacUI.shared

    init() {
        Krasjrapport.start(app: "almanakk")
        let store = AccountStore()
        let prefs = SettingsStore()
        _accounts = StateObject(wrappedValue: store)
        _settings = StateObject(wrappedValue: prefs)
        _calendar = StateObject(wrappedValue: CalendarStore(accounts: store, settings: prefs))
        _weather = StateObject(wrappedValue: WeatherStore(settings: prefs))
        _ = NotificationManager.shared
        AlmanakkSynk.shared.start(settings: prefs, accounts: store)
    }

    var body: some Scene {
        Window("Almanakk", id: "main") {
            MainView()
                .modifier(Miljø(accounts: accounts, settings: settings, calendar: calendar, weather: weather))
                .frame(minWidth: 860, minHeight: 560)
        }
        .defaultSize(width: 1280, height: 820)
        .commands { AlmanakkCommands(ui: ui, calendar: calendar) }

        Settings {
            MacSettingsView()
                .modifier(Miljø(accounts: accounts, settings: settings, calendar: calendar, weather: weather))
        }

        // Kalender i menylinjen, som Fantastical sitt minivindu
        MenuBarExtra {
            MenuBarView()
                .modifier(Miljø(accounts: accounts, settings: settings, calendar: calendar, weather: weather))
        } label: {
            Image(systemName: "calendar")
        }
        .menuBarExtraStyle(.window)
    }
}

/// Felles miljø for alle vinduene
struct Miljø: ViewModifier {
    let accounts: AccountStore
    let settings: SettingsStore
    let calendar: CalendarStore
    let weather: WeatherStore

    func body(content: Content) -> some View {
        content
            .environmentObject(accounts)
            .environmentObject(settings)
            .environmentObject(calendar)
            .environmentObject(weather)
            .tint(Theme.accent)
            .preferredColorScheme(settings.appearance == "light" ? .light : settings.appearance == "dark" ? .dark : nil)
    }
}

/// Visningene i hovedvinduet
enum Visning: String, CaseIterable, Identifiable {
    case dag, uke, maaned
    var id: String { rawValue }
    var tittel: String {
        switch self {
        case .dag: return "Dag"
        case .uke: return "Uke"
        case .maaned: return "Måned"
        }
    }
}

/// En hendelse som er dratt til en ny dag eller tid og venter på svar (deltakere)
struct Flytting: Identifiable {
    let id = UUID()
    let event: CalEvent
    let start: Date
    let end: Date
}

/// Tilstanden i hovedvinduet (delt med menylinja, så hurtigtastene virker)
@MainActor
final class MacUI: ObservableObject {
    static let shared = MacUI()

    @Published var visning: Visning {
        didSet {
            UserDefaults.standard.set(visning.rawValue, forKey: "almanakk.mac.visning")
            valgtForslag = nil
        }
    }
    /// Møteforslaget som vises i midten (nil = kalenderen)
    @Published var valgtForslag: UUID?
    @Published var nyttForslag = false
    /// Dagen som er valgt (styrer hvilken uke/måned som vises og dagslista i panelet)
    @Published var dato = CalendarMath.cal.startOfDay(for: Date())
    @Published var valgtHendelse: String?
    /// Måneden som fyller mest av månedsvisningen mens du ruller (tittelen følger den)
    @Published var synligMåned: Date?
    @Published var skjema: EventDraft?
    /// Hendelsen som dupliseres til andre dager (arket med kalenderen)
    @Published var dupliser: CalEvent?
    /// Kalenderen skjemaet skal starte med (fra «/jobb» i hurtigvinduet)
    @Published var skjemaKalender: String?
    @Published var hurtig = false
    @Published var søk = ""
    @Published var søkAktiv = false
    @Published var visPanel = true
    @Published var slettValgt = false
    @Published var flytting: Flytting?
    /// Innloggingsark for synk (vises ved oppstart når innloggingen mangler, og fra linja nederst i sidemenyen)
    @Published var visSynkInnlogging = false

    private init() {
        visning = Visning(rawValue: UserDefaults.standard.string(forKey: "almanakk.mac.visning") ?? "") ?? .maaned
    }

    func iDag() {
        dato = CalendarMath.cal.startOfDay(for: Date())
        valgtForslag = nil
    }

    func bla(_ retning: Int) {
        valgtForslag = nil
        switch visning {
        case .dag: dato = CalendarMath.add(.day, retning, to: dato)
        case .uke: dato = CalendarMath.add(.day, 7 * retning, to: dato)
        case .maaned:
            // Har du rullet til en annen måned, blar pilene fra den du ser
            if let s = synligMåned, !CalendarMath.sameMonth(s, dato) {
                dato = CalendarMath.add(.month, retning, to: s)
            } else {
                dato = CalendarMath.add(.month, retning, to: dato)
            }
        }
    }

    func velg(_ e: CalEvent) {
        valgtHendelse = e.id
        visPanel = true
    }

    func nyHendelse(_ dag: Date? = nil, time: Int? = nil) {
        let d = dag ?? dato
        if let time {
            let start = CalendarMath.cal.date(bySettingHour: time, minute: 0, second: 0, of: d) ?? d
            skjema = EventDraft(start: start, end: start.addingTimeInterval(3600))
        } else {
            skjema = EventDraft.at(d)
        }
    }

    var tittel: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "nb_NO")
        switch visning {
        case .dag:
            f.dateFormat = "EEEE d. MMMM yyyy"
            return f.string(from: dato).capitalizedFirst
        case .uke:
            let man = CalendarMath.monday(of: dato)
            let søn = CalendarMath.add(.day, 6, to: man)
            f.dateFormat = CalendarMath.sameMonth(man, søn) ? "MMMM yyyy" : "MMM"
            let måned = CalendarMath.sameMonth(man, søn)
                ? f.string(from: man)
                : f.string(from: man) + "–" + { f.dateFormat = "MMM yyyy"; return f.string(from: søn) }()
            return "Uke \(CalendarMath.weekNumber(dato)) · " + måned
        case .maaned:
            f.dateFormat = "LLLL yyyy"
            return f.string(from: synligMåned ?? dato).capitalizedFirst
        }
    }
}

/// Menylinja med hurtigtaster
struct AlmanakkCommands: Commands {
    @ObservedObject var ui: MacUI
    @ObservedObject var calendar: CalendarStore

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Ny hendelse …") { ui.hurtig = true }
                .keyboardShortcut("n")
            Button("Ny hendelse med skjema …") { ui.nyHendelse() }
                .keyboardShortcut("n", modifiers: [.command, .shift])
            Button("Nytt møteforslag …") { ui.nyttForslag = true }
                .keyboardShortcut("n", modifiers: [.command, .option])
        }
        CommandGroup(after: .textEditing) {
            Button("Søk") { ui.søkAktiv = true }
                .keyboardShortcut("f")
        }
        CommandMenu("Hendelse") {
            Button("Rediger") {
                if let id = ui.valgtHendelse, let e = calendar.event(id) { ui.skjema = EventDraft.editing(e) }
            }
            .keyboardShortcut("e")
            .disabled(ui.valgtHendelse == nil)
            Button("Slett …") { ui.slettValgt = true }
                .keyboardShortcut(.delete, modifiers: [.command])
                .disabled(ui.valgtHendelse == nil)
        }
        CommandGroup(before: .sidebar) {
            Button("Dag") { ui.visning = .dag }
                .keyboardShortcut("1")
            Button("Uke") { ui.visning = .uke }
                .keyboardShortcut("2")
            Button("Måned") { ui.visning = .maaned }
                .keyboardShortcut("3")
            Divider()
            Button("I dag") { ui.iDag() }
                .keyboardShortcut("t")
            Button("Forrige") { ui.bla(-1) }
                .keyboardShortcut(.leftArrow, modifiers: [.command])
            Button("Neste") { ui.bla(1) }
                .keyboardShortcut(.rightArrow, modifiers: [.command])
            Divider()
            Button("Vis/skjul hendelsespanelet") { ui.visPanel.toggle() }
                .keyboardShortcut("i", modifiers: [.command, .option])
            Button("Oppdater") {
                Task {
                    await calendar.reload(around: ui.dato)
                    await AlmanakkSynk.shared.synk()
                }
            }
            .keyboardShortcut("r")
            Divider()
        }
    }
}

/// Mac har ingen widgets ennå; kalenderkoden kaller denne når data endres.
@MainActor
final class WidgetBridge {
    static let shared = WidgetBridge()
    weak var calendar: CalendarStore?
    var weather: [Date: DayWeather] = [:]
    func scheduleWrite() {}
}

/// Legge til en Google-konto (velkomstskjermen og Innstillinger)
enum GoogleAccounts {
    /// Returnerer en feilmelding, eller nil når det gikk bra (eller ble avbrutt).
    @MainActor
    static func add(accounts: AccountStore, calendar: CalendarStore) async -> String? {
        do {
            let result = try await GoogleAuth.signIn(hint: nil)
            var account = accounts.accounts.first { $0.email.lowercased() == result.email.lowercased() }
                ?? Account(displayName: "", label: result.email, email: result.email, username: result.email,
                           imapHost: "", smtpHost: "", kind: .gmail,
                           colorIndex: accounts.accounts.count)
            account.kind = .gmail
            Keychain.setPassword(result.refreshToken, for: account.id)
            await GoogleAuth.shared.remember(result, for: account.id)
            accounts.upsert(account)
            await calendar.reload(around: Date())
            // Kontoen kan gjøre at sett fra iPhone nå kan oversettes
            await AlmanakkSynk.shared.hentFraServer()
            return nil
        } catch GoogleAuthError.cancelled {
            return nil
        } catch {
            return ErrorText.describe(error)
        }
    }
}
