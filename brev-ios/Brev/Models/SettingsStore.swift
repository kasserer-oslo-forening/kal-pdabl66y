import Foundation

enum SwipeAction: String, Codable, CaseIterable, Identifiable, Sendable {
    case none, archive, trash, toggleRead, flag, move, task, snooze
    var id: String { rawValue }
    var title: String {
        switch self {
        case .task: return "Lag gjøremål"
        case .snooze: return "Utsett"
        case .none: return "Ingen"
        case .archive: return "Arkiver"
        case .trash: return "Slett"
        case .toggleRead: return "Lest/ulest"
        case .flag: return "Fest"
        case .move: return "Flytt …"
        }
    }
}

enum AfterAction: String, Codable, CaseIterable, Identifiable, Sendable {
    case next, list
    var id: String { rawValue }
    var title: String { self == .next ? "Gå til neste e-post" : "Gå tilbake til lista" }
}

/// Brukerens valg: lest-merking, sveip, regler og filtre. Lagres på telefonen.
@MainActor
final class SettingsStore: ObservableObject {
    @Published var markReadOnOpen: Bool { didSet { save() } }
    @Published var afterAction: AfterAction { didSet { save() } }
    /// Sveip utfører handlingen med en gang, uten å vise knapper
    @Published var directSwipe: Bool { didSet { save() } }
    @Published var swipeLeftFirst: SwipeAction { didSet { save() } }
    @Published var swipeLeftSecond: SwipeAction { didSet { save() } }
    @Published var swipeRightFirst: SwipeAction { didSet { save() } }
    @Published var swipeRightSecond: SwipeAction { didSet { save() } }
    /// Foreslå kalenderhendelser fra e-post
    @Published var suggestEvents: Bool { didSet { save() } }
    /// Kalendere som er skjult i kalendervisningen (nøkkel: GCalendar.id)
    @Published var hiddenCalendars: Set<String> { didSet { save() } }
    /// Hendelser skjult med «Skjul» i slettedialogen (felles kalender, 3.12.2026)
    @Published var hiddenEvents: Set<String> { didSet { save() } }
    /// Kalenderen nye hendelser havner i som standard
    @Published var defaultCalendar: String? { didSet { save() } }
    /// Egne kalendersett, og hvilket som vises nå (nil = alle kalendere)
    @Published var calendarSets: [CalendarSet] { didSet { save() } }
    @Published var activeCalendarSet: UUID? { didSet { save() } }
    /// Utseende: "system", "light" eller "dark"
    @Published var appearance: String { didSet { save() } }
    /// Vær fra Yr
    @Published var showWeather: Bool { didSet { save() } }
    @Published var weatherPlace: WeatherPlace? { didSet { save() } }
    /// Varsler
    @Published var mailNotifications: [String: AccountNotify] { didSet { save() } }
    @Published var badgeUnread: Bool { didSet { save() } }
    @Published var eventAlerts: Bool { didSet { save() } }
    @Published var eventAlertMinutes: Int { didSet { save() } }
    /// Gjøremål: la Brev foreslå gjøremål automatisk fra ny e-post (Apple-modellen på telefonen)
    @Published var suggestTasks: Bool { didSet { save() } }
    /// Angre sending: hvor mange sekunder e-posten holdes igjen (0 = av)
    @Published var undoSendSeconds: Int { didSet { save() } }
    /// Fiken: adressen fakturaer videresendes til (NLF Oslo). Tom = «Send til Fiken» er av.
    @Published var fikenAddress: String { didSet { save() } }
    /// Arkiver/slett i én konto arkiverer samme e-post i innboksen til de andre (sparhell → Gmail). På som standard.
    @Published var mirrorArchive: Bool { didSet { save() } }
    /// Hvor søket står: i topplinjen, som knapp i søylen, eller begge (Tor 1.12.2026)
    @Published var searchPlacement: SearchPlacement { didSet { save() } }
    /// Én rad per samtale i lista (Tor 2.12.2026)
    @Published var groupThreads: Bool { didSet { save() } }
    var fikenOn: Bool { fikenAddress.contains("@") }

    func notify(for accountID: UUID) -> AccountNotify {
        mailNotifications[accountID.uuidString] ?? AccountNotify()
    }

    func setNotify(_ value: AccountNotify, for accountID: UUID) {
        mailNotifications[accountID.uuidString] = value
    }
    @Published var rules: [MailRule] {
        didSet {
            save()
            // Når reglene sist ble endret her, så RegelSynk vet om de skal lastes opp (Tor 2.12.2026)
            if rules != oldValue { UserDefaults.standard.set(Date(), forKey: "brev.reglerEndret") }
        }
    }
    @Published var filters: [SmartFilter] {
        didSet {
            save()
            if filters != oldValue { UserDefaults.standard.set(Date(), forKey: "brev.reglerEndret") }
        }
    }

    private struct Stored: Codable {
        var markReadOnOpen = false
        var afterAction = AfterAction.next
        var directSwipe: Bool? = nil   // valgfri, så eldre lagrede innstillinger fortsatt kan leses
        var swipeLeftFirst = SwipeAction.archive
        var swipeLeftSecond = SwipeAction.trash
        var swipeRightFirst = SwipeAction.toggleRead
        var swipeRightSecond = SwipeAction.flag
        var rules: [MailRule] = []
        var filters: [SmartFilter] = []
        // Valgfrie felt, så eldre lagrede innstillinger fortsatt kan leses
        var suggestEvents: Bool? = nil
        var hiddenCalendars: [String]? = nil
        var defaultCalendar: String? = nil
        var calendarSets: [CalendarSet]? = nil
        var activeCalendarSet: UUID? = nil
        var appearance: String? = nil
        var showWeather: Bool? = nil
        var weatherPlace: WeatherPlace? = nil
        var mailNotifications: [String: AccountNotify]? = nil
        var badgeUnread: Bool? = nil
        var eventAlerts: Bool? = nil
        var eventAlertMinutes: Int? = nil
        var suggestTasks: Bool? = nil
        var undoSendSeconds: Int? = nil
        var fikenAddress: String? = nil
        var mirrorArchive: Bool? = nil
        var searchPlacement: SearchPlacement? = nil
        var groupThreads: Bool? = nil
        var hiddenEvents: [String]? = nil
    }

    private let key = "brev.settings"
    private var loading = true

    init() {
        var s = Stored()
        if let data = UserDefaults.standard.data(forKey: key),
           let saved = try? JSONDecoder().decode(Stored.self, from: data) {
            s = saved
        }
        markReadOnOpen = s.markReadOnOpen
        afterAction = s.afterAction
        directSwipe = s.directSwipe ?? true
        swipeLeftFirst = s.swipeLeftFirst
        swipeLeftSecond = s.swipeLeftSecond
        swipeRightFirst = s.swipeRightFirst
        swipeRightSecond = s.swipeRightSecond
        rules = s.rules
        suggestEvents = s.suggestEvents ?? true
        hiddenCalendars = Set(s.hiddenCalendars ?? [])
        hiddenEvents = Set(s.hiddenEvents ?? [])
        defaultCalendar = s.defaultCalendar
        calendarSets = s.calendarSets ?? []
        activeCalendarSet = s.activeCalendarSet
        appearance = s.appearance ?? "system"
        showWeather = s.showWeather ?? true
        weatherPlace = s.weatherPlace
        mailNotifications = s.mailNotifications ?? [:]
        badgeUnread = s.badgeUnread ?? false
        eventAlerts = s.eventAlerts ?? false
        eventAlertMinutes = s.eventAlertMinutes ?? 10
        suggestTasks = s.suggestTasks ?? false
        undoSendSeconds = s.undoSendSeconds ?? 5
        fikenAddress = s.fikenAddress ?? ""
        mirrorArchive = s.mirrorArchive ?? true
        searchPlacement = s.searchPlacement ?? .title
        groupThreads = s.groupThreads ?? true
        filters = s.filters
        loading = false
    }

    func filter(_ id: UUID) -> SmartFilter? { filters.first { $0.id == id } }

    func upsert(_ rule: MailRule) {
        if let i = rules.firstIndex(where: { $0.id == rule.id }) { rules[i] = rule } else { rules.append(rule) }
    }

    func upsert(_ filter: SmartFilter) {
        if let i = filters.firstIndex(where: { $0.id == filter.id }) { filters[i] = filter } else { filters.append(filter) }
    }

    private func save() {
        guard !loading else { return }
        let s = Stored(markReadOnOpen: markReadOnOpen, afterAction: afterAction,
                       directSwipe: directSwipe,
                       swipeLeftFirst: swipeLeftFirst, swipeLeftSecond: swipeLeftSecond,
                       swipeRightFirst: swipeRightFirst, swipeRightSecond: swipeRightSecond,
                       rules: rules, filters: filters,
                       suggestEvents: suggestEvents, hiddenCalendars: Array(hiddenCalendars),
                       defaultCalendar: defaultCalendar,
                       calendarSets: calendarSets, activeCalendarSet: activeCalendarSet,
                       appearance: appearance, showWeather: showWeather, weatherPlace: weatherPlace,
                       mailNotifications: mailNotifications, badgeUnread: badgeUnread,
                       eventAlerts: eventAlerts, eventAlertMinutes: eventAlertMinutes,
                       suggestTasks: suggestTasks, undoSendSeconds: undoSendSeconds,
                       fikenAddress: fikenAddress, mirrorArchive: mirrorArchive,
                       searchPlacement: searchPlacement, groupThreads: groupThreads,
                       hiddenEvents: Array(hiddenEvents))
        if let data = try? JSONEncoder().encode(s) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}


/// Varselinnstillinger for én e-postkonto
struct AccountNotify: Codable, Hashable, Sendable {
    var enabled = false
    var sound = true
    var showPreview = true
}

/// Fast sted for været (nil = nåværende posisjon)
struct WeatherPlace: Codable, Hashable, Sendable {
    var name: String
    var latitude: Double
    var longitude: Double
}


enum SearchPlacement: String, Codable, CaseIterable, Identifiable {
    case title, button, both
    var id: String { rawValue }
    var label: String {
        switch self {
        case .title: "I topplinjen"
        case .button: "Knapp i menyen"
        case .both: "Begge deler"
        }
    }
    var showsField: Bool { self != .button }
    var showsButton: Bool { self != .title }
}
