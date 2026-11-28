import Foundation
import SwiftUI

/// Data appen legger igjen til widgetene (i den delte App Group-mappa).
/// Widgetene henter ikke fra Google selv – de viser det appen sist hentet.
struct WidgetSnapshot: Codable {
    struct Cal: Codable, Hashable {
        var key: String
        var name: String
        var colorHex: String
    }
    struct CalSet: Codable, Hashable {
        var id: String
        var name: String
        var keys: [String]
    }
    struct Event: Codable, Hashable, Identifiable {
        var id: String
        var calendarKey: String
        var title: String
        var start: Date
        var end: Date
        var allDay: Bool
        var location: String?
        var birthday: Bool
    }
    struct Weather: Codable, Hashable {
        var day: Date
        var icon: String
        var high: Double
        var low: Double
    }

    var updated: Date
    var calendars: [Cal]
    var sets: [CalSet]
    var activeSetID: String?
    var hideBirthdays: Bool
    var events: [Event]
    var weather: [Weather]

    static let appGroup = "group.no.sparhell.almanakk"
    static let kind = "AlmanakkEventList"

    private static var url: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)?
            .appendingPathComponent("widget-snapshot.json")
    }

    static func load() -> WidgetSnapshot? {
        guard let url, let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return try? decoder.decode(WidgetSnapshot.self, from: data)
    }

    func save() {
        guard let url = Self.url else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        if let data = try? encoder.encode(self) {
            try? data.write(to: url, options: .atomic)
        }
    }

    func color(for key: String) -> Color {
        Color(widgetHex: calendars.first { $0.key == key }?.colorHex ?? "#2E73F2")
    }

    /// Kalenderne som skal vises: et bestemt sett («all» = alle, nil/«app» = samme som i appen)
    func visibleKeys(setID: String?) -> Set<String>? {
        let id = (setID == nil || setID == "app") ? activeSetID : setID
        guard let id, id != "all", let set = sets.first(where: { $0.id == id }) else { return nil }
        return Set(set.keys)
    }
}

extension Color {
    /// «#4285F4» → farge (egen variant for widgetene)
    init(widgetHex hex: String) {
        var s = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        if s.count == 3 { s = s.map { "\($0)\($0)" }.joined() }
        let v = UInt64(s, radix: 16) ?? 0x2E73F2
        self.init(red: Double((v >> 16) & 0xff) / 255,
                  green: Double((v >> 8) & 0xff) / 255,
                  blue: Double(v & 0xff) / 255)
    }
}
