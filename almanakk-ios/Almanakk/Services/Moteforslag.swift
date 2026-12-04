import Foundation

/// Møteforslag som Doodle (Tor 2.12.2026).
///
/// Tor velger tider i Almanakk. Tidene holdes av i kalenderen hans («Holdt av: …»), og mottakerne svarer
/// Ja/Kanskje/Nei på nettsiden `almanakk/forslag/?t=<token>` uten innlogging (virker uansett om de bruker
/// Google, Outlook eller iCloud). Når Tor velger tiden, lages møtet i Google med invitasjon til alle som
/// har oppgitt e-post, holdene fjernes, og nettsiden viser den valgte tiden med «Legg til i kalender».
///
/// Data: Supabase-tabellene `mote_forslag`, `mote_forslag_tider` og `mote_forslag_svar` (RLS `owner_all`).
/// Mottakerne når bare funksjonene `mf_hent` og `mf_svar`, og bare med token fra lenken.
struct Moteforslag: Identifiable, Codable, Hashable {
    struct Tid: Identifiable, Codable, Hashable {
        let id: UUID
        var start: Date
        var slutt: Date
        var hold: String?
        var holdKalender: String?
        enum CodingKeys: String, CodingKey { case id, start, slutt, hold, holdKalender = "hold_kalender" }
    }
    struct Svar: Identifiable, Codable, Hashable {
        let id: UUID
        var navn: String
        var epost: String?
        var svar: [String: String]
        var kommentar: String?
        var oppdatert: Date
    }
    struct Invitert: Codable, Hashable {
        var epost: String
        var navn: String?
    }

    let id: UUID
    var token: String
    var tittel: String
    var beskrivelse: String?
    var sted: String?
    var varighetMin: Int
    var arrangor: String?
    var kalender: String?
    var status: String
    var valgtTid: UUID?
    var hendelse: String?
    var frist: Date?
    var inviterte: [Invitert]
    var opprettet: Date
    var oppdatert: Date
    var tider: [Tid]
    var svar: [Svar]

    enum CodingKeys: String, CodingKey {
        case id, token, tittel, beskrivelse, sted, arrangor, kalender, status, hendelse, frist, inviterte, opprettet, oppdatert, tider, svar
        case varighetMin = "varighet_min", valgtTid = "valgt_tid"
    }

    static let nettside = "https://torsparhell.github.io/kal-pdabl66y/almanakk/forslag/"
    var lenke: URL { URL(string: Self.nettside + "?t=" + token)! }

    var åpen: Bool { status == "apen" }
    var avgjort: Bool { status == "avgjort" }
    var valgt: Tid? { tider.first { $0.id == valgtTid } }
    var sorterteTider: [Tid] { tider.sorted { $0.start < $1.start } }

    func telling(_ tid: Tid) -> (ja: Int, kanskje: Int, nei: Int) {
        var ja = 0, kanskje = 0, nei = 0
        for s in svar {
            switch s.svar[tid.id.uuidString.lowercased()] ?? s.svar[tid.id.uuidString] {
            case "ja": ja += 1
            case "kanskje": kanskje += 1
            case "nei": nei += 1
            default: break
            }
        }
        return (ja, kanskje, nei)
    }

    func svar(_ s: Svar, på tid: Tid) -> String? {
        s.svar[tid.id.uuidString.lowercased()] ?? s.svar[tid.id.uuidString]
    }

    /// Tiden med flest ja (kanskje teller en halv), nil når ingen har svart
    var beste: Tid? {
        let poeng = tider.map { t -> (Tid, Double) in let c = telling(t); return (t, Double(c.ja) + Double(c.kanskje) / 2) }
        guard let m = poeng.max(by: { $0.1 < $1.1 }), m.1 > 0 else { return nil }
        return m.0
    }

    var statusTekst: String {
        switch status {
        case "avgjort": return "Avgjort"
        case "avlyst": return "Avlyst"
        default: return svar.isEmpty ? "Venter på svar" : "\(svar.count) har svart"
        }
    }
}

/// Et nytt møteforslag fra skjemaet
struct NyttMoteforslag {
    var tittel = ""
    var beskrivelse = ""
    var sted = ""
    var varighetMin = 60
    var kalenderKey = ""
    var tider: [DateInterval] = []
    var inviterte: [Attendee] = []
    var frist: Date?
    var holdAv = true
}

@MainActor
final class MoteforslagStore: ObservableObject {
    static let shared = MoteforslagStore()

    @Published private(set) var forslag: [Moteforslag] = []
    @Published private(set) var laster = false
    @Published var feil: String?

    var åpne: [Moteforslag] { forslag.filter(\.åpen) }

    enum Feil: LocalizedError {
        case ikkeInnlogget, server(Int, String)
        var errorDescription: String? {
            switch self {
            case .ikkeInnlogget: return "Logg inn under Innstillinger → Synk for å bruke møteforslag (samme konto som Gjøreliste)."
            case .server(let k, let t): return "Møteforslag: HTTP \(k) \(t.prefix(140))"
            }
        }
    }

    // MARK: Hente

    func hent() async {
        guard AlmanakkSynk.shared.innloggetSom != nil else { forslag = []; return }
        laster = true
        defer { laster = false }
        do {
            let data = try await request("mote_forslag?select=*,tider:mote_forslag_tider(*),svar:mote_forslag_svar(id,navn,epost,svar,kommentar,oppdatert)&order=opprettet.desc&limit=200")
            forslag = try Self.decoder.decode([Moteforslag].self, from: data)
            feil = nil
        } catch {
            feil = ErrorText.describe(error)
        }
    }

    // MARK: Opprette

    /// Lager forslaget, holder av tidene i kalenderen og gir forslaget tilbake (med lenken)
    func opprett(_ ny: NyttMoteforslag, calendar: CalendarStore) async throws -> Moteforslag {
        let synk = AlmanakkSynk.shared
        let arrangør = calendar.calendar(ny.kalenderKey).flatMap { cal in calendar.googleAccounts.first { $0.id == cal.accountID } }
        var rad: [String: Any] = [
            "tittel": ny.tittel.trimmingCharacters(in: .whitespaces),
            "beskrivelse": ny.beskrivelse,
            "sted": ny.sted,
            "varighet_min": ny.varighetMin,
            "arrangor": arrangør.map { $0.displayName.isEmpty ? "Tor Sparhell" : $0.displayName } ?? "Tor Sparhell",
            "inviterte": ny.inviterte.map { a -> [String: Any] in
                var d: [String: Any] = ["epost": a.email]
                if let n = a.name, !n.isEmpty { d["navn"] = n }
                return d
            }
        ]
        if let k = synk.serverNøkkel(ny.kalenderKey) { rad["kalender"] = k }
        if let frist = ny.frist { rad["frist"] = Self.iso.string(from: frist) }
        let data = try await request("mote_forslag", method: "POST", body: rad, prefer: "return=representation")
        guard let laget = (try JSONSerialization.jsonObject(with: data) as? [[String: Any]])?.first,
              let id = laget["id"] as? String, let token = laget["token"] as? String else {
            throw Feil.server(0, "fikk ikke forslaget tilbake")
        }
        let lenke = Moteforslag.nettside + "?t=" + token

        // Hold av tidene i kalenderen, så de ikke blir tatt mens folk svarer
        var tider: [[String: Any]] = []
        let mål = calendar.calendar(ny.kalenderKey) ?? calendar.defaultCalendar
        for t in ny.tider.sorted(by: { $0.start < $1.start }) {
            // Alle radene må ha de samme feltene (PostgREST), også når de er tomme
            var tid: [String: Any] = ["forslag": id, "start": Self.iso.string(from: t.start), "slutt": Self.iso.string(from: t.end),
                                      "hold": NSNull(), "hold_kalender": NSNull()]
            if ny.holdAv, let mål {
                let utkast = EventDraft(title: "Holdt av: " + ny.tittel, start: t.start, end: t.end, allDay: false,
                                        location: ny.sted,
                                        notes: "Foreslått tid i et møteforslag. Fjernes når tiden er bestemt.\n\nSvar: " + lenke)
                if let lagetID = try? await calendar.save(utkast, in: mål, scope: .all, send: false),
                   let hendelse = calendar.event(lagetID), !lagetID.hasPrefix("lokal-") {
                    tid["hold"] = hendelse.eventID
                    if let k = synk.serverNøkkel(mål.id) { tid["hold_kalender"] = k }
                }
            }
            tider.append(tid)
        }
        if !tider.isEmpty {
            _ = try await request("mote_forslag_tider", method: "POST", body: tider)
        }
        await hent()
        guard let f = forslag.first(where: { $0.id.uuidString.lowercased() == id.lowercased() }) else {
            throw Feil.server(0, "fant ikke forslaget etter at det ble laget")
        }
        return f
    }

    // MARK: Avgjøre, avlyse, slette

    /// Lager møtet i Google på den valgte tiden, inviterer alle med e-post og fjerner holdene
    func avgjør(_ f: Moteforslag, tid: Moteforslag.Tid, calendar: CalendarStore, send: Bool) async throws -> String? {
        let mål = f.kalender.flatMap { AlmanakkSynk.shared.lokalNøkkel($0) }.flatMap { calendar.calendar($0) }
            ?? calendar.defaultCalendar
        guard let mål else { throw Feil.server(0, "fant ingen kalender å lage møtet i") }
        let mine = Set(calendar.googleAccounts.map { $0.email.lowercased() })
        var sett = Set<String>()
        var gjester: [Attendee] = []
        for i in f.inviterte where !mine.contains(i.epost.lowercased()) && sett.insert(i.epost.lowercased()).inserted {
            gjester.append(Attendee(email: i.epost, name: i.navn))
        }
        for s in f.svar {
            guard let e = s.epost, !e.isEmpty, !mine.contains(e.lowercased()), f.svar(s, på: tid) != "nei",
                  sett.insert(e.lowercased()).inserted else { continue }
            gjester.append(Attendee(email: e, name: s.navn))
        }
        // Først holdet på den valgte tiden, så det ikke blir to hendelser
        await fjernHold(f, calendar: calendar)
        let utkast = EventDraft(title: f.tittel, start: tid.start, end: tid.slutt, allDay: false,
                                location: f.sted ?? "", notes: f.beskrivelse ?? "", attendees: gjester)
        let id = try await calendar.save(utkast, in: mål, scope: .all, send: send && !gjester.isEmpty)
        var rad: [String: Any] = ["status": "avgjort", "valgt_tid": tid.id.uuidString, "oppdatert": Self.iso.string(from: Date())]
        if let id, let e = calendar.event(id) { rad["hendelse"] = e.eventID }
        _ = try await request("mote_forslag?id=eq." + f.id.uuidString, method: "PATCH", body: rad)
        await hent()
        return id
    }

    func avlys(_ f: Moteforslag, calendar: CalendarStore) async throws {
        await fjernHold(f, calendar: calendar)
        _ = try await request("mote_forslag?id=eq." + f.id.uuidString, method: "PATCH",
                              body: ["status": "avlyst", "oppdatert": Self.iso.string(from: Date())])
        await hent()
    }

    func slett(_ f: Moteforslag, calendar: CalendarStore) async throws {
        if f.åpen { await fjernHold(f, calendar: calendar) }
        _ = try await request("mote_forslag?id=eq." + f.id.uuidString, method: "DELETE")
        await hent()
    }

    /// Fjerner «Holdt av»-hendelsene fra kalenderen (de som alt er slettet for hånd, hoppes over)
    private func fjernHold(_ f: Moteforslag, calendar: CalendarStore) async {
        for t in f.tider {
            guard let hold = t.hold,
                  let key = t.holdKalender.flatMap({ AlmanakkSynk.shared.lokalNøkkel($0) }) ?? calendar.defaultCalendar?.id else { continue }
            let e = calendar.event(key + "|" + hold) ?? CalEvent(id: key + "|" + hold, calendarKey: key, eventID: hold, title: "",
                                                                 start: t.start, end: t.slutt, allDay: false)
            try? await calendar.delete(e, scope: .this, send: false)
        }
        // Holdene er borte: tøm feltet så de ikke prøves slettet igjen
        _ = try? await request("mote_forslag_tider?forslag=eq." + f.id.uuidString, method: "PATCH", body: ["hold": NSNull()])
    }

    // MARK: Ledige tider

    /// Foreslår ledige tider de neste dagene innenfor arbeidstiden, unna hendelsene i kalenderne som vises.
    /// Heldagshendelser (reiser, bursdager) teller ikke som opptatt; nattevakter og andre tider gjør det.
    static func ledigeTider(varighetMin: Int, fra: Date = Date(), dager: Int = 14, fraKl: Int = 8, tilKl: Int = 16,
                            hverdager: Bool = true, antall: Int = 6, calendar: CalendarStore) -> [DateInterval] {
        let cal = CalendarMath.cal
        let lengde = TimeInterval(varighetMin * 60)
        var ut: [DateInterval] = []
        var dag = cal.startOfDay(for: CalendarMath.add(.day, 1, to: fra))
        for _ in 0..<dager {
            defer { dag = CalendarMath.add(.day, 1, to: dag) }
            let ukedag = cal.component(.weekday, from: dag)
            if hverdager && (ukedag == 1 || ukedag == 7) { continue }
            let opptatt = calendar.events(on: dag).filter { !$0.allDay }.map { DateInterval(start: $0.start, end: max($0.end, $0.start)) }
            var funnet: [DateInterval] = []
            var t = cal.date(bySettingHour: fraKl, minute: 0, second: 0, of: dag) ?? dag
            let grense = cal.date(bySettingHour: tilKl, minute: 0, second: 0, of: dag) ?? dag
            while t.addingTimeInterval(lengde) <= grense {
                let forslag = DateInterval(start: t, duration: lengde)
                let ledig = !opptatt.contains { $0.start < forslag.end && $0.end > forslag.start }
                // Høyst to forslag per dag, ett før og ett etter lunsj
                if ledig, funnet.isEmpty || (cal.component(.hour, from: t) >= 12 && cal.component(.hour, from: funnet[0].start) < 12) {
                    funnet.append(forslag)
                    if funnet.count == 2 { break }
                    t = max(t.addingTimeInterval(lengde), cal.date(bySettingHour: 12, minute: 0, second: 0, of: dag) ?? t)
                    continue
                }
                t = t.addingTimeInterval(1800)
            }
            ut += funnet
            if ut.count >= antall { break }
        }
        return Array(ut.prefix(antall))
    }

    // MARK: Nettverk

    private func request(_ sti: String, method: String = "GET", body: Any? = nil, prefer: String? = nil) async throws -> Data {
        guard let tilgang = await AlmanakkSynk.shared.tilgang() else { throw Feil.ikkeInnlogget }
        var r = URLRequest(url: URL(string: AlmanakkSynk.supabaseURL + "/rest/v1/" + sti)!)
        r.httpMethod = method
        r.timeoutInterval = 20
        r.setValue(AlmanakkSynk.nokkel, forHTTPHeaderField: "apikey")
        r.setValue("Bearer " + tilgang, forHTTPHeaderField: "Authorization")
        if let body {
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        if let prefer { r.setValue(prefer, forHTTPHeaderField: "Prefer") }
        let (data, svar) = try await URLSession.shared.data(for: r)
        let kode = (svar as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(kode) else { throw Feil.server(kode, String(data: data, encoding: .utf8) ?? "") }
        return data
    }

    static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    /// Supabase gir tider med mikrosekunder («2026-12-03T11:46:04.232762+00:00»)
    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .custom { dec in
            let s = try dec.singleValueContainer().decode(String.self)
            var t = s.replacingOccurrences(of: " ", with: "T")
            if let punktum = t.firstIndex(of: "."),
               let slutt = t[punktum...].firstIndex(where: { $0 == "+" || $0 == "-" || $0 == "Z" }) {
                t.removeSubrange(punktum..<slutt)
            }
            if t.range(of: #"[+-]\d\d$"#, options: .regularExpression) != nil { t += ":00" }
            let f = ISO8601DateFormatter()
            f.formatOptions = [.withInternetDateTime]
            if let dato = f.date(from: t) { return dato }
            throw DecodingError.dataCorrupted(.init(codingPath: dec.codingPath, debugDescription: "Ugyldig tid: \(s)"))
        }
        return d
    }()
}
