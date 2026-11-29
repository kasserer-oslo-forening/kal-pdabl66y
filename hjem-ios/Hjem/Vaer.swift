import Foundation
import CoreLocation

/// Værvarsel fra MET Norway (api.met.no), samme kilde som yr.
struct Vaer: Codable {
    var hentet: Date
    var lat: Double
    var lon: Double
    var timer: [Time]

    struct Time: Codable, Identifiable {
        var tid: Date
        var temp: Double
        var vind: Double
        var symbol: String?
        var nedbor: Double?
        var id: Date { tid }
    }
}

private struct MetSvar: Decodable {
    struct Props: Decodable { let timeseries: [TS] }
    struct TS: Decodable {
        let time: String
        let data: DataD
    }
    struct DataD: Decodable {
        let instant: Instant
        let next_1_hours: Neste?
        let next_6_hours: Neste?
    }
    struct Instant: Decodable { let details: Det }
    struct Det: Decodable { let air_temperature: Double; let wind_speed: Double? }
    struct Neste: Decodable {
        let summary: Sum?
        let details: NDet?
    }
    struct Sum: Decodable { let symbol_code: String }
    struct NDet: Decodable { let precipitation_amount: Double? }
    let properties: Props
}

enum VaerTjeneste {
    static func hent(lat: Double, lon: Double) async throws -> Vaer {
        let la = String(format: "%.4f", lat), lo = String(format: "%.4f", lon)
        var req = URLRequest(url: URL(string: "https://api.met.no/weatherapi/locationforecast/2.0/compact?lat=\(la)&lon=\(lo)")!)
        req.setValue("Hjem/0.1 github.com/torsparhell/kal-pdabl66y", forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw APIError.http((resp as? HTTPURLResponse)?.statusCode ?? 0, "Været") }
        let m = try JSONDecoder().decode(MetSvar.self, from: data)
        let f = ISO8601DateFormatter()
        let timer: [Vaer.Time] = m.properties.timeseries.prefix(60).compactMap { t in
            guard let d = f.date(from: t.time) else { return nil }
            let neste = t.data.next_1_hours ?? t.data.next_6_hours
            return Vaer.Time(tid: d, temp: t.data.instant.details.air_temperature,
                             vind: t.data.instant.details.wind_speed ?? 0,
                             symbol: neste?.summary?.symbol_code,
                             nedbor: t.data.next_1_hours?.details?.precipitation_amount)
        }
        return Vaer(hentet: Date(), lat: lat, lon: lon, timer: timer)
    }

    /// SF Symbol (multicolor) for MET sine symbolkoder.
    static func sfSymbol(_ kode: String?) -> String {
        guard let kode else { return "cloud" }
        let natt = kode.hasSuffix("_night")
        let base = kode.replacingOccurrences(of: "_day", with: "").replacingOccurrences(of: "_night", with: "").replacingOccurrences(of: "_polartwilight", with: "")
        if base.contains("thunder") { return "cloud.bolt.rain.fill" }
        switch base {
        case "clearsky": return natt ? "moon.stars.fill" : "sun.max.fill"
        case "fair", "partlycloudy": return natt ? "cloud.moon.fill" : "cloud.sun.fill"
        case "cloudy": return "cloud.fill"
        case "fog": return "cloud.fog.fill"
        case "lightrain": return "cloud.drizzle.fill"
        case "rain": return "cloud.rain.fill"
        case "heavyrain": return "cloud.heavyrain.fill"
        case "lightrainshowers", "rainshowers", "heavyrainshowers": return natt ? "cloud.moon.rain.fill" : "cloud.sun.rain.fill"
        default:
            if base.contains("sleet") { return "cloud.sleet.fill" }
            if base.contains("snow") { return "cloud.snow.fill" }
            return "cloud.fill"
        }
    }

    static func navn(_ kode: String?) -> String {
        guard let kode else { return "" }
        let base = kode.replacingOccurrences(of: "_day", with: "").replacingOccurrences(of: "_night", with: "").replacingOccurrences(of: "_polartwilight", with: "")
        let torden = base.hasSuffix("andthunder")
        let b = base.replacingOccurrences(of: "andthunder", with: "")
        let n: [String: String] = [
            "clearsky": "Klarvær", "fair": "Lettskyet", "partlycloudy": "Delvis skyet", "cloudy": "Skyet", "fog": "Tåke",
            "lightrain": "Lett regn", "rain": "Regn", "heavyrain": "Kraftig regn",
            "lightrainshowers": "Lette regnbyger", "rainshowers": "Regnbyger", "heavyrainshowers": "Kraftige regnbyger",
            "lightsleet": "Lett sludd", "sleet": "Sludd", "heavysleet": "Kraftig sludd",
            "lightsleetshowers": "Lette sluddbyger", "sleetshowers": "Sluddbyger", "heavysleetshowers": "Kraftige sluddbyger",
            "lightsnow": "Lett snø", "snow": "Snø", "heavysnow": "Kraftig snø",
            "lightsnowshowers": "Lette snøbyger", "snowshowers": "Snøbyger", "heavysnowshowers": "Kraftige snøbyger",
        ]
        return (n[b] ?? "") + (torden ? " og torden" : "")
    }
}

/// Henter posisjonen én gang.
@MainActor
final class Posisjon: NSObject, CLLocationManagerDelegate {
    private let mgr = CLLocationManager()
    private var cont: CheckedContinuation<CLLocation, Error>?

    func hent() async throws -> CLLocation {
        mgr.delegate = self
        mgr.desiredAccuracy = kCLLocationAccuracyKilometer
        return try await withCheckedThrowingContinuation { c in
            cont = c
            if mgr.authorizationStatus == .notDetermined { mgr.requestWhenInUseAuthorization() }
            else { mgr.requestLocation() }
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            switch manager.authorizationStatus {
            case .authorizedWhenInUse, .authorizedAlways: manager.requestLocation()
            case .denied, .restricted:
                cont?.resume(throwing: APIError.http(0, "Appen har ikke lov til å se posisjonen. Slå det på i Innstillinger → Hjem."))
                cont = nil
            default: break
            }
        }
    }
    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        Task { @MainActor in
            if let l = locations.last { cont?.resume(returning: l); cont = nil }
        }
    }
    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in cont?.resume(throwing: error); cont = nil }
    }
}
