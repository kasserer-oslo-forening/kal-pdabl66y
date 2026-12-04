// FELLES KALENDER (felles/Kalender, fra 3.12.2026): kompileres inn i Almanakk og Brev (iOS og Mac).
// Appens egne tilpasninger ligger i <app>/Services/KalenderApp.swift. Se felles/README.md.
import Foundation
import SwiftUI

/// Én Google-kalender (fra en Gmail-konto med Google-innlogging).
struct GCalendar: Identifiable, Hashable, Sendable {
    let accountID: UUID
    let calendarID: String
    var name: String
    var colorHex: String
    var writable: Bool
    var primary: Bool

    var id: String { accountID.uuidString + "|" + calendarID }
    var color: Color { Color(hex: colorHex) }
    /// Mørkere utgave av fargen, så tekst er lesbar på lys bakgrunn
    var textColor: Color { Color(hex: colorHex, factor: 0.62) }
    /// Lys pastell for tekst i mørk modus (godt lesbar oppå den mørke fargede bakgrunnen)
    var lightTextColor: Color { Color(hex: colorHex, mix: 0.6) }
    func text(for scheme: ColorScheme) -> Color { scheme == .dark ? lightTextColor : textColor }
}

/// Én hendelse i kalenderen.
struct CalEvent: Identifiable, Hashable, Sendable {
    let id: String
    let calendarKey: String
    /// Googles id for hendelsen (for endring og sletting)
    let eventID: String
    var title: String
    var start: Date
    var end: Date
    var allDay: Bool
    var location: String?
    var notes: String?
    /// Satt når hendelsen er én forekomst av en gjentakende serie
    var recurringEventID: String?
    var attendees: [Attendee] = []
    /// Varsel før hendelsen (0.9): nil = kalenderens standard, -1 = ingen, ellers minutter før
    var alertMinutes: Int? = nil
    /// Teams-, Meet-, Zoom- eller Webex-lenke for «Bli med» (0.9)
    var videoURL: URL? = nil
    /// Vedlegg fra Google Kalender (Disk-dokumenter, møtenotater, filer) – Tor 2.12.2026
    var vedlegg: [Vedlegg]? = nil

    var recurring: Bool { recurringEventID != nil }

    /// Finner en videomøte-lenke i sted eller notater
    static func videoLenke(_ tekster: [String?]) -> URL? {
        let mønster = #"https://[^\s<>"']*(teams\.microsoft\.com|teams\.live\.com|zoom\.us/|meet\.google\.com|webex\.com|whereby\.com)[^\s<>"']*"#
        guard let re = try? NSRegularExpression(pattern: mønster, options: [.caseInsensitive]) else { return nil }
        for t in tekster.compactMap({ $0 }) {
            let ns = t as NSString
            if let m = re.firstMatch(in: t, range: NSRange(location: 0, length: ns.length)) {
                return URL(string: ns.substring(with: m.range).trimmingCharacters(in: CharacterSet(charactersIn: ".,);")))
            }
        }
        return nil
    }

    /// «15 min før», «1 time før» osv.
    static func varselTekst(_ m: Int?) -> String {
        switch m {
        case nil: return "Standard"
        case -1: return "Ingen"
        case 0: return "Når den starter"
        case let m? where m % 1440 == 0: return m == 1440 ? "1 dag før" : "\(m / 1440) dager før"
        case let m? where m % 60 == 0: return m == 60 ? "1 time før" : "\(m / 60) timer før"
        case let m?: return "\(m) min før"
        }
    }

    /// Bursdager: «bursdag» i tittelen eller beskrivelsen
    var isBirthday: Bool {
        title.localizedCaseInsensitiveContains("bursdag")
            || (notes?.localizedCaseInsensitiveContains("bursdag") ?? false)
    }

    /// «fra 23:55 fre. 27. nov. 2026 / til 08:00 lør. 28. nov. 2026» eller «hele dagen …»
    var whenText: String {
        if allDay {
            let f = KalFmt.nb("EEEE d. MMMM yyyy")
            let last = CalendarMath.add(.day, -1, to: end)
            if CalendarMath.cal.isDate(last, inSameDayAs: start) || last < start {
                return "Hele dagen, " + f.string(from: start)
            }
            return "Hele dagen\nfra " + f.string(from: start) + "\ntil " + f.string(from: last)
        }
        let f = KalFmt.nb("HH:mm EEE d. MMM yyyy")
        return "fra " + f.string(from: start) + "\ntil " + f.string(from: end)
    }
}


/// Gjenbrukte datoformater (Tor 4.12.2026: hakking). Å lage en DateFormatter er dyrt, og
/// tekstene under regnes ut for hver hendelse hver gang en visning tegnes på nytt.
enum KalFmt {
    private static var cache: [String: DateFormatter] = [:]
    private static let laas = NSLock()
    /// Norsk formatter for `mønster` (lages én gang, deles etterpå)
    static func nb(_ mønster: String) -> DateFormatter {
        laas.lock(); defer { laas.unlock() }
        if let f = cache[mønster] { return f }
        let f = DateFormatter()
        f.locale = Locale(identifier: "nb_NO")
        f.dateFormat = mønster
        cache[mønster] = f
        return f
    }
}

/// En hendelse som skal opprettes (fra «+» eller fra et forslag i en e-post).
// Lagres på telefonen (CalendarStore-hurtigbufferen), så kalenderen vises uten nett
extension GCalendar: Codable {}
extension CalEvent: Codable {}

struct EventDraft: Identifiable {
    let id = UUID()
    var title = ""
    var start: Date
    var end: Date
    var allDay = false
    var location = ""
    var notes = ""
    /// E-posten forslaget kom fra (forslaget fjernes når hendelsen er lagret)
    var sourceItemID: String?
    /// Hendelsen som endres (nil = ny hendelse)
    var existing: CalEvent?
    var recurrence: RecurrenceRule?
    var attendees: [Attendee] = []
    var alertMinutes: Int? = nil
    /// nil = vedleggene røres ikke ved lagring
    var vedlegg: [Vedlegg]? = nil

    static func editing(_ e: CalEvent, recurrence: RecurrenceRule? = nil) -> EventDraft {
        // Heldags-hendelser lagres med slutt dagen etter; vis siste dag i skjemaet
        let end = e.allDay ? max(e.start, CalendarMath.add(.day, -1, to: e.end)) : e.end
        var d = EventDraft(title: e.title, start: e.start, end: end, allDay: e.allDay,
                          location: e.location ?? "", notes: e.notes ?? "", existing: e,
                          recurrence: recurrence, attendees: e.attendees, alertMinutes: e.alertMinutes)
        d.vedlegg = e.vedlegg
        return d
    }

    static func at(_ day: Date) -> EventDraft {
        let start = CalendarMath.cal.date(bySettingHour: 9, minute: 0, second: 0, of: day) ?? day
        return EventDraft(start: start, end: start.addingTimeInterval(3600))
    }
}

/// En deltaker i et møte.
struct Attendee: Codable, Hashable, Identifiable, Sendable {
    var email: String
    var name: String?
    var status: String?
    var organizer = false
    var isSelf = false

    var id: String { email.lowercased() }
    var displayName: String { (name?.isEmpty == false ? name : nil) ?? email }

    var statusText: String {
        switch status {
        case "accepted": return "Kommer"
        case "declined": return "Kommer ikke"
        case "tentative": return "Kanskje"
        default: return "Ikke svart"
        }
    }
}

/// En pakke med kalendere som vises sammen (f.eks. «Bare batblib»).
struct CalendarSet: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var name: String
    var calendarKeys: [String]
}

enum RecurrenceFrequency: String, CaseIterable, Codable, Identifiable, Sendable {
    case daily = "DAILY", weekly = "WEEKLY", monthly = "MONTHLY", yearly = "YEARLY"
    var id: String { rawValue }
    var unit: String {
        switch self {
        case .daily: return "dag"
        case .weekly: return "uke"
        case .monthly: return "måned"
        case .yearly: return "år"
        }
    }
    var title: String {
        switch self {
        case .daily: return "Dager"
        case .weekly: return "Uker"
        case .monthly: return "Måneder"
        case .yearly: return "År"
        }
    }
}

/// Gjentakelse etter iCalendar-standarden (RRULE), slik Google bruker den.
struct RecurrenceRule: Codable, Hashable, Sendable {
    var frequency: RecurrenceFrequency
    var interval = 1
    var until: Date?
    var count: Int?
    var byDay: [String] = []
    /// Andre deler av regelen (f.eks. BYMONTHDAY) som beholdes uendret
    var extra: [String: String] = [:]

    init(frequency: RecurrenceFrequency, interval: Int = 1) {
        self.frequency = frequency
        self.interval = interval
    }

    init?(rrule: String) {
        var text = rrule.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.uppercased().hasPrefix("RRULE:") { text = String(text.dropFirst(6)) }
        var parts: [String: String] = [:]
        for part in text.split(separator: ";") {
            let kv = part.split(separator: "=", maxSplits: 1).map(String.init)
            if kv.count == 2 { parts[kv[0].uppercased()] = kv[1] }
        }
        guard let f = parts.removeValue(forKey: "FREQ"), let freq = RecurrenceFrequency(rawValue: f.uppercased()) else { return nil }
        frequency = freq
        interval = Int(parts.removeValue(forKey: "INTERVAL") ?? "") ?? 1
        count = Int(parts.removeValue(forKey: "COUNT") ?? "")
        if let u = parts.removeValue(forKey: "UNTIL") { until = Self.parseUntil(u) }
        if let d = parts.removeValue(forKey: "BYDAY") { byDay = d.split(separator: ",").map(String.init) }
        parts.removeValue(forKey: "WKST")
        extra = parts
    }

    func rrule(allDay: Bool) -> String {
        var parts = ["FREQ=\(frequency.rawValue)"]
        if interval > 1 { parts.append("INTERVAL=\(interval)") }
        if !byDay.isEmpty { parts.append("BYDAY=" + byDay.joined(separator: ",")) }
        for (k, v) in extra.sorted(by: { $0.key < $1.key }) { parts.append("\(k)=\(v)") }
        if let until {
            parts.append("UNTIL=" + (allDay ? Self.dateFormat.string(from: until) : Self.utcFormat.string(from: until)))
        } else if let count {
            parts.append("COUNT=\(count)")
        }
        return "RRULE:" + parts.joined(separator: ";")
    }

    /// «Hver 6. uke til 27. nov. 2026»
    var description: String {
        var text: String
        switch interval {
        case 1: text = "Hver \(frequency.unit)"
        case 2: text = "Annenhver \(frequency.unit)"
        default: text = "Hver \(interval). \(frequency.unit)"
        }
        if frequency == .yearly && interval == 1 { text = "Hvert år" }
        if frequency == .weekly, !byDay.isEmpty {
            let names = ["MO": "man", "TU": "tir", "WE": "ons", "TH": "tor", "FR": "fre", "SA": "lør", "SU": "søn"]
            text += " (" + byDay.compactMap { names[String($0.suffix(2))] }.joined(separator: ", ") + ")"
        }
        if let until {
            text += " til " + KalFmt.nb("d. MMM yyyy").string(from: until)
        } else if let count {
            text += ", \(count) ganger"
        }
        return text
    }

    private static let utcFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        return f
    }()

    private static let dateFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyyMMdd"
        return f
    }()

    private static func parseUntil(_ s: String) -> Date? {
        if s.count <= 8 { return dateFormat.date(from: s) }
        if s.hasSuffix("Z") { return utcFormat.date(from: s) }
        return lokalFormat.date(from: s)
    }

    private static let lokalFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyyMMdd'T'HHmmss"
        return f
    }()
}

/// En hendelse Brev har funnet i en e-post.
struct EventSuggestion: Codable, Hashable, Sendable {
    var title: String
    var start: Date
    var end: Date
    var allDay: Bool
    var location: String
    /// Står alt i kalenderen under dette navnet (Claude fant det, f.eks. «SV FSmøte» for «Fylkesstyremøte»)
    var iKalenderen: String? = nil

    var whenText: String {
        KalFmt.nb(allDay ? "EEEE d. MMMM" : "EEEE d. MMMM 'kl.' HH:mm").string(from: start).capitalizedFirst
    }

    func draft(from itemID: String, subject: String, sender: String) -> EventDraft {
        EventDraft(title: title, start: start, end: end, allDay: allDay, location: location,
                   notes: "Fra e-post: «\(subject)» – \(sender)", sourceItemID: itemID)
    }
}

enum CalendarMath {
    static let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.locale = Locale(identifier: "nb_NO")
        c.firstWeekday = 2
        c.minimumDaysInFirstWeek = 4
        c.timeZone = .current
        return c
    }()

    static func startOfMonth(_ d: Date) -> Date {
        cal.date(from: cal.dateComponents([.year, .month], from: d)) ?? d
    }

    static func monday(of d: Date) -> Date {
        cal.dateInterval(of: .weekOfYear, for: d)?.start ?? cal.startOfDay(for: d)
    }

    static func add(_ component: Calendar.Component, _ n: Int, to d: Date) -> Date {
        cal.date(byAdding: component, value: n, to: d) ?? d
    }

    static func monthKey(_ d: Date) -> String {
        let c = cal.dateComponents([.year, .month], from: d)
        return String(format: "%04d-%02d", c.year ?? 0, c.month ?? 0)
    }

    static func weekNumber(_ d: Date) -> Int { cal.component(.weekOfYear, from: d) }
    static func day(_ d: Date) -> Int { cal.component(.day, from: d) }
    static func sameMonth(_ a: Date, _ b: Date) -> Bool { cal.isDate(a, equalTo: b, toGranularity: .month) }
}

extension String {
    var capitalizedFirst: String { String(self.prefix(1)).uppercased() + String(self.dropFirst()) }
}

extension Color {
    /// «#4285F4» → farge. factor < 1 gjør fargen mørkere, mix > 0 blander inn hvitt.
    init(hex: String, factor: Double = 1, mix: Double = 0) {
        var s = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        if s.count == 3 { s = s.map { "\($0)\($0)" }.joined() }
        let v = UInt64(s, radix: 16) ?? 0x4285F4
        func c(_ x: UInt64) -> Double {
            let base = Double(x & 0xff) / 255 * factor
            return base + (1 - base) * mix
        }
        self.init(red: c(v >> 16), green: c(v >> 8), blue: c(v))
    }
}

/// Et vedlegg på en hendelse (Google Kalender: «attachments»)
struct Vedlegg: Codable, Hashable, Identifiable, Sendable {
    var tittel: String
    var url: URL
    var mimeType: String?
    var ikon: URL?
    var fileId: String?

    var id: String { url.absoluteString }

    /// SF Symbol ut fra filtypen
    var symbol: String {
        let m = mimeType ?? ""
        if m.contains("document") || m.contains("word") || m.hasPrefix("text/") { return "doc.text" }
        if m.contains("spreadsheet") || m.contains("excel") { return "tablecells" }
        if m.contains("presentation") || m.contains("powerpoint") { return "rectangle.on.rectangle" }
        if m.contains("pdf") { return "doc.richtext" }
        if m.hasPrefix("image/") { return "photo" }
        if m.hasPrefix("video/") { return "film" }
        if m.hasPrefix("audio/") { return "waveform" }
        return "paperclip"
    }
}
