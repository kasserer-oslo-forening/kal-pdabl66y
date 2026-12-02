import Foundation
import SwiftUI
import EventKit

// Data som bare Mac-appen henter i tillegg til den delte Store-en (lister, beskjeder, vær):
// gjøremål fra gjørelista, sparing, julegavearket, Home Assistant og kalenderen.
// Samme kilder som nettsiden, så alt er likt på alle enhetene.

struct Oppgave: Codable, Identifiable, Equatable {
    var id: String
    var t: String
    var p: String?
    var d: String?
    var dropped: Bool?
}

struct Festede: Codable, Equatable {
    var ids: [String] = []
    var hjem: Bool? = true
}

struct SparingData: Decodable, Equatable {
    struct Konto: Decodable, Identifiable, Equatable {
        var id: String
        var navn: String
        var saldo: Double
    }
    struct Punkt: Decodable, Identifiable, Equatable {
        var dato: String
        var sum: Double
        var kontoer: [String: Double]?
        var id: String { dato }
        var dag: Date { Dato.fraDag(dato) ?? Date() }
    }
    var kontoer: [Konto]
    var historikk: [Punkt]
    var total: Double { kontoer.reduce(0) { $0 + $1.saldo } }
}

struct Sparemal: Codable, Identifiable, Equatable {
    var id = UUID().uuidString.lowercased()
    var navn: String = ""
    /// Konto-id eller «alle»
    var konto: String = "alle"
    var belop: Double = 0
    /// «yyyy-MM-dd» eller nil
    var dato: String?
}

struct SparemalListe: Codable { var mal: [Sparemal] }

struct JulegaveRad: Identifiable, Equatable {
    var gruppe: String
    var navn: String
    var gave: String
    var kjopt: Bool
    var rad: Int
    var kol: Int
    var id: String { "\(rad)-\(kol)" }
}

struct HAEntitet: Decodable, Identifiable, Equatable {
    var id: String
    var state: String
    var navn: String
    var attr: [String: JSONValue]?

    var domene: String { String(id.split(separator: ".").first ?? "") }
    var utilgjengelig: Bool { state == "unavailable" || state == "unknown" }
    func tall(_ k: String) -> Double? { if case .n(let v)? = attr?[k] { return v }; return nil }
    func tekst(_ k: String) -> String? { if case .s(let v)? = attr?[k] { return v }; return nil }
}

extension JSONValue: Equatable {
    static func == (a: JSONValue, b: JSONValue) -> Bool {
        switch (a, b) {
        case (.s(let x), .s(let y)): return x == y
        case (.n(let x), .n(let y)): return x == y
        case (.b(let x), .b(let y)): return x == y
        case (.null, .null): return true
        case (.a(let x), .a(let y)): return x == y
        case (.o(let x), .o(let y)): return x == y
        default: return false
        }
    }
}

struct HAStandard: Codable, Equatable {
    var lys: [String]?
    var tesla: String?
    var musikk: String?
}

/// Tilstand for noe som hentes gjennom Edge-funksjonen (Home Assistant, julegavearket)
enum Kobling<T: Equatable>: Equatable {
    case henter
    case ikkeOppsatt
    case feil(String)
    case klar(T)
}

struct Hendelse: Identifiable, Equatable {
    var id: String
    var tittel: String
    var start: Date
    var slutt: Date
    var heldag: Bool
    var farge: Color
    var kalender: String
}

@MainActor
final class MacData: ObservableObject {
    static let shared = MacData()

    @Published var oppgaver: [Oppgave] = []
    @Published var festede = Festede()
    @Published var sparing: Kobling<SparingData> = .henter
    @Published var sparemal: [Sparemal] = []
    @Published var jul: Kobling<[JulegaveRad]> = .henter
    @Published var ha: Kobling<[HAEntitet]> = .henter
    @Published var haStandard = HAStandard()
    @Published var hendelser: [Hendelse] = []
    @Published var kalenderTilgang: Bool?
    @Published var melding: String?

    private let es = EKEventStore()

    // MARK: Henting

    func lastAlt() async {
        guard API.shared.isLoggedIn else { return }
        await lastInnstillinger()
        async let a: Void = lastOppgaver()
        async let b: Void = lastSparing()
        async let c: Void = lastHA()
        async let d: Void = lastJul()
        async let e: Void = lastKalender()
        _ = await (a, b, c, d, e)
    }

    func lastInnstillinger() async {
        guard let rader = try? await API.shared.hent([Innstilling].self, "hjem_innstillinger", query: [
            URLQueryItem(name: "select", value: "*"),
            URLQueryItem(name: "id", value: "in.(festede_oppgaver,ha-standard,sparemal)"),
        ]) else { return }
        for r in rader {
            switch r.id {
            case "festede_oppgaver": if let f = r.data.som(Festede.self), f != festede { festede = f }
            case "ha-standard": if let s = r.data.som(HAStandard.self), s != haStandard { haStandard = s }
            case "sparemal":
                if let m = r.data.som(SparemalListe.self), m.mal != sparemal { sparemal = m.mal }
            default: break
            }
        }
    }

    func lastOppgaver() async {
        var deler: [String] = []
        if !festede.ids.isEmpty {
            deler.append("id.in.(" + festede.ids.map { "\"\($0.replacingOccurrences(of: "\"", with: ""))\"" }.joined(separator: ",") + ")")
        }
        if festede.hjem != false { deler.append("and(p.eq.hjem,d.lte.\(Dato.idag))") }
        guard !deler.isEmpty else { oppgaver = []; return }
        do {
            let o = try await API.shared.hent([Oppgave].self, "tasks", query: [
                URLQueryItem(name: "select", value: "id,t,p,d,dropped"),
                URLQueryItem(name: "done", value: "eq.false"),
                URLQueryItem(name: "or", value: "(" + deler.joined(separator: ",") + ")"),
                URLQueryItem(name: "order", value: "d.asc.nullslast"),
            ]).filter { $0.dropped != true }
            if o != oppgaver { withAnimation(.snappy) { oppgaver = o } }
        } catch {}
    }

    /// Alle åpne oppgaver i gjørelista (for å feste dem på huben)
    func alleApneOppgaver() async -> [Oppgave] {
        (try? await API.shared.hent([Oppgave].self, "tasks", query: [
            URLQueryItem(name: "select", value: "id,t,p,d,dropped"),
            URLQueryItem(name: "done", value: "eq.false"),
            URLQueryItem(name: "dropped", value: "is.false"),
            URLQueryItem(name: "order", value: "d.asc.nullslast"),
            URLQueryItem(name: "limit", value: "500"),
        ])) ?? []
    }

    func lastSparing() async {
        do {
            let d = try await API.shared.rest("POST", "rpc/hjem_sparing", body: try JSONSerialization.data(withJSONObject: ["uker": 52]))
            let s = try JSONDecoder().decode(SparingData.self, from: d)
            if sparing != .klar(s) { sparing = .klar(s) }
        } catch {
            if case .klar = sparing { return }   // behold siste kjente tall uten nett
            sparing = .feil(error.localizedDescription)
        }
    }

    func lastHA() async {
        do {
            let d = try await API.shared.funksjon("ha-status")
            struct Svar: Decodable { var entiteter: [HAEntitet]?; var ikkeOppsatt: Bool? }
            let s = try JSONDecoder().decode(Svar.self, from: d)
            if s.ikkeOppsatt == true { ha = .ikkeOppsatt; return }
            let ny = Kobling.klar(s.entiteter ?? [])
            if ny != ha { ha = ny }
        } catch {
            if case .klar = ha { return }
            ha = .feil(error.localizedDescription)
        }
    }

    func lastJul() async {
        do {
            let d = try await API.shared.funksjon("julegaver")
            struct Svar: Decodable { var verdier: [[String]]?; var ikkeOppsatt: Bool?; var feil: String? }
            let s = try JSONDecoder().decode(Svar.self, from: d)
            if s.ikkeOppsatt == true { jul = .ikkeOppsatt; return }
            if let f = s.feil { jul = .feil(f); return }
            let ny = Kobling.klar(Self.tolkJul(s.verdier ?? []))
            if ny != jul { jul = ny }
        } catch {
            if case .klar = jul { return }
            jul = .feil(error.localizedDescription)
        }
    }

    /// Arket har én gruppe per tre kolonner: navn, gave, kjøpt (samme tolkning som nettsiden)
    static func tolkJul(_ v: [[String]]) -> [JulegaveRad] {
        guard let hode = v.first else { return [] }
        var ut: [JulegaveRad] = []
        for g in stride(from: 0, to: hode.count, by: 3) {
            let gruppe = hode[g]
            guard !gruppe.isEmpty else { continue }
            for r in 1..<max(1, v.count) {
                let rad = v[r]
                let celle = { (i: Int) -> String in i < rad.count ? rad[i] : "" }
                let navn = celle(g)
                guard !navn.isEmpty else { continue }
                ut.append(JulegaveRad(gruppe: gruppe, navn: navn, gave: celle(g + 1),
                                      kjopt: !celle(g + 2).trimmingCharacters(in: .whitespaces).isEmpty, rad: r + 1, kol: g + 3))
            }
        }
        return ut
    }

    func lastKalender() async {
        if EKEventStore.authorizationStatus(for: .event) == .notDetermined {
            _ = try? await es.requestFullAccessToEvents()
        }
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { kalenderTilgang = false; return }
        kalenderTilgang = true
        let start = Calendar.current.startOfDay(for: Date())
        let slutt = Calendar.current.date(byAdding: .day, value: 7, to: start)!
        let skjult = Set(UserDefaults.standard.stringArray(forKey: "skjulteKalendere") ?? [])
        let valgt = es.calendars(for: .event).filter { !skjult.contains($0.calendarIdentifier) }
        guard !valgt.isEmpty else { hendelser = []; return }
        let pred = es.predicateForEvents(withStart: start, end: slutt, calendars: valgt)
        let ny = es.events(matching: pred)
            .filter { $0.endDate > Date() || $0.isAllDay }
            .sorted { ($0.startDate, $0.isAllDay ? 0 : 1) < ($1.startDate, $1.isAllDay ? 0 : 1) }
            .map { Hendelse(id: ($0.eventIdentifier ?? UUID().uuidString) + $0.startDate.description, tittel: $0.title ?? "",
                            start: $0.startDate, slutt: $0.endDate, heldag: $0.isAllDay,
                            farge: Color(cgColor: $0.calendar.cgColor), kalender: $0.calendar.title) }
        if ny != hendelser { hendelser = ny }
    }

    var kalendere: [EKCalendar] {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return [] }
        return es.calendars(for: .event).sorted { $0.title < $1.title }
    }

    // MARK: Gjøremål

    func fullfor(_ o: Oppgave) async {
        withAnimation(.snappy) { oppgaver.removeAll { $0.id == o.id } }
        do {
            try await API.shared.oppdater("tasks", id: o.id, ["done": true, "done_at": Dato.iso()])
            melding = "«\(o.t)» er krysset av i gjørelista."
        } catch {
            melding = "Kunne ikke krysse av: \(error.localizedDescription)"
            await lastOppgaver()
        }
    }

    func fest(_ id: String, _ pa: Bool) async {
        var f = festede
        if pa { if !f.ids.contains(id) { f.ids.append(id) } } else { f.ids.removeAll { $0 == id } }
        festede = f
        await lagreInnstilling("festede_oppgaver", try? JSONEncoder().encode(f))
        await lastOppgaver()
    }

    func visHjemOppgaver(_ pa: Bool) async {
        festede.hjem = pa
        await lagreInnstilling("festede_oppgaver", try? JSONEncoder().encode(festede))
        await lastOppgaver()
    }

    // MARK: Sparing

    func lagreSparemal(_ m: [Sparemal]) async {
        sparemal = m
        await lagreInnstilling("sparemal", try? JSONEncoder().encode(SparemalListe(mal: m)))
    }

    /// Hvor mye kontoen (eller alle) har økt per måned de siste ca. tre månedene
    func trend(_ konto: String) -> Double {
        guard case .klar(let s) = sparing, s.historikk.count >= 2 else { return 0 }
        let h = s.historikk
        let siste = h[h.count - 1], tidl = h[max(0, h.count - 14)]
        let verdi = { (p: SparingData.Punkt) in konto == "alle" ? p.sum : (p.kontoer?[konto] ?? 0) }
        let dager = max(1, siste.dag.timeIntervalSince(tidl.dag) / 86400)
        return (verdi(siste) - verdi(tidl)) / dager * 30.44
    }

    func saldo(_ konto: String) -> Double {
        guard case .klar(let s) = sparing else { return 0 }
        return konto == "alle" ? s.total : (s.kontoer.first { $0.id == konto }?.saldo ?? 0)
    }

    // MARK: Julegaver

    func julKjopt(_ r: JulegaveRad, _ kjopt: Bool) async {
        if case .klar(var l) = jul, let i = l.firstIndex(of: r) {
            l[i].kjopt = kjopt
            withAnimation(.snappy) { jul = .klar(l) }
        }
        do { try await API.shared.funksjon("julegave-kjopt", ["rad": r.rad, "kol": r.kol, "kjopt": kjopt]) }
        catch { melding = "Kunne ikke oppdatere arket: \(error.localizedDescription)"; await lastJul() }
    }

    // MARK: Home Assistant

    func e(_ id: String?) -> HAEntitet? {
        guard let id, case .klar(let l) = ha else { return nil }
        return l.first { $0.id == id }
    }

    var alle: [HAEntitet] { if case .klar(let l) = ha { return l }; return [] }

    var lys: [HAEntitet] {
        let std = haStandard.lys ?? []
        if !std.isEmpty { return std.compactMap { e($0) } }
        return alle.filter { $0.domene == "light" && !$0.utilgjengelig }
    }
    var stovsuger: HAEntitet? { alle.first { $0.domene == "vacuum" } }
    var tesla: HAEntitet? { e(haStandard.tesla) ?? alle.first { $0.domene == "climate" && $0.id.range(of: "tesla|hvac|bil|model", options: .regularExpression) != nil } }
    var teslaBatteri: HAEntitet? { alle.first { $0.domene == "sensor" && $0.id.range(of: "battery_level", options: .regularExpression) != nil && $0.id.range(of: "tesla|blodstrupmoen|model", options: .regularExpression) != nil } }
    var musikk: HAEntitet? { e(haStandard.musikk) ?? alle.first { $0.domene == "media_player" && !$0.utilgjengelig } }
    var hoyttalere: [HAEntitet] { alle.filter { $0.domene == "media_player" && !$0.utilgjengelig } }
    var lydbok: HAEntitet? { e("script.lydbok") }

    func haKall(_ domene: String, _ tjeneste: String, _ data: [String: Any], oppdaterEtter: Double = 1.2) async {
        do {
            try await API.shared.funksjon("ha-tjeneste", ["domene": domene, "tjeneste": tjeneste, "data": data])
            try? await Task.sleep(for: .seconds(oppdaterEtter))
            await lastHA()
        } catch {
            melding = "Home Assistant: \(error.localizedDescription)"
        }
    }

    /// Viser endringen med en gang, før Home Assistant har svart
    func settLokalt(_ id: String, state: String) {
        guard case .klar(var l) = ha, let i = l.firstIndex(where: { $0.id == id }) else { return }
        l[i].state = state
        ha = .klar(l)
    }

    func veksleLys(_ x: HAEntitet) async {
        settLokalt(x.id, state: x.state == "on" ? "off" : "on")
        await haKall("light", "toggle", ["entity_id": x.id], oppdaterEtter: 0.8)
    }

    func alleLysAv() async {
        let pa = lys.filter { $0.state == "on" }
        for x in pa { settLokalt(x.id, state: "off") }
        guard !pa.isEmpty else { return }
        await haKall("light", "turn_off", ["entity_id": pa.map(\.id)])
    }

    func lydbok(_ handling: String) async {
        await haKall("script", "turn_on", ["entity_id": "script.lydbok", "variables": ["handling": handling]], oppdaterEtter: 2)
    }

    // MARK: Felles

    private func lagreInnstilling(_ id: String, _ data: Data?) async {
        guard let data, let obj = try? JSONSerialization.jsonObject(with: data) else { return }
        do {
            let body = try JSONSerialization.data(withJSONObject: ["id": id, "data": obj, "updated_at": Dato.iso()])
            try await API.shared.rest("POST", "hjem_innstillinger", query: [URLQueryItem(name: "on_conflict", value: "id")],
                                      body: body, prefer: "resolution=merge-duplicates,return=minimal")
        } catch {
            melding = "Kunne ikke lagre: \(error.localizedDescription)"
        }
    }
}
