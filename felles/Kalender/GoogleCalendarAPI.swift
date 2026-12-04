// FELLES KALENDER (felles/Kalender, fra 3.12.2026) – se felles/README.md.
import Foundation

enum CalendarAPIError: LocalizedError {
    case needsCalendarAccess
    case server(String)

    var errorDescription: String? {
        switch self {
        case .needsCalendarAccess:
            return "\(KalenderApp.navn) har ikke tilgang til Google-kalenderen ennå. Trykk «Gi tilgang til kalender»."
        case .server(let text):
            return "Google Kalender: \(text)"
        }
    }
}

/// Snakker med Google Calendar API med tilgangsnøkkelen fra Google-innloggingen.
/// Invitasjoner og oppdateringer sendes av Google fra kontoen kalenderen ligger på.
enum GoogleCalendarAPI {
    private static let base = "https://www.googleapis.com/calendar/v3"

    // MARK: Kalendere

    static func calendars(for accountID: UUID) async throws -> [GCalendar] {
        struct DTO: Decodable {
            let items: [Item]?
            struct Item: Decodable {
                let id: String
                let summary: String?
                let summaryOverride: String?
                let backgroundColor: String?
                let accessRole: String?
                let primary: Bool?
            }
        }
        let data = try await request(accountID, path: "/users/me/calendarList",
                                     query: [URLQueryItem(name: "maxResults", value: "250")])
        let dto = try JSONDecoder().decode(DTO.self, from: data)
        return (dto.items ?? []).map { item in
            GCalendar(accountID: accountID,
                      calendarID: item.id,
                      name: item.summaryOverride ?? item.summary ?? item.id,
                      colorHex: item.backgroundColor ?? "#4285F4",
                      writable: item.accessRole == "owner" || item.accessRole == "writer",
                      primary: item.primary ?? false)
        }
        .sorted { ($0.primary ? 0 : 1, $0.name.lowercased()) < ($1.primary ? 0 : 1, $1.name.lowercased()) }
    }

    // MARK: Hendelser – lese

    private struct EventDTO: Decodable {
        let id: String
        let summary: String?
        let description: String?
        let recurringEventId: String?
        let recurrence: [String]?
        let location: String?
        let status: String?
        let start: TimeDTO?
        let end: TimeDTO?
        let attendees: [AttendeeDTO]?
        let reminders: RemindersDTO?
        let hangoutLink: String?
        let conferenceData: ConferenceDTO?
        let attachments: [AttachmentDTO]?
    }

    private struct AttachmentDTO: Decodable {
        let fileUrl: String?
        let title: String?
        let mimeType: String?
        let iconLink: String?
        let fileId: String?
    }

    private struct RemindersDTO: Decodable {
        struct Override: Decodable { let method: String?; let minutes: Int? }
        let useDefault: Bool?
        let overrides: [Override]?
    }

    private struct ConferenceDTO: Decodable {
        struct Entry: Decodable { let entryPointType: String?; let uri: String? }
        let entryPoints: [Entry]?
    }

    private struct TimeDTO: Decodable {
        let date: String?
        let dateTime: String?
    }

    private struct AttendeeDTO: Decodable {
        let email: String?
        let displayName: String?
        let responseStatus: String?
        let organizer: Bool?
        let isSelf: Bool?

        enum CodingKeys: String, CodingKey {
            case email, displayName, responseStatus, organizer
            case isSelf = "self"
        }
    }

    static func events(in calendar: GCalendar, from: Date, to: Date) async throws -> [CalEvent] {
        struct Page: Decodable {
            let items: [EventDTO]?
            let nextPageToken: String?
        }
        var result: [CalEvent] = []
        var pageToken: String?
        var pages = 0
        repeat {
            var query = [
                URLQueryItem(name: "timeMin", value: iso.string(from: from)),
                URLQueryItem(name: "timeMax", value: iso.string(from: to)),
                URLQueryItem(name: "singleEvents", value: "true"),
                URLQueryItem(name: "orderBy", value: "startTime"),
                URLQueryItem(name: "maxResults", value: "2500")
            ]
            if let pageToken { query.append(URLQueryItem(name: "pageToken", value: pageToken)) }
            let data = try await request(calendar.accountID, path: eventsPath(calendar), query: query)
            let page = try JSONDecoder().decode(Page.self, from: data)
            result += (page.items ?? []).compactMap { event($0, in: calendar) }
            pageToken = page.nextPageToken
            pages += 1
        } while pageToken != nil && pages < 10
        return result
    }

    /// Søk i én kalender. Google søker i tittel, beskrivelse, sted og deltakere.
    static func search(_ text: String, in calendar: GCalendar, from: Date, to: Date, limit: Int) async throws -> [CalEvent] {
        struct Page: Decodable { let items: [EventDTO]? }
        let query = [
            URLQueryItem(name: "q", value: text),
            URLQueryItem(name: "timeMin", value: iso.string(from: from)),
            URLQueryItem(name: "timeMax", value: iso.string(from: to)),
            URLQueryItem(name: "singleEvents", value: "true"),
            URLQueryItem(name: "orderBy", value: "startTime"),
            URLQueryItem(name: "maxResults", value: String(limit))
        ]
        let data = try await request(calendar.accountID, path: eventsPath(calendar), query: query)
        let page = try JSONDecoder().decode(Page.self, from: data)
        return (page.items ?? []).compactMap { event($0, in: calendar) }
    }

    /// Henter én hendelse (brukes for «hovedhendelsen» i en gjentakende serie). Gir også gjentakelsesreglene.
    static func get(_ eventID: String, in calendar: GCalendar) async throws -> (event: CalEvent, recurrence: [String]) {
        let data = try await request(calendar.accountID, path: eventsPath(calendar) + "/" + encode(eventID))
        let dto = try JSONDecoder().decode(EventDTO.self, from: data)
        guard let e = event(dto, in: calendar) else { throw CalendarAPIError.server("ugyldig svar") }
        return (e, dto.recurrence ?? [])
    }

    // MARK: Hendelser – endre

    /// Feltene for en hendelse, med valgfri start/slutt (brukes når hele serien flyttes)
    static func fields(for draft: EventDraft, start: Date, end: Date) -> [String: Any] {
        var body: [String: Any] = [
            "summary": draft.title.isEmpty ? "Ny hendelse" : draft.title,
            "location": draft.location,
            "description": draft.notes
        ]
        if draft.allDay {
            let first = CalendarMath.cal.startOfDay(for: start)
            let last = max(first, CalendarMath.cal.startOfDay(for: end))
            // PATCH slår sammen med det som ligger hos Google: tøm klokkeslettet eksplisitt,
            // ellers blir en hendelse med klokkeslett aldri gjort om til heldags (og omvendt)
            body["start"] = ["date": dateOnly.string(from: first), "dateTime": NSNull(), "timeZone": NSNull()]
            body["end"] = ["date": dateOnly.string(from: CalendarMath.add(.day, 1, to: last)),
                           "dateTime": NSNull(), "timeZone": NSNull()]
        } else {
            let realEnd = end > start ? end : start.addingTimeInterval(3600)
            body["start"] = ["dateTime": iso.string(from: start), "timeZone": TimeZone.current.identifier, "date": NSNull()]
            body["end"] = ["dateTime": iso.string(from: realEnd), "timeZone": TimeZone.current.identifier, "date": NSNull()]
        }
        // Varsel (0.9): standard, ingen eller et bestemt antall minutter før
        switch draft.alertMinutes {
        case nil: body["reminders"] = ["useDefault": true]
        case -1: body["reminders"] = ["useDefault": false, "overrides": [[String: Any]]()]
        case let m?: body["reminders"] = ["useDefault": false, "overrides": [["method": "popup", "minutes": m]]]
        }
        body["attendees"] = draft.attendees.map { a -> [String: Any] in
            var item: [String: Any] = ["email": a.email]
            if let name = a.name, !name.isEmpty { item["displayName"] = name }
            if let status = a.status { item["responseStatus"] = status }
            return item
        }
        // Vedlegg (2.12.2026): bare når skjemaet har dem, ellers røres de ikke
        if let vedlegg = draft.vedlegg {
            body["attachments"] = vedlegg.map { v -> [String: Any] in
                var a: [String: Any] = ["fileUrl": v.url.absoluteString, "title": v.tittel]
                if let m = v.mimeType { a["mimeType"] = m }
                if let i = v.ikon { a["iconLink"] = i.absoluteString }
                if let f = v.fileId { a["fileId"] = f }
                return a
            }
        }
        return body
    }

    static func create(_ fields: [String: Any], in calendar: GCalendar, send: Bool) async throws -> CalEvent {
        // Tomme felt (NSNull) trengs bare ved endring; ta dem bort for nye hendelser
        var fields = fields
        for key in ["start", "end"] {
            if let time = fields[key] as? [String: Any] { fields[key] = time.filter { !($0.value is NSNull) } }
        }
        let data = try await request(calendar.accountID, path: eventsPath(calendar),
                                     query: [sendUpdates(send), URLQueryItem(name: "supportsAttachments", value: "true")],
                                     method: "POST", body: try JSONSerialization.data(withJSONObject: fields))
        return try decodeEvent(data, in: calendar)
    }

    static func patch(_ eventID: String, in calendar: GCalendar, fields: [String: Any], send: Bool) async throws -> CalEvent {
        let data = try await request(calendar.accountID, path: eventsPath(calendar) + "/" + encode(eventID),
                                     query: [sendUpdates(send), URLQueryItem(name: "supportsAttachments", value: "true")],
                                     method: "PATCH", body: try JSONSerialization.data(withJSONObject: fields))
        return try decodeEvent(data, in: calendar)
    }

    static func delete(_ eventID: String, in calendar: GCalendar, send: Bool) async throws {
        _ = try await request(calendar.accountID, path: eventsPath(calendar) + "/" + encode(eventID),
                              query: [sendUpdates(send)], method: "DELETE")
    }

    /// Flytt til en annen kalender på samme Google-konto
    static func move(_ eventID: String, from source: GCalendar, to target: GCalendar, send: Bool) async throws -> CalEvent {
        let data = try await request(source.accountID,
                                     path: eventsPath(source) + "/" + encode(eventID) + "/move",
                                     query: [URLQueryItem(name: "destination", value: target.calendarID), sendUpdates(send)],
                                     method: "POST")
        return try decodeEvent(data, in: target)
    }

    // MARK: Hjelpere

    private static func sendUpdates(_ send: Bool) -> URLQueryItem {
        URLQueryItem(name: "sendUpdates", value: send ? "all" : "none")
    }

    private static func eventsPath(_ calendar: GCalendar) -> String {
        "/calendars/\(encode(calendar.calendarID))/events"
    }

    private static func decodeEvent(_ data: Data, in calendar: GCalendar) throws -> CalEvent {
        let dto = try JSONDecoder().decode(EventDTO.self, from: data)
        guard let event = event(dto, in: calendar) else { throw CalendarAPIError.server("ugyldig svar") }
        return event
    }

    private static func event(_ dto: EventDTO, in calendar: GCalendar) -> CalEvent? {
        guard dto.status != "cancelled", let s = dto.start, let e = dto.end else { return nil }
        let allDay = s.dateTime == nil
        guard let start = parse(s), let end = parse(e) else { return nil }
        let attendees = (dto.attendees ?? []).compactMap { a -> Attendee? in
            guard let email = a.email else { return nil }
            return Attendee(email: email, name: a.displayName, status: a.responseStatus,
                            organizer: a.organizer ?? false, isSelf: a.isSelf ?? false)
        }
        var varsel: Int? = nil
        if let r = dto.reminders, r.useDefault == false {
            varsel = (r.overrides ?? []).compactMap(\.minutes).min() ?? -1
        }
        let video = dto.conferenceData?.entryPoints?.first { $0.entryPointType == "video" }?.uri.flatMap(URL.init(string:))
            ?? dto.hangoutLink.flatMap(URL.init(string:))
            ?? CalEvent.videoLenke([dto.location, dto.description])
        return CalEvent(id: calendar.id + "|" + dto.id,
                        calendarKey: calendar.id,
                        eventID: dto.id,
                        title: dto.summary ?? "(Uten tittel)",
                        start: start, end: end, allDay: allDay,
                        location: dto.location,
                        notes: dto.description,
                        recurringEventID: dto.recurringEventId,
                        attendees: attendees,
                        alertMinutes: varsel,
                        videoURL: video,
                        vedlegg: dto.attachments.map { liste in
                            liste.compactMap { a -> Vedlegg? in
                                guard let u = a.fileUrl.flatMap(URL.init(string:)) else { return nil }
                                return Vedlegg(tittel: a.title ?? u.lastPathComponent, url: u, mimeType: a.mimeType,
                                               ikon: a.iconLink.flatMap(URL.init(string:)), fileId: a.fileId)
                            }
                        })
    }

    private static func parse(_ t: TimeDTO) -> Date? {
        if let dt = t.dateTime {
            return iso.date(from: dt) ?? isoFraction.date(from: dt)
        }
        if let d = t.date { return dateOnly.date(from: d) }
        return nil
    }

    private static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    private static let isoFraction: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let dateOnly: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private static func encode(_ id: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return id.addingPercentEncoding(withAllowedCharacters: allowed) ?? id
    }

    private static func request(_ accountID: UUID, path: String, query: [URLQueryItem] = [],
                                method: String = "GET", body: Data? = nil) async throws -> Data {
        guard var components = URLComponents(string: base + path) else { throw CalendarAPIError.server("ugyldig adresse") }
        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url else { throw CalendarAPIError.server("ugyldig adresse") }
        var request = URLRequest(url: url)
        request.httpMethod = method
        // Dårlig mobilnett skal ikke la kalenderen stå og vente et helt minutt (standard er 60 s)
        request.timeoutInterval = 20
        let token: String
        do {
            token = try await GoogleAuth.shared.accessToken(for: accountID)
        } catch GoogleAuthError.needsSignIn {
            throw CalendarAPIError.needsCalendarAccess
        }
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if (200..<300).contains(status) { return data }
        let text = String(data: data, encoding: .utf8) ?? ""
        if status == 401 || (status == 403 && (text.contains("insufficient") || text.contains("SCOPE"))) {
            throw CalendarAPIError.needsCalendarAccess
        }
        throw CalendarAPIError.server("HTTP \(status) " + String(text.prefix(160)))
    }
}
