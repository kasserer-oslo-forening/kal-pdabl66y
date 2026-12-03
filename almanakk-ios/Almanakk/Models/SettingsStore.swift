import Foundation

/// Innstillingene i Almanakk. Lagres på telefonen.
@MainActor
final class SettingsStore: ObservableObject {
    /// Kalendere som er skjult (nøkkel: GCalendar.id)
    @Published var hiddenCalendars: Set<String> { didSet { save() } }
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
    /// Varsler før hendelser
    @Published var eventAlerts: Bool { didSet { save() } }
    @Published var eventAlertMinutes: Int { didSet { save() } }
    /// Antall uker som vises på skjermen (styrer høyden på dagsrutene)
    @Published var visibleWeeks: Int { didSet { save() } }
    /// Skjul bursdager i kalenderen
    @Published var hideBirthdays: Bool { didSet { save() } }
    /// Hendelser Tor har skjult med «Skjul» i slettedialogen (Googles eventID, eller seriens id) – 3.12.2026
    @Published var hiddenEvents: Set<String> { didSet { save() } }

    private struct Stored: Codable {
        var hiddenCalendars: [String]? = nil
        var defaultCalendar: String? = nil
        var calendarSets: [CalendarSet]? = nil
        var activeCalendarSet: UUID? = nil
        var appearance: String? = nil
        var showWeather: Bool? = nil
        var weatherPlace: WeatherPlace? = nil
        var eventAlerts: Bool? = nil
        var eventAlertMinutes: Int? = nil
        var weeksOnScreen: Int? = nil
        var hideBirthdays: Bool? = nil
        var hiddenEvents: [String]? = nil
    }

    private let key = "almanakk.settings"
    private var loading = true

    init() {
        var s = Stored()
        if let data = UserDefaults.standard.data(forKey: key),
           let saved = try? JSONDecoder().decode(Stored.self, from: data) {
            s = saved
        }
        hiddenCalendars = Set(s.hiddenCalendars ?? [])
        defaultCalendar = s.defaultCalendar
        calendarSets = s.calendarSets ?? []
        activeCalendarSet = s.activeCalendarSet
        appearance = s.appearance ?? "system"
        showWeather = s.showWeather ?? true
        weatherPlace = s.weatherPlace
        eventAlerts = s.eventAlerts ?? false
        eventAlertMinutes = s.eventAlertMinutes ?? 10
        visibleWeeks = s.weeksOnScreen ?? 5
        hideBirthdays = s.hideBirthdays ?? false
        hiddenEvents = Set(s.hiddenEvents ?? [])
        loading = false
    }

    private func save() {
        guard !loading else { return }
        let s = Stored(hiddenCalendars: Array(hiddenCalendars), defaultCalendar: defaultCalendar,
                       calendarSets: calendarSets, activeCalendarSet: activeCalendarSet,
                       appearance: appearance, showWeather: showWeather, weatherPlace: weatherPlace,
                       eventAlerts: eventAlerts, eventAlertMinutes: eventAlertMinutes,
                       weeksOnScreen: visibleWeeks, hideBirthdays: hideBirthdays,
                       hiddenEvents: Array(hiddenEvents))
        if let data = try? JSONEncoder().encode(s) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}

/// Fast sted for været (nil = nåværende posisjon)
struct WeatherPlace: Codable, Hashable, Sendable {
    var name: String
    var latitude: Double
    var longitude: Double
}
