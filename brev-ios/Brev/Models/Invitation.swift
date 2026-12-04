import Foundation
import SwiftMail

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
    // Det som trengs for å svare arrangøren (iMIP, RFC 6047)
    var uid: String?
    var sequence: String?
    var organizerEmail: String?
    /// Linjene akkurat slik de stod (DTSTART, DTEND, RECURRENCE-ID, ORGANIZER, SUMMARY)
    var rawLines: [String: String] = [:]
    var attendees: [String] = []
    /// Navnene på deltakerne (CN), ellers e-postadressen – til visningen i invitasjonskortet
    var attendeeNames: [String] = []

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
        var rawLines: [String: String] = [:]
        var attendees: [String] = []
        var attendeeNames: [String] = []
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
            if name == "ATTENDEE" {
                let email = value.replacingOccurrences(of: "mailto:", with: "", options: .caseInsensitive).lowercased()
                attendees.append(email)
                let cn = params["CN"]?.trimmingCharacters(in: .whitespaces) ?? ""
                attendeeNames.append(cn.isEmpty ? email : cn)
            }
            if fields[name] == nil { fields[name] = (params, value); rawLines[name] = line }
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
                          method: method,
                          uid: fields["UID"]?.value,
                          sequence: fields["SEQUENCE"]?.value,
                          organizerEmail: fields["ORGANIZER"]?.value
                              .replacingOccurrences(of: "mailto:", with: "", options: .caseInsensitive),
                          rawLines: rawLines,
                          attendees: attendees,
                          attendeeNames: attendeeNames)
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

    // MARK: Svar (Ja / Kanskje / Nei)

    enum Response: String, CaseIterable, Sendable {
        case accepted = "ACCEPTED", tentative = "TENTATIVE", declined = "DECLINED"
        var title: String {
            switch self {
            case .accepted: return "Ja"
            case .tentative: return "Kanskje"
            case .declined: return "Nei"
            }
        }
        var subjectPrefix: String {
            switch self {
            case .accepted: return "Godtatt"
            case .tentative: return "Foreløpig godtatt"
            case .declined: return "Avslått"
            }
        }
        var verb: String {
            switch self {
            case .accepted: return "godtatt"
            case .tentative: return "foreløpig godtatt"
            case .declined: return "avslått"
            }
        }
    }

    var canReply: Bool { uid != nil && organizerEmail?.contains("@") == true && !isCancelled }

    /// Svaret som er sendt fra Brev (huskes på telefonen)
    var savedResponse: Response? {
        guard let uid else { return nil }
        return UserDefaults.standard.string(forKey: "brev.rsvp." + uid).flatMap(Response.init(rawValue:))
    }

    func saveResponse(_ response: Response) {
        guard let uid else { return }
        UserDefaults.standard.set(response.rawValue, forKey: "brev.rsvp." + uid)
    }

    /// Kalenderteksten som sendes til arrangøren (METHOD:REPLY)
    func replyICS(response: Response, attendee: String, name: String) -> String {
        let stamp: String = {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.timeZone = TimeZone(identifier: "UTC")
            f.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
            return f.string(from: Date())
        }()
        let cn = name.replacingOccurrences(of: "\"", with: "")
        var lines = ["BEGIN:VCALENDAR", "PRODID:-//Brev//Brev for iPhone//NO", "VERSION:2.0", "METHOD:REPLY",
                     "BEGIN:VEVENT", "UID:\(uid ?? "")", "DTSTAMP:\(stamp)"]
        if let sequence { lines.append("SEQUENCE:\(sequence)") }
        for key in ["DTSTART", "DTEND", "RECURRENCE-ID", "ORGANIZER", "SUMMARY"] {
            if let raw = rawLines[key] { lines.append(raw) }
        }
        lines.append("ATTENDEE;PARTSTAT=\(response.rawValue);CN=\"\(cn)\":mailto:\(attendee)")
        lines += ["END:VEVENT", "END:VCALENDAR"]
        // Lange linjer brytes etter 74 tegn (RFC 5545)
        return lines.map(Self.fold).joined(separator: "\r\n") + "\r\n"
    }

    private static func fold(_ line: String) -> String {
        guard line.utf8.count > 74 else { return line }
        var out = "", current = ""
        for ch in line {
            if (current + String(ch)).utf8.count > 74 {
                out += (out.isEmpty ? "" : "\r\n ") + current
                current = ""
            }
            current.append(ch)
        }
        return out + (out.isEmpty ? "" : "\r\n ") + current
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

extension Invitation {
    /// Har e-posten en kalenderinvitasjon (.ics)? Da viser Brev invitasjonskortet, ikke et gjettet forslag.
    static func finnes(i message: Message) -> Bool {
        message.attachments.contains { part in
            guard part.contentType.lowercased().hasPrefix("text/calendar") || part.suggestedFilename.lowercased().hasSuffix(".ics"),
                  let data = part.decodedData(), let text = String(data: data, encoding: .utf8) else { return false }
            return Invitation.parse(text) != nil
        }
    }
}
