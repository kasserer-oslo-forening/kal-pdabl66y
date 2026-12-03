import Foundation
import CoreLocation
import Felles

// DayWeather og selve hentingen fra Yr ligger i Felles (felles/Sources/Felles/Yr.swift)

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
            days = try await Yr.hent(lat: coordinate.0, lon: coordinate.1,
                                    brukerAgent: "Almanakk/0.2 (privat kalenderapp; kontakt via github.com/torsparhell)",
                                    kalender: CalendarMath.cal)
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
}
