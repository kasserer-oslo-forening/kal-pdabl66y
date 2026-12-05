import Foundation
import SwiftUI

@MainActor
final class Store: ObservableObject {
    @Published var data = RegnskapData.tom
    @Published var laster = false
    @Published var feil: String?
    /// Kort beskjed etter noe som er gjort (f.eks. «Bokført»)
    @Published var melding: String?
    @Published var innlogget = API.innlogging.les() != nil
    @Published var angre: Angre?
    @Published var sistHentet: Date?
    /// Fanen som vises (så Oversikt kan sende Tor rett til Superføring)
    @Published var fane: Fane = .superforing
    enum Fane: Hashable { case superforing, innboks, salg, oversikt }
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
            let ny = try await API.hentData()
            data = ny
            gjettLager = [:]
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
        Mellomlager.slett()
    }

    func vis(_ a: Angre) {
        withAnimation(.spring) { angre = a }
        let id = a.id
        Task {
            try? await Task.sleep(for: .seconds(6))
            if angre?.id == id { withAnimation(.spring) { angre = nil } }
        }
    }

    // MARK: Læring (som Fiken: husker hvordan Tor har registrert før, og lærer når han retter)

    /// Nøkler for et bilag/en linje: org.nr., mottaker og noen ord fra teksten
    static func laeringsnokler(orgnr: String?, navn: String?, tekster: [String?]) -> [String] {
        var n: [String] = []
        if let o = orgnr?.filter(\.isNumber), o.count == 9 { n.append("org:\(o)") }
        // «Ukjent» er Fikens tekst når avsenderen ikke er gjenkjent – ikke et navn å lære av
        if let m = navn?.trimmingCharacters(in: .whitespaces).lowercased(), m.count >= 3, m != "ukjent" { n.append("navn:\(m)") }
        let stopp: Set<String> = ["oppgave", "betaling", "overføring", "til", "fra", "kvittering", "faktura", "image", "jpeg", "varekjøp", "kortkjøp"]
        let ord = tekster.compactMap { $0 }.joined(separator: " ").lowercased()
            .split { !$0.isLetter }.map(String.init).filter { $0.count >= 4 && !stopp.contains($0) }
        var sett = Set<String>()
        for o in ord where sett.insert(o).inserted && sett.count <= 4 { n.append("ord:\(o)") }
        return n
    }

    /// Beste konto ut fra det appen har lært: org.nr. og mottaker veier mest, så ord
    func laertKonto(_ nokler: [String]) -> (konto: String, tekst: String?, hvorfor: String)? {
        let alle = Dictionary((data.laering ?? []).map { ($0.nokkel, $0) }, uniquingKeysWith: { a, _ in a })
        for n in nokler where !n.hasPrefix("ord:") {
            if let l = alle[n] { return (l.konto, l.tekst, n.hasPrefix("org:") ? "Samme org.nr. som før" : "Samme mottaker som før") }
        }
        let ord = nokler.filter { $0.hasPrefix("ord:") }.compactMap { alle[$0] }.sorted { $0.antall > $1.antall }
        if let l = ord.first { return (l.konto, l.tekst, "Ordet «\(l.nokkel.dropFirst(4))» har gått til \(l.konto) før") }
        return nil
    }

    func laer(_ nokler: [String], konto: String, tekst: String?) {
        Task { _ = try? await API.rpc("regnskap_laer", ["p_nokler": nokler, "p_konto": konto, "p_tekst": tekst ?? ""]) }
        for n in nokler {
            if let i = data.laering?.firstIndex(where: { $0.nokkel == n }) {
                let lik = data.laering![i].konto == konto
                data.laering![i].antall = lik ? data.laering![i].antall + 1 : 1
                data.laering![i].konto = konto
            } else {
                data.laering = (data.laering ?? []) + [Laering(nokkel: n, konto: konto, tekst: tekst, antall: 1)]
            }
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
