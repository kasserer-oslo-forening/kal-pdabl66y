import Foundation
import SwiftUI
import Security
#if os(iOS)
import UIKit
import WidgetKit
#else
import AppKit
#endif

@MainActor
final class Store: ObservableObject {
    /// Én felles Store for appen og Siri/Snarveier.
    static let shared = Store()
    @Published var innlogget = API.shared.isLoggedIn
    @Published var liste: [ListeRad] = [] { didSet { publiserWidget() } }
    @Published var beskjeder: [Beskjed] = [] { didSet { publiserWidget() } }
    @Published var sted: Sted?
    @Published var vaer: Vaer?
    @Published var feil: String?
    @Published var lastet = false
    /// Når siste vellykkede henting var (vises når enheten er uten nett).
    @Published var oppdatert: Date?
    /// Satt når siste forsøk på å hente feilet (uten nett eller får ikke kontakt).
    @Published var frakoblet: String?
    /// Endringer som venter på nett.
    @Published private(set) var ventende: [VentendeEndring] = []

    /// Hvem som bruker denne enheten («Tor» eller «Elisabeth»).
    @Published var hvem: String = UserDefaults.standard.string(forKey: "hvem") ?? "Tor" {
        didSet {
            UserDefaults.standard.set(hvem, forKey: "hvem")
            Task { await Varsler.shared.oppdater() }   // varslene følger den som bruker enheten
        }
    }
    /// «auto» eller «vegg». Veggskjerm holder skjermen på.
    @Published var visning: String = UserDefaults.standard.string(forKey: "visning") ?? "auto" {
        didSet { UserDefaults.standard.set(visning, forKey: "visning"); oppdaterSkjermlas() }
    }
    var erVegg: Bool { visning == "vegg" }

    init() {
        if let d = UserDefaults.standard.data(forKey: "vaer"), let v = try? JSONDecoder().decode(Vaer.self, from: d) { vaer = v }
        if let c = HjemCache.les() {
            liste = c.liste; beskjeder = c.beskjeder; sted = c.sted; oppdatert = c.oppdatert; ventende = c.ventende
            lastet = true
        }
    }

    private func lagreCache() {
        HjemCache(liste: liste, beskjeder: beskjeder, sted: sted, oppdatert: oppdatert ?? .distantPast, ventende: ventende).skriv()
    }

    // MARK: Uten nett

    /// Legger endringen i køen (på disk) og prøver å sende den med en gang.
    private func iKo(_ e: VentendeEndring) async {
        ventende.append(e)
        lagreCache()
        await sendVentende()
    }

    /// Sender det som venter, i rekkefølge. Stopper ved første feil som skyldes nett.
    private var sender = false
    func sendVentende() async {
        guard !sender else { return }
        sender = true
        defer { sender = false }
        while let e = ventende.first {
            do {
                let felter = e.felter.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
                switch e.art {
                case .settInn:
                    let body = try JSONSerialization.data(withJSONObject: felter)
                    try await API.shared.rest("POST", e.tabell, query: [URLQueryItem(name: "on_conflict", value: "id")], body: body,
                                              prefer: "resolution=ignore-duplicates,return=minimal")
                case .oppdater:
                    try await API.shared.oppdater(e.tabell, id: e.radId, felter)
                case .slett:
                    try await API.shared.slett(e.tabell, id: e.radId)
                }
                ventende.removeAll { $0.id == e.id }
                lagreCache()
            } catch APIError.notLoggedIn {
                innlogget = false; return
            } catch let u as URLError {
                frakoblet = Self.frakobletTekst(u); return
            } catch {
                // Feil som ikke skyldes nett (f.eks. raden er slettet et annet sted): hopp over, så køen ikke låser seg.
                ventende.removeAll { $0.id == e.id }
                lagreCache()
                feil = "En endring kunne ikke lagres: \(error.localizedDescription)"
            }
        }
    }

    private static func frakobletTekst(_ e: URLError) -> String {
        switch e.code {
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff: return "Uten nett"
        default: return "Får ikke kontakt"
        }
    }

    private static func json(_ v: some Encodable) -> Data? { try? JSONEncoder().encode(v) }
    private static func jsonFelter(_ d: [String: Any]) -> Data? { try? JSONSerialization.data(withJSONObject: d) }

    func oppdaterSkjermlas() {
        #if os(iOS)
        UIApplication.shared.isIdleTimerDisabled = erVegg
        #endif
    }

    /// Om appen er i forgrunnen (beskjeder merkes som sett bare da)
    private var appAktiv: Bool {
        #if os(iOS)
        UIApplication.shared.applicationState == .active
        #else
        NSApplication.shared.isActive
        #endif
    }

    // MARK: Lasting

    /// Skriver handlelista, «husk i dag» og siste beskjed til widgeten når noe endrer seg.
    private func publiserWidget() {
        #if os(iOS)
        let idag = Dato.idag
        var d = HjemWidgetData()
        d.handle = liste.filter { $0.liste == "handle" && !$0.done }.sorted { $0.created_at < $1.created_at }.map(\.tekst)
        d.huske = liste.filter { $0.liste == "huske" && !$0.done && ($0.frist ?? "9") <= idag }.map(\.tekst)
        if let b = beskjeder.first { d.beskjed = b.tekst?.isEmpty == false ? b.tekst : "Tegning"; d.beskjedFra = b.fra }
        guard d != HjemWidgetData.les(), let data = try? JSONEncoder().encode(d) else { return }
        HjemWidgetData.skriv(data)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }

    func last() async {
        guard innlogget else { return }
        await sendVentende()
        do {
            async let l: [ListeRad] = API.shared.hent([ListeRad].self, "hjem_liste", query: [
                URLQueryItem(name: "select", value: "*"),
                URLQueryItem(name: "or", value: "(done.eq.false,done_at.gte.\(Dato.iso(Date().addingTimeInterval(-6 * 3600))))"),
                URLQueryItem(name: "order", value: "created_at"),
            ])
            async let b: [Beskjed] = API.shared.hent([Beskjed].self, "hjem_beskjed", query: [
                URLQueryItem(name: "select", value: "*"),
                URLQueryItem(name: "arkivert", value: "eq.false"),
                URLQueryItem(name: "order", value: "created_at.desc"),
                URLQueryItem(name: "limit", value: "20"),
            ])
            async let i: [Innstilling] = API.shared.hent([Innstilling].self, "hjem_innstillinger", query: [URLQueryItem(name: "select", value: "*")])
            let (nyL0, nyB0, nyI) = try await (l, b, i)
            // Det som fortsatt venter på å bli sendt, skal ikke forsvinne fra skjermen.
            let (nyL, nyB) = medVentende(nyL0, nyB0)
            if nyL != liste { withAnimation(.snappy) { liste = nyL } }
            if nyB != beskjeder { withAnimation(.snappy) { beskjeder = nyB } }
            sted = nyI.first(where: { $0.id == "sted" })?.data.som(Sted.self) ?? sted
            lastet = true
            oppdatert = Date()
            frakoblet = nil
            lagreCache()
            await hentVaer()
            await markerSett()
        } catch APIError.notLoggedIn {
            innlogget = false
        } catch is CancellationError {
        } catch let e as URLError where e.code == .cancelled {
        } catch let e as URLError {
            frakoblet = Self.frakobletTekst(e)
        } catch {
            frakoblet = "Får ikke kontakt"
            if !lastet { feil = error.localizedDescription }
        }
    }

    private func medVentende(_ l: [ListeRad], _ b: [Beskjed]) -> ([ListeRad], [Beskjed]) {
        var l = l, b = b
        for e in ventende {
            switch (e.art, e.tabell) {
            case (.settInn, "hjem_liste"): if !l.contains(where: { $0.id == e.radId }), let r = liste.first(where: { $0.id == e.radId }) { l.append(r) }
            case (.settInn, "hjem_beskjed"): if !b.contains(where: { $0.id == e.radId }), let r = beskjeder.first(where: { $0.id == e.radId }) { b.insert(r, at: 0) }
            case (.oppdater, "hjem_liste"): if let i = l.firstIndex(where: { $0.id == e.radId }), let r = liste.first(where: { $0.id == e.radId }) { l[i] = r }
            case (.slett, "hjem_liste"): l.removeAll { $0.id == e.radId }
            case (.oppdater, "hjem_beskjed"): b.removeAll { $0.id == e.radId }   // eneste oppdatering er arkivering
            default: break
            }
        }
        return (l, b)
    }

    func hentVaer(tving: Bool = false) async {
        guard let sted else { return }
        if !tving, let v = vaer, abs(v.lat - sted.lat) < 0.001, abs(v.lon - sted.lon) < 0.001, Date().timeIntervalSince(v.hentet) < 15 * 60 { return }
        do {
            let v = try await VaerTjeneste.hent(lat: sted.lat, lon: sted.lon)
            vaer = v
            if let d = try? JSONEncoder().encode(v) { UserDefaults.standard.set(d, forKey: "vaer") }
        } catch {}
    }

    func settPosisjon() async {
        do {
            let l = try await Posisjon().hent()
            let s = Sted(lat: (l.coordinate.latitude * 10000).rounded() / 10000, lon: (l.coordinate.longitude * 10000).rounded() / 10000, navn: "Hjemme")
            let body = try JSONSerialization.data(withJSONObject: ["id": "sted", "data": ["lat": s.lat, "lon": s.lon, "navn": s.navn ?? "Hjemme"], "updated_at": Dato.iso()])
            try await API.shared.rest("POST", "hjem_innstillinger", query: [URLQueryItem(name: "on_conflict", value: "id")], body: body, prefer: "resolution=merge-duplicates,return=minimal")
            sted = s
            await hentVaer(tving: true)
        } catch {
            feil = error.localizedDescription
        }
    }

    // MARK: Lister

    func leggTil(_ tekst: String, liste type: String, frist: String?) async {
        let t = tekst.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        let ny = NyListeRad(liste: type, tekst: t, frist: type == "huske" ? frist : nil, laget_av: hvem)
        let rad = ListeRad(id: ny.id, liste: ny.liste, tekst: ny.tekst, frist: ny.frist, hvem: nil, done: false, done_at: nil,
                           laget_av: ny.laget_av, created_at: Dato.iso())
        withAnimation(.snappy) { liste.append(rad) }
        await iKo(VentendeEndring(art: .settInn, tabell: "hjem_liste", radId: ny.id, felter: Self.json(ny)))
    }

    func veksle(_ r: ListeRad) async {
        guard let i = liste.firstIndex(where: { $0.id == r.id }) else { return }
        let ny = !liste[i].done
        let tid = ny ? Dato.iso() : nil
        withAnimation(.snappy) { liste[i].done = ny; liste[i].done_at = tid }
        await iKo(VentendeEndring(art: .oppdater, tabell: "hjem_liste", radId: r.id,
                                  felter: Self.jsonFelter(["done": ny, "done_at": tid.map { $0 as Any } ?? NSNull(), "updated_at": Dato.iso()])))
    }

    /// Raden som nettopp ble slettet; angre-boblen vises mens den står her (Tor 1.12.2026: angre-boble, ikke risting)
    @Published var angreRad: ListeRad?

    func slett(_ r: ListeRad) async {
        withAnimation(.snappy) { liste.removeAll { $0.id == r.id }; angreRad = r }
        try? await Task.sleep(for: .seconds(6))
        guard angreRad?.id == r.id else { return }   // angret, eller en ny sletting har tatt over
        withAnimation(.snappy) { angreRad = nil }
        await iKo(VentendeEndring(art: .slett, tabell: "hjem_liste", radId: r.id))
    }

    func angreSletting() {
        guard let r = angreRad else { return }
        withAnimation(.snappy) { angreRad = nil; if !liste.contains(where: { $0.id == r.id }) { liste.append(r) } }
    }

    // MARK: Beskjeder

    func erTilMeg(_ b: Beskjed) -> Bool {
        if erVegg { return false }
        return b.til == hvem || (b.til == "Alle" && b.fra != hvem)
    }

    func send(fra: String, til: String, tekst: String?, tegning: Tegning?) async -> Bool {
        let ny = NyBeskjed(fra: fra, til: til, tekst: tekst, tegning: tegning)
        let b = Beskjed(id: ny.id, fra: fra, til: til, tekst: tekst, tegning: tegning, sett_at: nil, arkivert: false, created_at: Dato.iso())
        withAnimation(.snappy) { beskjeder.insert(b, at: 0) }
        await iKo(VentendeEndring(art: .settInn, tabell: "hjem_beskjed", radId: ny.id, felter: Self.json(ny)))
        return true
    }

    func fjern(_ b: Beskjed) async {
        withAnimation(.snappy) { beskjeder.removeAll { $0.id == b.id } }
        await iKo(VentendeEndring(art: .oppdater, tabell: "hjem_beskjed", radId: b.id, felter: Self.jsonFelter(["arkivert": true, "updated_at": Dato.iso()])))
    }

    /// Merker beskjeder til meg som sett etter noen sekunder i forgrunnen.
    private func markerSett() async {
        let ids = beskjeder.filter { $0.sett_at == nil && erTilMeg($0) }.map(\.id)
        guard !ids.isEmpty, appAktiv else { return }
        try? await Task.sleep(for: .seconds(4))
        guard appAktiv else { return }
        let naa = Dato.iso()
        for id in ids {
            try? await API.shared.oppdater("hjem_beskjed", id: id, ["sett_at": naa, "updated_at": naa])
        }
    }

    func loggUt() {
        API.shared.signOut()
        innlogget = false
        liste = []; beskjeder = []; ventende = []; oppdatert = nil
        HjemCache.slett()
    }
}

// MARK: - Felles med widgeten (samme definisjon ligger i HjemWidgets/HjemWidgets.swift og Hjem/Store.swift – hold dem like)

struct HjemWidgetData: Codable, Equatable {
    var handle: [String] = []
    var huske: [String] = []
    var beskjed: String?
    var beskjedFra: String?
    /// Lagres i en egen delt nøkkelring-gruppe (bare denne enheten), ikke i en app-gruppe:
    /// appen signeres i skyen ved opplasting, og det tåler ikke app-grupper (1.12.2026).
    static let gruppe = "58JTXHRBED.no.sparhell.hjem.widget"
    private static var sok: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "no.sparhell.hjem.widget",
         kSecAttrAccount as String: "widget", kSecAttrAccessGroup as String: gruppe]
    }
    static func lesData() -> Data? {
        var q = sok; q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        var r: AnyObject?
        return SecItemCopyMatching(q as CFDictionary, &r) == errSecSuccess ? r as? Data : nil
    }
    static func skriv(_ d: Data) {
        let st = SecItemUpdate(sok as CFDictionary, [kSecValueData as String: d] as CFDictionary)
        if st == errSecItemNotFound {
            var q = sok; q[kSecValueData as String] = d; q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            SecItemAdd(q as CFDictionary, nil)
        }
    }
    static func les() -> HjemWidgetData {
        guard let d = lesData(),
              let v = try? JSONDecoder().decode(HjemWidgetData.self, from: d) else { return HjemWidgetData() }
        return v
    }
}
