import Foundation
import SwiftUI

@MainActor
final class Store: ObservableObject {
    @Published var data = RegnskapData.tom
    @Published var oppgaver: [Oppgave] = []
    @Published var laster = false
    @Published var feil: String?
    /// Kort beskjed etter noe som er gjort (f.eks. «Bokført»)
    @Published var melding: String?
    @Published var innlogget = API.innlogging.les() != nil
    @Published var angre: Angre?
    @Published var sistHentet: Date?
    /// Leverandørgjett per rad i Innboksen (regnes ut én gang per datasett)
    var gjettLager: [String: String] = [:]

    struct Angre: Identifiable {
        let id = UUID()
        let tekst: String
        let handling: () async -> Void
    }

    init() {
        if let lagret = Mellomlager.les() { data = lagret.0; sistHentet = lagret.1 }
    }

    func last() async {
        guard innlogget, !laster else { return }
        laster = true
        defer { laster = false }
        do {
            async let d = API.hentData()
            async let o = API.oppgaver()
            let (ny, opp) = try await (d, o)
            data = ny
            gjettLager = [:]
            oppgaver = opp
            sistHentet = Date()
            Mellomlager.lagre(ny)
        } catch let e as URLError where e.code == .notConnectedToInternet || e.code == .networkConnectionLost {
            // Uten nett: vis det som sist ble hentet
        } catch {
            innlogget = API.innlogging.les() != nil
            if innlogget { feil = error.localizedDescription }
        }
    }

    /// Ber Supabase hente Fiken på nytt nå, og laster etter et lite øyeblikk
    func oppdaterFraFiken() async {
        _ = try? await API.funksjon("oppdater")
        try? await Task.sleep(for: .seconds(8))
        await last()
    }

    func loggUt() {
        API.innlogging.loggUt()
        innlogget = false
        data = .tom
        oppgaver = []
        Mellomlager.slett()
    }

    // MARK: Gjøremål

    func fullfor(_ o: Oppgave) {
        oppgaver.removeAll { $0.id == o.id }
        Task {
            do { try await API.fullfor(o.id, true) } catch { feil = error.localizedDescription; await last() }
        }
        vis(Angre(tekst: "Fullført") { [weak self] in
            try? await API.fullfor(o.id, false)
            await self?.last()
        })
    }

    func vis(_ a: Angre) {
        withAnimation(.spring) { angre = a }
        let id = a.id
        Task {
            try? await Task.sleep(for: .seconds(6))
            if angre?.id == id { withAnimation(.spring) { angre = nil } }
        }
    }

    // MARK: Oppslag

    func konto(_ kode: String?) -> Konto? { data.kontoer.first { $0.kode == kode } }
    func kontaktnavn(_ id: Int?) -> String? { data.kontakter.first { $0.id == id }?.navn }
    var leverandorer: [Kontakt] { data.kontakter.filter(\.leverandor) }
    var kunder: [Kontakt] { data.kontakter.filter(\.kunde) }
    /// Kontoer som brukes til kjøp (4000–7999) først
    var kostnadskontoer: [Konto] { data.kontoer.filter { ("4000"..."7999").contains($0.kode) } }
    var inntektskontoer: [Konto] { data.kontoer.filter { ("3000"..."3999").contains($0.kode) } }
    var bankkontoer: [Bankkonto] { data.bank }

    /// Antall ting som venter i Innboksen (Fiken + e-post som ikke er sendt videre)
    var innboksAntall: Int { data.innboks.count + data.epost.filter { !$0.ubehandlede.isEmpty }.count }
}

/// Siste svar lagres på telefonen, så appen åpner med innhold også uten nett
enum Mellomlager {
    private static var fil: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("regnskap.json")
    }
    private struct Lagret: Codable { let tid: Date; let data: Data }

    static func lagre(_ d: RegnskapData) {
        if let rå = try? JSONEncoder().encode(d), let ut = try? JSONEncoder().encode(Lagret(tid: Date(), data: rå)) {
            try? ut.write(to: fil, options: .completeFileProtection)
        }
    }
    static func les() -> (RegnskapData, Date)? {
        guard let d = try? Data(contentsOf: fil), let l = try? JSONDecoder().decode(Lagret.self, from: d),
              let r = try? JSONDecoder().decode(RegnskapData.self, from: l.data) else { return nil }
        return (r, l.tid)
    }
    static func slett() { try? FileManager.default.removeItem(at: fil) }
}
