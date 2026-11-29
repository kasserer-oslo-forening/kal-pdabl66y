import Foundation

/// En møteinvitasjon lest fra et .ics-vedlegg (text/calendar), som Google, Outlook og Teams sender.
struct Invitation: Equatable, Sendable {
    var title: String
    var start: Date
    var end: Date
    var allDay: Bool
    var location: String?
    var organizer: String?
    var notes: String?
    /// REQUEST = invitasjon, CANCEL = avlyst
    var method: String?

    var isCancelled: Bool { method?.uppercased() == "CANCEL" }

    /// Leser første VEVENT i kalenderteksten
    static func parse(_ text: String) -> Invitation? {
        // Linjer som starter med mellomrom/tab er fortsettelse av linja over (RFC 5545)
        let unfolded = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\n ", with: "")
            .replacingOccurrences(of: "\n\t", with: "")
        var method: String?
        var inEvent = false
        var fields: [String: (params: [String: String], value: String)] = [:]
        for line in unfolded.components(separatedBy: "\n") {
            if line.hasPrefix("METHOD:") { method = String(line.dropFirst(7)) }
            if line == "BEGIN:VEVENT" { inEvent = true; continue }
            if line == "END:VEVENT" { break }
            guard inEvent, let colon = Self.valueColon(in: line) else { continue }
            let head = String(line[..<colon])
            let value = String(line[line.index(after: colon)...])
            var parts = head.split(separator: ";").map(String.init)
            let name = parts.removeFirst().uppercased()
            var params: [String: String] = [:]
            for p in parts {
                let kv = p.split(separator: "=", maxSplits: 1).map(String.init)
                if kv.count == 2 { params[kv[0].uppercased()] = kv[1].trimmingCharacters(in: CharacterSet(charactersIn: "\"")) }
            }
            if fields[name] == nil { fields[name] = (params, value) }
        }
        guard let startField = fields["DTSTART"], let start = Self.date(startField.value, params: startField.params) else { return nil }
        let allDay = startField.params["VALUE"] == "DATE" || startField.value.count == 8
        var end = fields["DTEND"].flatMap { Self.date($0.value, params: $0.params) }
            ?? start.addingTimeInterval(allDay ? 86400 : 3600)
        if end < start { end = start }
        let organizer = fields["ORGANIZER"].map { f in
            f.params["CN"] ?? f.value.replacingOccurrences(of: "mailto:", with: "", options: .caseInsensitive)
        }
        return Invitation(title: unescape(fields["SUMMARY"]?.value ?? "Møte"),
                          start: start, end: end, allDay: allDay,
                          location: fields["LOCATION"].map { unescape($0.value) }.flatMap { $0.isEmpty ? nil : $0 },
                          organizer: organizer,
                          notes: fields["DESCRIPTION"].map { unescape($0.value) },
                          method: method)
    }

    /// Kolonet som skiller navn/parametre fra verdien (ikke et kolon inne i en parameter i hermetegn)
    private static func valueColon(in line: String) -> String.Index? {
        var quoted = false
        for i in line.indices {
            if line[i] == "\"" { quoted.toggle() }
            if line[i] == ":" && !quoted { return i }
        }
        return nil
    }

    private static func date(_ value: String, params: [String: String]) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        if value.count == 8 {
            f.dateFormat = "yyyyMMdd"
            f.timeZone = .current
            return f.date(from: value)
        }
        if value.hasSuffix("Z") {
            f.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
            f.timeZone = TimeZone(identifier: "UTC")
        } else {
            f.dateFormat = "yyyyMMdd'T'HHmmss"
            f.timeZone = params["TZID"].flatMap(timeZone(named:)) ?? .current
        }
        return f.date(from: value)
    }

    /// Outlook bruker Windows-navn på tidssoner («W. Europe Standard Time»)
    private static func timeZone(named name: String) -> TimeZone? {
        if let tz = TimeZone(identifier: name) { return tz }
        let windows = ["W. Europe Standard Time": "Europe/Oslo", "Romance Standard Time": "Europe/Paris",
                       "Central Europe Standard Time": "Europe/Budapest", "GMT Standard Time": "Europe/London",
                       "UTC": "UTC"]
        return windows[name].flatMap(TimeZone.init(identifier:))
    }

    private static func unescape(_ s: String) -> String {
        s.replacingOccurrences(of: "\\n", with: "\n")
            .replacingOccurrences(of: "\\N", with: "\n")
            .replacingOccurrences(of: "\\,", with: ",")
            .replacingOccurrences(of: "\\;", with: ";")
            .replacingOccurrences(of: "\\\\", with: "\\")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
