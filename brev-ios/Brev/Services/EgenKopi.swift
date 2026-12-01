import Foundation
import SwiftMail

/// Usynlig kopi til deg selv (Bcc) for kontoer der serveren ikke lagrer sendt e-post selv (sparhell).
/// Kopien beviser at serveren tok imot e-posten, så den aldri sendes to ganger når dekningen
/// forsvinner midt i sendingen. Brev rydder kopien bort fra innboksene (også Gmail, som sparhell
/// videresender til), og den vises aldri i lista eller som varsel (fra 0.26).
enum EgenKopi {
    struct Post: Codable { var mid: String; var dato: Date }

    /// Hvor lenge Brev leter etter kopien for å rydde den bort
    static let levetid: TimeInterval = 3 * 24 * 3600

    private static var url: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("brev-egenkopi.json")
    }

    static func alle() -> [Post] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return ((try? JSONDecoder().decode([Post].self, from: data)) ?? [])
            .filter { $0.dato > Date().addingTimeInterval(-levetid) }
    }

    static var ids: Set<String> { Set(alle().map(\.mid)) }

    static func legg(_ mid: String) {
        var liste = alle().filter { $0.mid != mid }
        liste.append(Post(mid: mid, dato: Date()))
        lagre(liste)
        // Push-serveren rydder også kopien, så den er borte før Brev åpnes
        if PushAPI.aktiv { Task { try? await PushAPI.rpc("brev_push_egenkopi", ["p_mid": mid]) } }
    }

    private static func lagre(_ liste: [Post]) {
        if let data = try? JSONEncoder().encode(liste) { try? data.write(to: url, options: .atomic) }
    }

    /// Skal e-posten få kopi? Bare når serveren ikke lagrer Sendt selv, og ikke når en av dine egne
    /// adresser allerede er mottaker (da er det ekte post til deg selv, som ikke skal ryddes bort).
    static func skalHa(_ email: Email, account: Account, egne: [Account]) -> Bool {
        guard !account.serverSavesSent else { return false }
        let mine = Set(egne.map { $0.email.lowercased() })
        return !email.allRecipients.contains { mine.contains($0.address.lowercased()) }
    }

    /// Legger deg selv til som usynlig mottaker
    static func medKopi(_ email: Email, account: Account) -> Email {
        var e = email
        e.bccRecipients.append(EmailAddress(name: account.displayName, address: account.email))
        return e
    }
}
