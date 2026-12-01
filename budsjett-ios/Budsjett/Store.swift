import Foundation
import SwiftUI
import Security
import WidgetKit

@MainActor
final class Store: ObservableObject {
    @Published var innlogget = API.shared.isLoggedIn
    @Published var maned = Date().forsteIManed
    @Published var oversikt: Oversikt?
    @Published var kategorier: [KategoriInfo] = []
    @Published var grupper: [GruppeInfo] = []
    @Published var laster = false
    @Published var feil: String?
    @Published var synker = false

    var manedIso: String { Fmt.iso(maned) }

    /// Kategorier man kan velge på en transaksjon, gruppert som i budsjettet.
    var valgbareGrupper: [GruppeMedKategorier] {
        grupper.filter { !$0.skjult }.compactMap { g in
            let k = kategorier.filter { $0.gruppe_id == g.id && !$0.skjult && $0.spesial == nil }
            return k.isEmpty ? nil : GruppeMedKategorier(gruppe: g, kategorier: k)
        }
    }
    var inntektKategori: KategoriInfo? { kategorier.first { $0.spesial == "inntekt" } }
    var budsjettKontoer: [Konto] { (oversikt?.kontoer ?? []).filter { $0.pa_budsjett } }
    var sporingsKontoer: [Konto] { (oversikt?.kontoer ?? []).filter { !$0.pa_budsjett } }
    var alleKategorierIBudsjett: [BudsjettKategori] { (oversikt?.grupper ?? []).flatMap { $0.kategorier ?? [] } }
    func kategoriNavn(_ id: String?) -> String? { kategorier.first { $0.id == id }?.navn }

    func vis(_ e: Error) {
        if case APIError.notLoggedIn = e { innlogget = false; return }
        if (e as? URLError)?.code == .cancelled { return }
        feil = e.localizedDescription
    }

    /// Endringer som venter på nett (regnet ut lokalt så lenge)
    @Published var ko: [BudsjettOp] = BudsjettKo.les()

    /// Sender en endring. Uten nett legges den i køen og regnes ut lokalt med en gang.
    @discardableResult
    func skriv(_ handling: String, _ body: [String: Any]) async -> Bool {
        if ko.isEmpty {
            do { try await API.shared.kall(handling, body); return true }
            catch let e as URLError where e.code != .cancelled { /* legges i køen under */ }
            catch { vis(error); return false }
        }
        guard let data = try? JSONSerialization.data(withJSONObject: body) else { return false }
        let op = BudsjettOp(handling: handling, body: data, maned: body["maned"] as? String)
        ko.append(op); BudsjettKo.skriv(ko)
        BudsjettKo.anvendPaTransaksjoner(op)
        if var ov = oversikt { BudsjettKo.anvend(op, pa: &ov); oversikt = ov }
        if frakoblet == nil { frakoblet = .distantPast }
        return true
    }

    /// Sender køen i rekkefølge når det er nett
    func sendKo() async {
        while let op = ko.first {
            do { try await API.shared.kall(op.handling, op.dict) }
            catch let e as URLError where e.code != .cancelled { return }
            catch { feil = "En endring kunne ikke lagres: \(error.localizedDescription)" }
            ko.removeAll { $0.id == op.id }; BudsjettKo.skriv(ko)
        }
    }

    func last(bareFor onsket: Date? = nil) async {
        guard innlogget else { return }
        if !ko.isEmpty { await sendKo() }
        laster = true
        defer { laster = false }
        let iso = manedIso
        do {
            async let o = API.shared.hent(Oversikt.self, "oversikt", ["maned": iso])
            async let k = API.shared.hent(KategoriListe.self, "kategorier")
            let (ov, kl) = try await (o, k)
            // Har brukeren byttet måned mens vi ventet, vises ikke dette svaret.
            if let onsket, onsket != maned { return }
            guard iso == manedIso else { return }
            oversikt = ov
            if iso == Fmt.iso(Date().forsteIManed) { publiserWidget(ov) }
            kategorier = kl.kategorier
            grupper = kl.grupper
            frakoblet = API.frakobletData ?? (ko.isEmpty ? nil : .distantPast)
            if API.frakobletData == nil && ko.isEmpty {
                Task { await Mellomlager.planleggSamtykkevarsler(ov.koblinger ?? []) }
                forhandsHent()
            }
        } catch { vis(error) }
    }

    /// Satt når tallene som vises kommer fra telefonen (uten nett)
    @Published var frakoblet: Date?
    private var forhandsHenter = false

    /// Henter de siste 12 månedene i bakgrunnen (høyst hver 6. time), så alt kan leses uten nett.
    func forhandsHent() {
        let sist = UserDefaults.standard.object(forKey: "forhandshentet") as? Date ?? .distantPast
        guard !forhandsHenter, Date().timeIntervalSince(sist) > 6 * 3600 else { return }
        forhandsHenter = true
        Task.detached(priority: .background) {
            let naa = Date().forsteIManed
            var alle: [Transaksjon] = []
            var ok = true
            for n in (-11...1) {
                let m = Fmt.iso(naa.leggTilManeder(n))
                _ = try? await API.shared.kall("oversikt", ["maned": m])
                if n <= 0 {
                    if let l = try? await API.shared.hent(TransaksjonListe.self, "transaksjoner", ["maned": m, "limit": 1000]) {
                        alle += l.transaksjoner
                    } else { ok = false }
                }
            }
            for h in ["kategorier", "plan", "undergrupper", "regler", "koblinger"] { _ = try? await API.shared.kall(h) }
            _ = try? await API.shared.kall("historikk", ["maneder": 18])
            if ok { Mellomlager.lagreAlle(alle); UserDefaults.standard.set(Date(), forKey: "forhandshentet") }
            await MainActor.run { [weak self] in self?.forhandsHenter = false }
        }
    }

    private var manedLasting: Task<Void, Never>?

    /// Bytter måned med en gang (tittelen oppdateres straks) og henter tallene
    /// først når brukeren har sluttet å trykke. Eldre svar som kommer for sent, forkastes.
    func byttManed(_ n: Int) {
        maned = maned.leggTilManeder(n)
        lastManedSnart()
    }

    func gaTilDenneManed() {
        maned = Date().forsteIManed
        lastManedSnart()
    }

    private func lastManedSnart() {
        manedLasting?.cancel()
        let onsket = maned
        manedLasting = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, let self, self.maned == onsket else { return }
            await self.last(bareFor: onsket)
        }
    }

    func synk() async {
        synker = true
        defer { synker = false }
        do {
            _ = try await API.shared.kall("synk", ["fra_app": true])
            await last()
        } catch { vis(error) }
    }

    func fordel(_ kategori: String, _ belop: Double) async {
        do {
            if await skriv("fordel", ["kategori_id": kategori, "maned": manedIso, "belop": belop]), ko.isEmpty { await last() }
        } catch { vis(error) }
    }

    func flytt(fra: String?, til: String?, _ belop: Double) async {
        do {
            var b: [String: Any] = ["maned": manedIso, "belop": belop]
            b["fra_kategori_id"] = fra ?? NSNull(); b["til_kategori_id"] = til ?? NSNull()
            if await skriv("flytt", b), ko.isEmpty { await last() }
        } catch { vis(error) }
    }

    func autoFordel(_ modus: String, kategorier: [String]? = nil) async {
        do {
            var b: [String: Any] = ["maned": manedIso, "modus": modus]
            if let kategorier { b["kategori_ids"] = kategorier }
            if await skriv("auto_fordel", b), ko.isEmpty { await last() }
        } catch { vis(error) }
    }

    /// Fordeler snittet av de siste 12 månedene til alle kategorier som har et snitt.
    func fordelSnitt12() async {
        let kat = (oversikt?.grupper ?? []).flatMap { $0.kategorier ?? [] }
        do {
            for k in kat {
                guard let s = k.snitt12, s > 0.5, abs(s - k.fordelt) > 0.5 else { continue }
                await skriv("fordel", ["kategori_id": k.id, "maned": manedIso, "belop": s])
            }
            if ko.isEmpty { await last() }
        } catch { vis(error) }
    }

    func transaksjoner(_ filter: [String: Any]) async -> [Transaksjon] {
        do { return try await API.shared.hent(TransaksjonListe.self, "transaksjoner", filter).transaksjoner }
        catch { vis(error); return [] }
    }

    func settKategori(_ ids: [String], _ kategori: String?, husk motpart: String? = nil) async {
        do {
            var b: [String: Any] = ["ids": ids, "kategori_id": jsonVerdi(kategori)]
            if let motpart { b["husk"] = true; b["motpart"] = motpart }
            await skriv("sett_kategori", b)
        }
    }

    func godkjenn(_ ids: [String]) async {
        await skriv("godkjenn", ["ids": ids])
    }

    func lagre(_ t: [String: Any]) async -> Bool {
        await skriv("transaksjon_lagre", t)
    }

    func slett(_ id: String) async -> Bool {
        await skriv("transaksjon_slett", ["id": id])
    }

    func logout() {
        API.shared.signOut()
        innlogget = false
        oversikt = nil
        Mellomlager.slettAlt()
        BudsjettKo.slett(); ko = []
        UserDefaults.standard.removeObject(forKey: "forhandshentet")
    }

    /// Klar til fordeling, overforbruk og transaksjoner å se på – til widgeten (bare for inneværende måned).
    private func publiserWidget(_ ov: Oversikt) {
        let kat = ov.grupper.flatMap { $0.kategorier ?? [] }
        let over = kat.filter { $0.tilgjengelig < -0.5 && $0.spesial == nil }.sorted { $0.tilgjengelig < $1.tilgjengelig }.map(\.navn)
        var d = BudsjettWidgetData(klar: ov.klar_til_fordeling, overforbruk: over,
                                   aaSePaa: (ov.ukategorisert ?? 0) + (ov.ikke_godkjent ?? 0), oppdatert: .now, harData: true)
        let gammel = BudsjettWidgetData.les()
        d.oppdatert = gammel.oppdatert
        guard d != gammel else { return }
        d.oppdatert = .now
        guard let data = try? JSONEncoder().encode(d) else { return }
        BudsjettWidgetData.skriv(data)
        WidgetCenter.shared.reloadAllTimelines()
    }
}

// MARK: - Felles med widgeten (samme definisjon ligger i BudsjettWidgets/BudsjettWidgets.swift – hold dem like)

struct BudsjettWidgetData: Codable, Equatable {
    var klar: Double = 0
    var overforbruk: [String] = []
    var aaSePaa: Int = 0
    var oppdatert: Date = .distantPast
    var harData = false
    /// Lagres i en egen delt nøkkelring-gruppe (bare denne enheten), ikke i en app-gruppe:
    /// appen signeres i skyen ved opplasting, og det tåler ikke app-grupper (1.12.2026).
    static let gruppe = "58JTXHRBED.no.sparhell.budsjett.widget"
    private static var sok: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "no.sparhell.budsjett.widget",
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
    static func les() -> BudsjettWidgetData {
        guard let d = lesData(),
              let v = try? JSONDecoder().decode(BudsjettWidgetData.self, from: d) else { return BudsjettWidgetData() }
        return v
    }
}
