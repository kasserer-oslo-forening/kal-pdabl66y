import Foundation
import Security

/// Det som deles til Brev fra andre apper (Tor 2.12.2026). Delingsutvidelsen lagrer pakken i den delte
/// nøkkelringen (gruppen widgeten bruker), og Brev henter den når «brev://del?id=…» åpnes, og sletter den.
struct DelPakke: Codable {
    struct Fil: Codable { var navn: String; var mime: String; var data: Data }
    var tekst: [String] = []
    var lenker: [String] = []
    var filer: [Fil] = []

    static let gruppe = "58JTXHRBED.no.sparhell.brev.widget"
    private static let tjeneste = "no.sparhell.brev.del"

    private static func query(_ id: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: tjeneste,
         kSecAttrAccount as String: id, kSecAttrAccessGroup as String: gruppe]
    }

    static func lagre(_ p: DelPakke, id: String) -> Bool {
        guard let data = try? JSONEncoder().encode(p) else { return false }
        var q = query(id)
        q[kSecValueData as String] = data
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }

    /// Henter pakken og sletter den fra nøkkelringen
    static func hent(_ id: String) -> DelPakke? {
        var q = query(id)
        q[kSecReturnData as String] = true
        var ut: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &ut) == errSecSuccess, let data = ut as? Data else { return nil }
        SecItemDelete(query(id) as CFDictionary)
        return try? JSONDecoder().decode(DelPakke.self, from: data)
    }
}
