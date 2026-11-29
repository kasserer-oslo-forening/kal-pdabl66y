import Foundation
import SwiftUI
import UIKit

@MainActor
final class Store: ObservableObject {
    @Published var innlogget = API.shared.isLoggedIn
    @Published var liste: [ListeRad] = []
    @Published var beskjeder: [Beskjed] = []
    @Published var sted: Sted?
    @Published var vaer: Vaer?
    @Published var feil: String?
    @Published var lastet = false

    /// Hvem som bruker denne enheten («Tor» eller «Elisabeth»).
    @Published var hvem: String = UserDefaults.standard.string(forKey: "hvem") ?? "Tor" {
        didSet { UserDefaults.standard.set(hvem, forKey: "hvem") }
    }
    /// «auto» eller «vegg». Veggskjerm holder skjermen på.
    @Published var visning: String = UserDefaults.standard.string(forKey: "visning") ?? "auto" {
        didSet { UserDefaults.standard.set(visning, forKey: "visning"); oppdaterSkjermlas() }
    }
    var erVegg: Bool { visning == "vegg" }

    init() {
        if let d = UserDefaults.standard.data(forKey: "vaer"), let v = try? JSONDecoder().decode(Vaer.self, from: d) { vaer = v }
    }

    func oppdaterSkjermlas() {
        UIApplication.shared.isIdleTimerDisabled = erVegg
    }

    // MARK: Lasting

    func last() async {
        guard innlogget else { return }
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
            let (nyL, nyB, nyI) = try await (l, b, i)
            if nyL != liste { withAnimation(.snappy) { liste = nyL } }
            if nyB != beskjeder { withAnimation(.snappy) { beskjeder = nyB } }
            sted = nyI.first(where: { $0.id == "sted" })?.data.som(Sted.self)
            lastet = true
            await hentVaer()
            await markerSett()
        } catch APIError.notLoggedIn {
            innlogget = false
        } catch is CancellationError {
        } catch let e as URLError where e.code == .cancelled {
        } catch {
            if !lastet { feil = error.localizedDescription }
        }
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
        do {
            let rad = try await API.shared.settInn("hjem_liste", NyListeRad(liste: type, tekst: t, frist: type == "huske" ? frist : nil, laget_av: hvem), som: ListeRad.self)
            withAnimation(.snappy) { liste.append(rad) }
        } catch { feil = error.localizedDescription }
    }

    func veksle(_ r: ListeRad) async {
        guard let i = liste.firstIndex(where: { $0.id == r.id }) else { return }
        let ny = !liste[i].done
        let tid = ny ? Dato.iso() : nil
        withAnimation(.snappy) { liste[i].done = ny; liste[i].done_at = tid }
        do {
            try await API.shared.oppdater("hjem_liste", id: r.id, ["done": ny, "done_at": tid.map { $0 as Any } ?? NSNull(), "updated_at": Dato.iso()])
        } catch { feil = error.localizedDescription }
    }

    func slett(_ r: ListeRad) async {
        withAnimation(.snappy) { liste.removeAll { $0.id == r.id } }
        do { try await API.shared.slett("hjem_liste", id: r.id) } catch { feil = error.localizedDescription }
    }

    // MARK: Beskjeder

    func erTilMeg(_ b: Beskjed) -> Bool {
        if erVegg { return false }
        return b.til == hvem || (b.til == "Alle" && b.fra != hvem)
    }

    func send(fra: String, til: String, tekst: String?, tegning: Tegning?) async -> Bool {
        do {
            let b = try await API.shared.settInn("hjem_beskjed", NyBeskjed(fra: fra, til: til, tekst: tekst, tegning: tegning), som: Beskjed.self)
            withAnimation(.snappy) { beskjeder.insert(b, at: 0) }
            return true
        } catch {
            feil = error.localizedDescription
            return false
        }
    }

    func fjern(_ b: Beskjed) async {
        withAnimation(.snappy) { beskjeder.removeAll { $0.id == b.id } }
        do { try await API.shared.oppdater("hjem_beskjed", id: b.id, ["arkivert": true, "updated_at": Dato.iso()]) } catch { feil = error.localizedDescription }
    }

    /// Merker beskjeder til meg som sett etter noen sekunder i forgrunnen.
    private func markerSett() async {
        let ids = beskjeder.filter { $0.sett_at == nil && erTilMeg($0) }.map(\.id)
        guard !ids.isEmpty, UIApplication.shared.applicationState == .active else { return }
        try? await Task.sleep(for: .seconds(4))
        guard UIApplication.shared.applicationState == .active else { return }
        let naa = Dato.iso()
        for id in ids {
            try? await API.shared.oppdater("hjem_beskjed", id: id, ["sett_at": naa, "updated_at": naa])
        }
    }

    func loggUt() {
        API.shared.signOut()
        innlogget = false
        liste = []; beskjeder = []
    }
}
