import Foundation
import CoreLocation

/// Været for én dag
struct DayWeather: Hashable, Sendable {
    let symbol: String      // Yr sin symbolkode, f.eks. "partlycloudy_day"
    let high: Double
    let low: Double

    /// SF Symbol for Yr-symbolet
    var icon: String {
        let s = symbol
        let night = s.hasSuffix("_night")
        if s.contains("thunder") { return "cloud.bolt.rain.fill" }
        if s.contains("snow") { return s.contains("showers") ? "cloud.sun.snow.fill" : "cloud.snow.fill" }
        if s.contains("sleet") { return "cloud.sleet.fill" }
        if s.contains("heavyrain") { return "cloud.heavyrain.fill" }
        if s.contains("rainshowers") { return night ? "cloud.moon.rain.fill" : "cloud.sun.rain.fill" }
        if s.contains("lightrain") { return "cloud.drizzle.fill" }
        if s.contains("rain") { return "cloud.rain.fill" }
        if s.contains("fog") { return "cloud.fog.fill" }
        if s.hasPrefix("cloudy") { return "cloud.fill" }
        if s.hasPrefix("partlycloudy") { return night ? "cloud.moon.fill" : "cloud.sun.fill" }
        if s.hasPrefix("fair") { return night ? "moon.fill" : "sun.max.fill" }
        if s.hasPrefix("clearsky") { return night ? "moon.stars.fill" : "sun.max.fill" }
        return "cloud.fill"
    }

    var temperatureText: String { "\(Int(high.rounded()))° / \(Int(low.rounded()))°" }
}

/// Henter værvarsel fra Yr (Meteorologisk institutt, api.met.no) for posisjonen din eller et valgt sted.
@MainActor
final class WeatherStore: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published private(set) var days: [Date: DayWeather] = [:]
    @Published private(set) var placeName: String?
    @Published var error: String?

    let settings: SettingsStore
    private let manager = CLLocationManager()
    private var locationContinuation: CheckedContinuation<CLLocation?, Never>?
    private var lastFetch: Date?
    private var lastCoordinate: (Double, Double)?

    init(settings: SettingsStore) {
        self.settings = settings
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    func weather(on day: Date) -> DayWeather? {
        guard settings.showWeather else { return nil }
        return days[CalendarMath.cal.startOfDay(for: day)]
    }

    /// Henter på nytt hvis det er mer enn en time siden, eller stedet er endret
    func refreshIfNeeded(force: Bool = false) async {
        guard settings.showWeather else { return }
        guard let coordinate = await coordinate() else { return }
        let same = lastCoordinate.map { abs($0.0 - coordinate.0) < 0.01 && abs($0.1 - coordinate.1) < 0.01 } ?? false
        if !force, same, let lastFetch, Date().timeIntervalSince(lastFetch) < 3600 { return }
        do {
            days = try await Self.fetch(lat: coordinate.0, lon: coordinate.1)
            WidgetBridge.shared.weather = days
            WidgetBridge.shared.scheduleWrite()
            lastFetch = Date()
            lastCoordinate = coordinate
            error = nil
        } catch {
            self.error = "Fikk ikke hentet været fra Yr."
        }
    }

    // MARK: Sted

    private func coordinate() async -> (Double, Double)? {
        if let place = settings.weatherPlace {
            placeName = place.name
            return (place.latitude, place.longitude)
        }
        guard let location = await currentLocation() else {
            error = "Gi Almanakk tilgang til posisjon, eller velg et sted under Innstillinger → Vær."
            return nil
        }
        if let mark = try? await CLGeocoder().reverseGeocodeLocation(location).first {
            placeName = mark.locality ?? mark.name
        }
        return (location.coordinate.latitude, location.coordinate.longitude)
    }

    private func currentLocation() async -> CLLocation? {
        switch manager.authorizationStatus {
        case .denied, .restricted:
            return nil
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        default:
            break
        }
        if let recent = manager.location, recent.timestamp.timeIntervalSinceNow > -3600 { return recent }
        return await withCheckedContinuation { continuation in
            locationContinuation = continuation
            manager.requestLocation()
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let location = locations.last
        Task { @MainActor in
            self.locationContinuation?.resume(returning: location)
            self.locationContinuation = nil
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in
            self.locationContinuation?.resume(returning: nil)
            self.locationContinuation = nil
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            #if os(iOS)
            let tillatt = status == .authorizedWhenInUse || status == .authorizedAlways
            #else
            let tillatt = status == .authorizedAlways   // macOS har bare «alltid»
            #endif
            if tillatt, self.locationContinuation != nil {
                self.manager.requestLocation()
            } else if status == .denied {
                self.locationContinuation?.resume(returning: nil)
                self.locationContinuation = nil
            }
        }
    }

    /// Søk etter et sted (for «Endre sted»)
    static func search(_ text: String) async -> [WeatherPlace] {
        guard let marks = try? await CLGeocoder().geocodeAddressString(text) else { return [] }
        return marks.compactMap { mark in
            guard let loc = mark.location else { return nil }
            let name = [mark.locality ?? mark.name, mark.administrativeArea].compactMap { $0 }.joined(separator: ", ")
            return WeatherPlace(name: name.isEmpty ? text : name,
                                latitude: loc.coordinate.latitude, longitude: loc.coordinate.longitude)
        }
    }

    // MARK: Yr

    private struct Forecast: Decodable {
        let properties: Properties
        struct Properties: Decodable { let timeseries: [Entry] }
        struct Entry: Decodable {
            let time: String
            let data: DataPoint
        }
        struct DataPoint: Decodable {
            let instant: Instant
            let next_6_hours: Period?
            let next_1_hours: Period?
        }
        struct Instant: Decodable { let details: Details }
        struct Details: Decodable { let air_temperature: Double? }
        struct Period: Decodable { let summary: Summary? }
        struct Summary: Decodable { let symbol_code: String? }
    }

    private static func fetch(lat: Double, lon: Double) async throws -> [Date: DayWeather] {
        // Yr krever maks fire desimaler og en User-Agent som sier hvem som spør
        let url = URL(string: String(format: "https://api.met.no/weatherapi/locationforecast/2.0/compact?lat=%.4f&lon=%.4f", lat, lon))!
        var request = URLRequest(url: url)
        request.setValue("Almanakk/0.2 (privat kalenderapp; kontakt via github.com/torsparhell)",
                         forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        let forecast = try JSONDecoder().decode(Forecast.self, from: data)

        let iso = ISO8601DateFormatter()
        let cal = CalendarMath.cal
        var temps: [Date: [Double]] = [:]
        var symbols: [Date: (distance: Double, symbol: String)] = [:]
        for entry in forecast.properties.timeseries {
            guard let time = iso.date(from: entry.time) else { continue }
            let day = cal.startOfDay(for: time)
            if let t = entry.data.instant.details.air_temperature { temps[day, default: []].append(t) }
            // Symbolet for dagen: perioden nærmest kl. 12
            if let symbol = entry.data.next_6_hours?.summary?.symbol_code ?? entry.data.next_1_hours?.summary?.symbol_code {
                let noon = cal.date(bySettingHour: 12, minute: 0, second: 0, of: day) ?? day
                let distance = abs(time.addingTimeInterval(3 * 3600).timeIntervalSince(noon))
                if symbols[day].map({ distance < $0.distance }) ?? true {
                    symbols[day] = (distance, symbol)
                }
            }
        }
        var result: [Date: DayWeather] = [:]
        for (day, list) in temps {
            guard let symbol = symbols[day]?.symbol, let high = list.max(), let low = list.min() else { continue }
            result[day] = DayWeather(symbol: symbol, high: high, low: low)
        }
        return result
    }
}
