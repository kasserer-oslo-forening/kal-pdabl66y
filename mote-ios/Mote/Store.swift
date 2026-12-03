import Foundation
import Observation
import UniformTypeIdentifiers

/// All data appen viser. Henter fra Supabase-tabellene mote_moter, mote_saker, mote_dokumenter og mote_samtaler.
@MainActor @Observable
final class Store {
    var moter: [Mote] = []
    var saker: [String: [Sak]] = [:]        // mote_id → saker
    var dokumenter: [String: [Dokument]] = [:]
    var feil: String?
    var laster = false
    /// Møter som lastes nå (viser «Laster …» i stedet for «Ingen saksliste»).
    var lasterMote: Set<String> = []
    @ObservationIgnored private var moteOppgaver: [String: Task<Void, Never>] = [:]
    var angre: Angre?

    struct Angre: Identifiable {
        let id = UUID()
        let tekst: String
        let handling: () -> Void
    }

    private let api = API.shared
    private let json = JSONDecoder()

    // MARK: Uten nett (0.4, Tor 2.12.2026)
    // Møtene, sakene og dokumentlisten lagres på enheten og vises med en gang, også uten dekning.
    // Originalene til møter de neste 14 dagene lastes ned i bakgrunnen og ligger i Application Support,
    // så sakspapirene kan leses på toget eller i et møterom uten nett.

    /// Satt når tallene vises fra enheten fordi serveren ikke svarte
    var utenNett: Date?

    private struct Lager: Codable {
        var moter: [Mote]
        var saker: [String: [Sak]]
        var dokumenter: [String: [Dokument]]
        var lagret: Date
    }

    private static var lagerFil: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("mote-lager.json")
    }

    static var filmappe: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        var dir = base.appendingPathComponent("mote-filer", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var v = URLResourceValues(); v.isExcludedFromBackup = true
        try? dir.setResourceValues(v)
        return dir
    }

    init() {
        if let d = try? Data(contentsOf: Self.lagerFil), let l = try? JSONDecoder().decode(Lager.self, from: d) {
            moter = l.moter; saker = l.saker; dokumenter = l.dokumenter
        }
    }

    private func lagre() {
        let l = Lager(moter: moter, saker: saker, dokumenter: dokumenter, lagret: Date())
        if let d = try? JSONEncoder().encode(l) { try? d.write(to: Self.lagerFil, options: .atomic) }
    }

    private static func erNett(_ e: Error) -> Bool {
        guard let u = e as? URLError else { return false }
        return [.notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotFindHost,
                .cannotConnectToHost, .dataNotAllowed, .internationalRoamingOff].contains(u.code)
    }

    /// Henter sakene og originalene til møter de neste 14 dagene, så de kan leses uten nett
    private func forbered() async {
        let snart = kommende.filter { ($0.startDato ?? .distantFuture) < Date().addingTimeInterval(14 * 86400) }
        for m in snart {
            if saker[m.id] == nil || dokumenter[m.id] == nil { await lastMote(m.id) }
            for d in dokumenter[m.id] ?? [] where d.sti != nil { _ = try? await apne(d) }
        }
        ryddFiler()
    }

    /// Originaler til møter som var for mer enn 60 dager siden, slettes fra enheten (de ligger fortsatt på serveren)
    private func ryddFiler() {
        let gamle = Set(moter.filter { ($0.startDato ?? .distantFuture) < Date().addingTimeInterval(-60 * 86400) }.map(\.id))
        for (mid, docs) in dokumenter where gamle.contains(mid) {
            for d in docs { try? FileManager.default.removeItem(at: Self.filmappe.appendingPathComponent(d.id, isDirectory: true)) }
        }
    }

    // MARK: Møter

    var kommende: [Mote] { moter.filter(\.erKommende).sorted { ($0.startDato ?? .distantFuture) < ($1.startDato ?? .distantFuture) } }
    var tidligere: [Mote] { moter.filter { !$0.erKommende } }

    func lastMoter() async {
        laster = true
        defer { laster = false }
        do {
            moter = try await api.select("mote_moter", [URLQueryItem(name: "order", value: "start.desc.nullsfirst")])
            feil = nil
            utenNett = nil
            lagre()
            Task { await forbered() }
        } catch {
            if Self.erNett(error), !moter.isEmpty {
                utenNett = (try? Self.lagerFil.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
            } else if !erAvbrutt(error) {
                feil = error.localizedDescription
            }
        }
    }

    /// Henter sakene og dokumentene til et møte. Kjøres som egen oppgave, så den ikke avbrytes når SwiftUI bygger
    /// visningen på nytt (det ga tom saksliste). Flere kall for samme møte samtidig deler én henting.
    func lastMote(_ id: String) async {
        if let t = moteOppgaver[id] { await t.value; return }
        lasterMote.insert(id)
        let t = Task { await self.hentMote(id) }
        moteOppgaver[id] = t
        await t.value
        moteOppgaver[id] = nil
        lasterMote.remove(id)
    }

    private func erAvbrutt(_ e: Error) -> Bool {
        e is CancellationError || (e as? URLError)?.code == .cancelled
    }

    /// Saker og dokumenter hentes hver for seg, så en feil i den ene ikke tømmer den andre.
    private func hentMote(_ id: String) async {
        do {
            let s: [Sak] = try decode(try await api.rest("GET", "mote_saker", query: [
                URLQueryItem(name: "select", value: Sak.kolonner),
                URLQueryItem(name: "mote_id", value: "eq.\(id)"),
                URLQueryItem(name: "order", value: "rekkefolge")]))
            saker[id] = s
        } catch let e where !erAvbrutt(e) && !Self.erNett(e) { feil = "Saker: \(e.localizedDescription)" } catch {}
        do {
            let d: [Dokument] = try decode(try await api.rest("GET", "mote_dokumenter", query: [
                URLQueryItem(name: "select", value: Dokument.kolonner),
                URLQueryItem(name: "mote_id", value: "eq.\(id)"),
                URLQueryItem(name: "order", value: "mottatt.desc")]))
            dokumenter[id] = d
        } catch let e where !erAvbrutt(e) && !Self.erNett(e) { feil = "Dokumenter: \(e.localizedDescription)" } catch {}
        if let m: [Mote] = try? await api.select("mote_moter", [URLQueryItem(name: "id", value: "eq.\(id)")]),
           let ny = m.first, let i = moter.firstIndex(where: { $0.id == id }) { moter[i] = ny }
        lagre()
    }

    /// Alle møtene saken har vært eller skal være oppe i, eldst først (tom når saken bare er i ett møte)
    func sakensGang(_ sakId: String) async -> [Gangsteg] {
        let body = try? JSONSerialization.data(withJSONObject: ["p_sak": sakId])
        guard let g: [Gangsteg] = try? decode(try await api.rest("POST", "rpc/mote_sakens_gang", body: body)), g.count > 1 else { return [] }
        for steg in g where saker[steg.mote_id] == nil { await hentMote(steg.mote_id) }
        return g
    }

    func mote(_ id: String) -> Mote? { moter.first { $0.id == id } }
    func sak(_ id: String) -> Sak? { saker.values.lazy.flatMap { $0 }.first { $0.id == id } }

    func nyttMote(tittel: String, organ: String, start: Date, sted: String) async -> Mote? {
        let id = UUID().uuidString.lowercased()
        do {
            try await api.insert("mote_moter", ["id": id, "tittel": tittel, "organ": organ, "start": Dato.skriv(start),
                                                "sted": sted, "status": "kommende"])
            await lastMoter()
            return mote(id)
        } catch { feil = error.localizedDescription; return nil }
    }

    func oppdaterMote(_ id: String, _ felt: [String: Any]) {
        if let i = moter.firstIndex(where: { $0.id == id }) {
            if let v = felt["mine_notater"] as? String { moter[i].mine_notater = v }
            if let v = felt["forberedt"] as? Bool { moter[i].forberedt = v }
            if let v = felt["status"] as? String { moter[i].status = v }
        }
        Task { do { try await api.update("mote_moter", id: id, felt, stamp: false) } catch { feil = error.localizedDescription } }
    }

    /// Lagrer et endret program (tidsplan) for møtet (Tor 3.12.2026)
    func lagreTidsplan(_ moteId: String, _ plan: [Programpunkt]) {
        if let i = moter.firstIndex(where: { $0.id == moteId }) { moter[i].tidsplan = plan }
        let rader: [[String: Any]] = plan.map { p in
            var r: [String: Any] = ["tid": p.tid, "tekst": p.tekst, "type": p.type ?? "sak"]
            if let s = p.saker { r["saker"] = s }
            return r
        }
        Task { do { try await api.update("mote_moter", id: moteId, ["tidsplan": rader], stamp: false) } catch { feil = error.localizedDescription } }
    }

    /// Ny sak lagt til i møtet (for eksempel en sak som kommer inn under møtet)
    func nySak(moteId: String, nr: String?, tittel: String, type: String) async {
        let rekke = ((saker[moteId] ?? []).map(\.rekkefolge).max() ?? 0) + 1
        var felt: [String: Any] = ["mote_id": moteId, "tittel": tittel, "type": type, "rekkefolge": rekke, "status": "ny"]
        if let nr { felt["nr"] = nr }
        do { try await api.insert("mote_saker", felt); await lastMote(moteId) } catch { feil = error.localizedDescription }
    }

    // MARK: Saker

    func oppdaterSak(_ sak: Sak, _ felt: [String: Any]) {
        if var liste = saker[sak.mote_id], let i = liste.firstIndex(where: { $0.id == sak.id }) {
            if felt.keys.contains("mitt_standpunkt") { liste[i].mitt_standpunkt = felt["mitt_standpunkt"] as? String }
            if let v = felt["mine_notater"] as? String { liste[i].mine_notater = v }
            if let v = felt["lest"] as? Bool { liste[i].lest = v }
            if let v = felt["status"] as? String { liste[i].status = v }
            saker[sak.mote_id] = liste
        }
        Task { do { try await api.update("mote_saker", id: sak.id, felt, stamp: false) } catch { feil = error.localizedDescription } }
    }

    func settStandpunkt(_ sak: Sak, _ s: Standpunkt?) {
        oppdaterSak(sak, ["mitt_standpunkt": s?.rawValue ?? NSNull()])
    }

    /// Saker som skal vedtas i kommende møter.
    func taStilling() async throws -> [SakMedMote] {
        try decode(try await api.rest("GET", "mote_saker", query: [
            URLQueryItem(name: "select", value: "id,mote_id,nr,tittel,type,forslag,sammendrag,status,mitt_standpunkt,mote_moter!inner(tittel,start,status)"),
            URLQueryItem(name: "mote_moter.status", value: "eq.kommende"),
            URLQueryItem(name: "type", value: "in.(vedtak,valg)"),
            URLQueryItem(name: "status", value: "neq.trukket"),
            URLQueryItem(name: "order", value: "rekkefolge")]))
    }

    func settStandpunkt(sakId: String, _ s: Standpunkt?) async {
        do { try await api.update("mote_saker", id: sakId, ["mitt_standpunkt": s?.rawValue ?? NSNull()], stamp: false) }
        catch { feil = error.localizedDescription }
    }

    // MARK: Søk og KI

    func sok(_ q: String) async throws -> [Sokestreff] {
        let body = try JSONSerialization.data(withJSONObject: ["q": q, "grense": 60])
        return try decode(try await api.rest("POST", "rpc/mote_sok", body: body))
    }

    func spor(_ sporsmal: String, moteId: String? = nil, sakId: String? = nil) async throws -> Samtale {
        var b: [String: Any] = ["sporsmal": sporsmal]
        if let moteId { b["mote_id"] = moteId }
        if let sakId { b["sak_id"] = sakId }
        let data = try await api.raw("functions/v1/mote/spor", body: try JSONSerialization.data(withJSONObject: b), timeout: 180)
        return try json.decode(Samtale.self, from: data)
    }

    func samtaler(moteId: String? = nil, sakId: String? = nil) async -> [Samtale] {
        var q = [URLQueryItem(name: "order", value: "opprettet.asc"), URLQueryItem(name: "limit", value: "100")]
        if let sakId { q.append(URLQueryItem(name: "sak_id", value: "eq.\(sakId)")) }
        else if let moteId { q.append(URLQueryItem(name: "mote_id", value: "eq.\(moteId)")); q.append(URLQueryItem(name: "sak_id", value: "is.null")) }
        else { q.append(URLQueryItem(name: "mote_id", value: "is.null")) }
        return (try? await api.select("mote_samtaler", q)) ?? []
    }

    func oppsummer(_ moteId: String) async {
        let b = try? JSONSerialization.data(withJSONObject: ["mote_id": moteId, "vent": true])
        _ = try? await api.raw("functions/v1/mote/oppsummer", body: b, timeout: 180)
        await lastMote(moteId)
    }

    // MARK: Dokumenter

    /// Laster opp en fil (fra «Del» eller Filer), lagrer originalen og lar KI føre den inn i riktig møte og sak.
    /// Etter opplasting: hent møtet på nytt hvert 5. sekund til Claude har lest dokumentene (høyst 2 minutter).
    func ventPaaTolking(_ moteId: String) async {
        for _ in 0..<24 {
            try? await Task.sleep(for: .seconds(5))
            await lastMote(moteId)
            let venter = (dokumenter[moteId] ?? []).contains { $0.status == "ny" || $0.status == "behandles" }
            if !venter { break }
        }
    }

    /// `tekst`: ferdig avlest tekst (fra skanning på telefonen), så serveren slipper å lese den av selv.
    func lastOpp(fil: URL, moteId: String?, sakId: String? = nil, rolle: String = "sakspapir", tekst: String? = nil) async throws {
        let tilgang = fil.startAccessingSecurityScopedResource()
        defer { if tilgang { fil.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: fil)
        let navn = fil.lastPathComponent
        let mime = UTType(filenameExtension: fil.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        let trygt = navn.replacingOccurrences(of: "[^A-Za-z0-9._ -]", with: "_", options: .regularExpression)
        let sti = "\(Calendar.current.component(.year, from: .now))/\(UUID().uuidString.lowercased())/\(trygt)"
        // appendingPathComponent i API.raw koder stien selv – ikke kod den to ganger.
        _ = try await api.raw("storage/v1/object/mote/\(sti)", body: data, contentType: mime, timeout: 300)
        let id = UUID().uuidString.lowercased()
        var rad: [String: Any] = ["id": id, "filnavn": navn, "mime": mime, "sti": sti, "storrelse": data.count,
                                  "rolle": rolle, "status": "ny", "mottatt": Dato.skriv(.now)]
        if let moteId { rad["mote_id"] = moteId }
        if let sakId { rad["sak_id"] = sakId }
        if let tekst, !tekst.isEmpty { rad["tekst_md"] = tekst }
        try await api.insert("mote_dokumenter", rad)
        // Det du legger inn selv (skannet, delt eller valgt fil) leses inn med en gang med API-et (Tor 2.12.2026).
        // Dokumenter fra e-post o.l. går fortsatt i køen og leses av de daglige kjøringene.
        var t: [String: Any] = ["dokument_id": id, "api": true]
        if let moteId { t["mote_id"] = moteId }
        _ = try await api.raw("functions/v1/mote/tolk", body: try JSONSerialization.data(withJSONObject: t))
    }

    /// Henter originalen til en lokal fil (for Kvikkvisning), eller gir lenken til e-posten/Drive.
    func apne(_ d: Dokument) async throws -> URL? {
        if let sti = d.sti {
            // Lagres varig (ikke i tmp), så originalen kan åpnes uten nett senere
            let mappe = Self.filmappe.appendingPathComponent(d.id, isDirectory: true)
            let fil = mappe.appendingPathComponent(d.filnavn)
            if FileManager.default.fileExists(atPath: fil.path) { return fil }
            let data = try await api.raw("storage/v1/object/mote/\(sti)", method: "GET", timeout: 300)
            try FileManager.default.createDirectory(at: mappe, withIntermediateDirectories: true)
            try data.write(to: fil)
            return fil
        }
        return d.kilde.flatMap(URL.init(string:))
    }

    func slett(_ d: Dokument) {
        guard let mid = d.mote_id else { return }
        let for_ = dokumenter[mid] ?? []
        dokumenter[mid]?.removeAll { $0.id == d.id }
        var angret = false
        angre = Angre(tekst: "Dokumentet er slettet") { [weak self] in
            angret = true
            self?.dokumenter[mid] = for_
        }
        Task {
            try? await Task.sleep(for: .seconds(6))
            if !angret { try? await api.delete("mote_dokumenter", id: d.id) }
        }
    }

    private func decode<T: Decodable>(_ data: Data) throws -> T { try json.decode(T.self, from: data) }
}
