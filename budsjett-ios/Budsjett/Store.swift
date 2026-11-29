import Foundation
import SwiftUI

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

    func last() async {
        guard innlogget else { return }
        laster = true
        defer { laster = false }
        do {
            async let o = API.shared.hent(Oversikt.self, "oversikt", ["maned": manedIso])
            async let k = API.shared.hent(KategoriListe.self, "kategorier")
            let (ov, kl) = try await (o, k)
            oversikt = ov
            kategorier = kl.kategorier
            grupper = kl.grupper
        } catch { vis(error) }
    }

    func byttManed(_ n: Int) async {
        maned = maned.leggTilManeder(n)
        await last()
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
    }
}
