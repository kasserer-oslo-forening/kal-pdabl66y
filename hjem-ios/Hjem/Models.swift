import Foundation
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

struct ListeRad: Codable, Identifiable, Equatable {
    var id: String
    var liste: String          // "handle" eller "huske"
    var tekst: String
    var frist: String?         // "yyyy-MM-dd"
    var hvem: String?
    var done: Bool
    var done_at: String?
    var laget_av: String?
    var created_at: String
}

struct NyListeRad: Encodable {
    var id: String = UUID().uuidString.lowercased()
    var liste: String
    var tekst: String
    var frist: String?
    var laget_av: String
}

/// En strek i en tegning. Punktene er [x, y, trykk] der x og y går fra 0 til 1.
/// Samme format brukes av nettsiden og Android-appen.
struct Strek: Codable, Equatable {
    var c: String
    var w: Double
    var p: [[Double]]
}

struct Tegning: Codable, Equatable {
    var w: Double
    var h: Double
    var strokes: [Strek]
}

struct Beskjed: Codable, Identifiable, Equatable {
    var id: String
    var fra: String?
    var til: String?
    var tekst: String?
    var tegning: Tegning?
    var sett_at: String?
    var arkivert: Bool
    var created_at: String
}

struct NyBeskjed: Encodable {
    var id: String = UUID().uuidString.lowercased()
    var fra: String
    var til: String
    var tekst: String?
    var tegning: Tegning?
}

struct Sted: Codable, Equatable {
    var lat: Double
    var lon: Double
    var navn: String?
}

struct Innstilling: Decodable {
    var id: String
    var data: AnyJSON
}

/// Lar oss lese jsonb-kolonnen i hjem_innstillinger uten å kjenne formen på forhånd.
struct AnyJSON: Decodable {
    let raw: Data
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        let v = try c.decode(JSONValue.self)
        raw = try JSONEncoder().encode(v)
    }
    func som<T: Decodable>(_ t: T.Type) -> T? { try? JSONDecoder().decode(T.self, from: raw) }
}

indirect enum JSONValue: Codable {
    case s(String), n(Double), b(Bool), o([String: JSONValue]), a([JSONValue]), null
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .b(v) }
        else if let v = try? c.decode(Double.self) { self = .n(v) }
        else if let v = try? c.decode(String.self) { self = .s(v) }
        else if let v = try? c.decode([String: JSONValue].self) { self = .o(v) }
        else { self = .a(try c.decode([JSONValue].self)) }
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .s(let v): try c.encode(v)
        case .n(let v): try c.encode(v)
        case .b(let v): try c.encode(v)
        case .o(let v): try c.encode(v)
        case .a(let v): try c.encode(v)
        case .null: try c.encodeNil()
        }
    }
}

// MARK: - Datoer

enum Dato {
    static func dag(_ d: Date = Date()) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }
    static var idag: String { dag() }
    static var imorgen: String { dag(Calendar.current.date(byAdding: .day, value: 1, to: Date())!) }

    static func fraDag(_ s: String) -> Date? {
        let p = s.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return nil }
        return Calendar.current.date(from: DateComponents(year: p[0], month: p[1], day: p[2], hour: 12))
    }

    static func tidspunkt(_ s: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)
    }

    static func iso(_ d: Date = Date()) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: d)
    }

    static let norsk = Locale(identifier: "nb_NO")

    static func fristTekst(_ f: String) -> String {
        if f <= idag { return "I dag" }
        if f == imorgen { return "I morgen" }
        guard let d = fraDag(f) else { return f }
        let dager = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: Date()), to: d).day ?? 0
        if dager < 7 { return d.formatted(.dateTime.weekday(.wide).locale(norsk)).capitalized }
        return d.formatted(.dateTime.day().month(.abbreviated).locale(norsk))
    }

    static func naar(_ s: String) -> String {
        guard let d = tidspunkt(s) else { return "" }
        if Calendar.current.isDateInToday(d) { return "i dag " + d.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute().locale(norsk)) }
        if Calendar.current.isDateInYesterday(d) { return "i går " + d.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute().locale(norsk)) }
        return d.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).locale(norsk))
    }

    static func overskrift(_ d: Date = Date()) -> String {
        let s = d.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(norsk))
        return s.prefix(1).uppercased() + s.dropFirst()
    }
}

// MARK: - Farger

extension Color {
    init(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        var v: UInt64 = 0
        Scanner(string: s).scanHexInt64(&v)
        self = Color(.sRGB, red: Double((v >> 16) & 0xff) / 255, green: Double((v >> 8) & 0xff) / 255, blue: Double(v & 0xff) / 255)
    }
}

#if canImport(UIKit)
extension UIColor {
    var hex: String {
        let c = resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getRed(&r, green: &g, blue: &b, alpha: &a)
        let f = { (x: CGFloat) in Int((min(max(x, 0), 1) * 255).rounded()) }
        return String(format: "#%02x%02x%02x", f(r), f(g), f(b))
    }
}
#endif


// MARK: - Uten nett (30.11.2026)

/// En endring som ikke har nådd databasen ennå. Lagres på enheten og sendes når nettet er tilbake.
struct VentendeEndring: Codable, Identifiable {
    enum Art: String, Codable { case settInn, oppdater, slett }
    var id = UUID()
    var art: Art
    var tabell: String
    var radId: String
    /// JSON-felter (for settInn og oppdater)
    var felter: Data?
}

/// Siste kjente data, så appen kan vises uten nett.
struct HjemCache: Codable {
    var liste: [ListeRad]
    var beskjeder: [Beskjed]
    var sted: Sted?
    var oppdatert: Date
    var ventende: [VentendeEndring]

    private static var fil: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("hjem-cache.json")
    }
    static func les() -> HjemCache? {
        guard let d = try? Data(contentsOf: fil) else { return nil }
        return try? JSONDecoder().decode(HjemCache.self, from: d)
    }
    func skriv() {
        if let d = try? JSONEncoder().encode(self) { try? d.write(to: Self.fil, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]) }
    }
    static func slett() { try? FileManager.default.removeItem(at: fil) }
}
