import Foundation
import SwiftUI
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

    func last(bareFor onsket: Date? = nil) async {
        guard innlogget else { return }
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
            frakoblet = API.frakobletData
            if frakoblet == nil {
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
            try await API.shared.kall("fordel", ["kategori_id": kategori, "maned": manedIso, "belop": belop])
            await last()
        } catch { vis(error) }
    }

    func flytt(fra: String?, til: String?, _ belop: Double) async {
        do {
            try await API.shared.kall("flytt", ["fra_kategori_id": jsonVerdi(fra), "til_kategori_id": jsonVerdi(til),
                                                "maned": manedIso, "belop": belop])
            await last()
        } catch { vis(error) }
    }

    func autoFordel(_ modus: String, kategorier: [String]? = nil) async {
        do {
            var b: [String: Any] = ["maned": manedIso, "modus": modus]
            if let kategorier { b["kategori_ids"] = kategorier }
            try await API.shared.kall("auto_fordel", b)
            await last()
        } catch { vis(error) }
    }

    /// Fordeler snittet av de siste 12 månedene til alle kategorier som har et snitt.
    func fordelSnitt12() async {
        let kat = (oversikt?.grupper ?? []).flatMap { $0.kategorier ?? [] }
        do {
            for k in kat {
                guard let s = k.snitt12, s > 0.5, abs(s - k.fordelt) > 0.5 else { continue }
                try await API.shared.kall("fordel", ["kategori_id": k.id, "maned": manedIso, "belop": s])
            }
            await last()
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
            try await API.shared.kall("sett_kategori", b)
        } catch { vis(error) }
    }

    func godkjenn(_ ids: [String]) async {
        do { try await API.shared.kall("godkjenn", ["ids": ids]) } catch { vis(error) }
    }

    func lagre(_ t: [String: Any]) async -> Bool {
        do { try await API.shared.kall("transaksjon_lagre", t); return true } catch { vis(error); return false }
    }

    func slett(_ id: String) async -> Bool {
        do { try await API.shared.kall("transaksjon_slett", ["id": id]); return true } catch { vis(error); return false }
    }

    func logout() {
        API.shared.signOut()
        innlogget = false
        oversikt = nil
        Mellomlager.slettAlt()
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
        UserDefaults(suiteName: BudsjettWidgetData.gruppe)?.set(data, forKey: BudsjettWidgetData.nokkel)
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
    static let gruppe = "group.no.sparhell.budsjett"
    static let nokkel = "widget"
    static func les() -> BudsjettWidgetData {
        guard let d = UserDefaults(suiteName: gruppe)?.data(forKey: nokkel),
              let v = try? JSONDecoder().decode(BudsjettWidgetData.self, from: d) else { return BudsjettWidgetData() }
        return v
    }
}
