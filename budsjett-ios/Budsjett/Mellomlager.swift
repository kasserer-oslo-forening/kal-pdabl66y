import Foundation
import CryptoKit
import UserNotifications

// MARK: - Uten nett (30.11.2026)
//
// Alt appen leser fra budsjett-funksjonen (oversikt, kategorier, transaksjoner, plan, historikk …) lagres på
// telefonen. Uten nett vises det som sist ble hentet. I tillegg hentes de siste 12 månedene i bakgrunnen
// (høyst hver 6. time), så hele budsjettet og alle transaksjoner for perioden kan leses uten nett.
// Filene ligger i Application Support, utenfor iCloud-sikkerhetskopien, og er kryptert av iOS når telefonen er låst
// (filbeskyttelse «complete unless open»).

enum Mellomlager {
    /// Handlinger som bare leser (svarene kan lagres og brukes uten nett)
    static let lese: Set<String> = ["oversikt", "kategorier", "transaksjoner", "plan", "historikk", "regler",
                                    "undergrupper", "koblinger", "motparter"]

    private static let mappe: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        var dir = base.appendingPathComponent("budsjett-mellomlager", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var v = URLResourceValues(); v.isExcludedFromBackup = true
        try? dir.setResourceValues(v)
        return dir
    }()

    static func nokkel(_ handling: String, _ body: [String: Any]) -> String {
        let json = (try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])) ?? Data()
        return SHA256.hash(data: Data(handling.utf8) + json).map { String(format: "%02x", $0) }.joined()
    }

    static func lagre(_ data: Data, _ handling: String, _ body: [String: Any]) {
        try? data.write(to: mappe.appendingPathComponent(nokkel(handling, body) + ".json"),
                        options: [.atomic, .completeFileProtectionUnlessOpen])
    }

    static func hent(_ handling: String, _ body: [String: Any]) -> (data: Data, tid: Date)? {
        let url = mappe.appendingPathComponent(nokkel(handling, body) + ".json")
        guard let d = try? Data(contentsOf: url) else { return nil }
        let tid = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? Date()
        return (d, tid)
    }

    static func slettAlt() { try? FileManager.default.removeItem(at: mappe) }

    // MARK: Alle transaksjoner siste 12 måneder (til filtrering uten nett)

    private static var alleURL: URL { mappe.appendingPathComponent("transaksjoner-12mnd.json") }

    static func lagreAlle(_ t: [Transaksjon]) {
        if let d = try? JSONEncoder().encode(t) { try? d.write(to: alleURL, options: [.atomic, .completeFileProtectionUnlessOpen]) }
    }

    static func alleTransaksjoner() -> [Transaksjon] {
        guard let d = try? Data(contentsOf: alleURL) else { return [] }
        return (try? JSONDecoder().decode([Transaksjon].self, from: d)) ?? []
    }

    /// Filtrerer de lagrede transaksjonene på samme måte som budsjett-funksjonen gjør
    static func filtrer(_ f: [String: Any]) -> [Transaksjon]? {
        guard let d = try? Data(contentsOf: alleURL), let alle = try? JSONDecoder().decode([Transaksjon].self, from: d) else { return nil }
        var liste = alle
        if let k = f["konto_id"] as? String { liste = liste.filter { $0.konto_id == k } }
        if let k = f["kategori_id"] as? String { liste = liste.filter { $0.kategori_id == k || ($0.deler ?? []).contains { $0.kategori_id == k } } }
        if let m = f["maned"] as? String { liste = liste.filter { $0.dato.hasPrefix(String(m.prefix(7))) } }
        if f["ikke_godkjent"] as? Bool == true { liste = liste.filter { !$0.godkjent } }
        if f["ukategorisert"] as? Bool == true { liste = liste.filter(\.trengerKategori) }
        if let s = (f["sok"] as? String)?.lowercased(), !s.isEmpty {
            liste = liste.filter { [$0.motpart, $0.tekst, $0.notat].contains { ($0 ?? "").lowercased().contains(s) } }
        }
        liste.sort { $0.dato > $1.dato }
        let offset = f["offset"] as? Int ?? 0
        let limit = f["limit"] as? Int ?? 200
        return Array(liste.dropFirst(offset).prefix(limit))
    }

    // MARK: Samtykket hos Enable Banking

    /// Varsler 14 og 3 dager før samtykket for en bank går ut, og samme dag (kl. 10).
    static func planleggSamtykkevarsler(_ koblinger: [Kobling]) async {
        let senter = UNUserNotificationCenter.current()
        let gamle = await senter.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix("samtykke-") }
        senter.removePendingNotificationRequests(withIdentifiers: gamle)
        let aktive = koblinger.filter { $0.status == "aktiv" }
        guard !aktive.isEmpty else { return }
        let ok = (try? await senter.requestAuthorization(options: [.alert, .sound])) ?? false
        guard ok else { return }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let iso2 = ISO8601DateFormatter()
        for k in aktive {
            guard let s = k.gyldig_til, let slutt = iso.date(from: s) ?? iso2.date(from: s) ?? DateFormatter.dag.date(from: String(s.prefix(10))) else { continue }
            for dager in [14, 3, 0] {
                guard let dag = Calendar.current.date(byAdding: .day, value: -dager, to: slutt),
                      let tid = Calendar.current.date(bySettingHour: 10, minute: 0, second: 0, of: dag), tid > Date() else { continue }
                let c = UNMutableNotificationContent()
                c.title = dager == 0 ? "Banktilgangen går ut i dag" : "Banktilgangen går ut om \(dager) dager"
                c.body = "\(k.aspsp): forny samtykket i Budsjett (Innstillinger → sveip på banken → Forny), så transaksjonene fortsatt hentes."
                c.sound = .default
                let trigger = UNCalendarNotificationTrigger(dateMatching: Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: tid), repeats: false)
                try? await senter.add(UNNotificationRequest(identifier: "samtykke-\(k.id)-\(dager)", content: c, trigger: trigger))
            }
        }
    }
}

extension DateFormatter {
    static let dag: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f
    }()
}

