import Foundation

/// Været for én dag (felles for Almanakk, Brev og senere Hjem; flyttet hit 3.12.2026)
public struct DayWeather: Hashable, Sendable {
    public let symbol: String      // Yr sin symbolkode, f.eks. "partlycloudy_day"
    public let high: Double
    public let low: Double

    public init(symbol: String, high: Double, low: Double) {
        self.symbol = symbol
        self.high = high
        self.low = low
    }

    /// SF Symbol for Yr-symbolet
    public var icon: String {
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

    public var temperatureText: String { "\(Int(high.rounded()))° / \(Int(low.rounded()))°" }
}

/// Værvarsel fra Yr (Meteorologisk institutt, api.met.no), samlet per dag.
public enum Yr {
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

    /// - brukerAgent: Yr krever en User-Agent som sier hvem som spør, f.eks.
    ///   "Almanakk/0.2 (privat kalenderapp; kontakt via github.com/torsparhell)"
    /// - kalender: kalenderen appen bruker for å finne starten på dagen
    public static func hent(lat: Double, lon: Double, brukerAgent: String,
                            kalender cal: Calendar) async throws -> [Date: DayWeather] {
        // Yr krever maks fire desimaler
        let url = URL(string: String(format: "https://api.met.no/weatherapi/locationforecast/2.0/compact?lat=%.4f&lon=%.4f", lat, lon))!
        var request = URLRequest(url: url)
        request.setValue(brukerAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        let forecast = try JSONDecoder().decode(Forecast.self, from: data)

        let iso = ISO8601DateFormatter()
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
