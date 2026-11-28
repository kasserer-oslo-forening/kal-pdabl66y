import Foundation
import SwiftUI
import Security

/// Data appen legger igjen til widgetene (i en delt nøkkelring – krever ingen App Group hos Apple).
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

    /// Delt nøkkelring-gruppe (team-prefiks + navn). Står også i begge .entitlements-filene.
    static let accessGroup = "58JTXHRBED.no.sparhell.almanakk.shared"
    static let kind = "AlmanakkEventList"
    private static let account = "widget-snapshot"

    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "no.sparhell.almanakk",
         kSecAttrAccount as String: account,
         kSecAttrAccessGroup as String: accessGroup]
    }

    static func load() -> WidgetSnapshot? {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return try? decoder.decode(WidgetSnapshot.self, from: data)
    }

    func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        guard let data = try? encoder.encode(self) else { return }
        let update: [String: Any] = [kSecValueData as String: data,
                                     kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock]
        if SecItemUpdate(Self.query as CFDictionary, update as CFDictionary) == errSecItemNotFound {
            var add = Self.query
            add.merge(update) { $1 }
            SecItemAdd(add as CFDictionary, nil)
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
