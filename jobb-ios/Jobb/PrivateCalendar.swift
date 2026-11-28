import Foundation
import SwiftUI
import Security

/// Private avtaler fra Almanakk-appen. Almanakk legger det den sist hentet fra Google-
/// kalenderne (fra i går og en måned fram) i en delt nøkkelring som Jobb også kan lese.
/// Jobb henter ikke fra Google selv – åpne Almanakk av og til for å holde det oppdatert.
struct PrivateCalendar: Decodable {
    struct Cal: Decodable { var key: String; var name: String; var colorHex: String }
    struct Event: Decodable, Identifiable, Hashable {
        var id: String
        var calendarKey: String
        var title: String
        var start: Date
        var end: Date
        var allDay: Bool
        var location: String?
        var birthday: Bool
    }
    var updated: Date
    var calendars: [Cal]
    var hideBirthdays: Bool
    var events: [Event]

    static func load() -> PrivateCalendar? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: "no.sparhell.almanakk",
                                kSecAttrAccount as String: "widget-snapshot",
                                kSecAttrAccessGroup as String: "58JTXHRBED.no.sparhell.almanakk.shared",
                                kSecReturnData as String: true,
                                kSecMatchLimit as String: kSecMatchLimitOne]
        var result: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        let d = JSONDecoder(); d.dateDecodingStrategy = .secondsSince1970
        return try? d.decode(PrivateCalendar.self, from: data)
    }

    var visibleEvents: [Event] { hideBirthdays ? events.filter { !$0.birthday } : events }

    func color(_ key: String) -> Color {
        var s = (calendars.first { $0.key == key }?.colorHex ?? "#2E73F2").trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        if s.count == 3 { s = s.map { "\($0)\($0)" }.joined() }
        let v = UInt64(s, radix: 16) ?? 0x2E73F2
        return Color(red: Double((v >> 16) & 0xff) / 255, green: Double((v >> 8) & 0xff) / 255, blue: Double(v & 0xff) / 255)
    }
}
