import Foundation
import Security

/// Innlogginger appen husker, per nettsted (vertsnavn). Bare i nøkkelringen på telefonen.
enum Innlogginger {
    private static let service = "no.sparhell.jobb.login"
    struct Kred: Codable { var user: String; var pass: String? }

    static func hent(_ host: String) -> Kred? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: host, kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return try? JSONDecoder().decode(Kred.self, from: d)
    }

    static func lagre(_ host: String, user: String, pass: String?) {
        var k = hent(host) ?? Kred(user: user, pass: nil)
        if !user.isEmpty { k.user = user }
        if let pass, !pass.isEmpty { k.pass = pass }
        guard let d = try? JSONEncoder().encode(k) else { return }
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: host]
        let attrs: [String: Any] = [kSecValueData as String: d, kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        if SecItemUpdate(base as CFDictionary, attrs as CFDictionary) == errSecItemNotFound {
            SecItemAdd(base.merging(attrs) { $1 } as CFDictionary, nil)
        }
    }

    static func slett(_ host: String) {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: host]
        SecItemDelete(q as CFDictionary)
    }

    static func alle() -> [String] {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecReturnAttributes as String: true, kSecMatchLimit as String: kSecMatchLimitAll]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let list = out as? [[String: Any]] else { return [] }
        return list.compactMap { $0[kSecAttrAccount as String] as? String }.sorted()
    }

    static var automatisk: Bool {
        get { UserDefaults.standard.object(forKey: "innlogging.auto") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "innlogging.auto") }
    }
}
