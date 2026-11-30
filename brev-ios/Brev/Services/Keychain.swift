import Foundation
import Security

/// Passord og Google-innlogging lagres i nøkkelringen, aldri i vanlige innstillinger.
/// Fra 0.24 synkes de med iCloud-nøkkelringen (kSecAttrSynchronizable), så kontoene virker
/// på både iPhone og Mac uten å logge inn på nytt. Krever at iCloud-nøkkelring er på.
enum Keychain {
    private static let service = "no.sparhell.brev"

    private static func base(_ account: String) -> [String: Any] {
        var q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        #if os(macOS)
        q[kSecUseDataProtectionKeychain as String] = true
        #endif
        return q
    }

    static func setData(_ data: Data, for account: String) {
        var del = base(account)
        del[kSecAttrSynchronizable as String] = kSecAttrSynchronizableAny
        SecItemDelete(del as CFDictionary)
        var item = base(account)
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        item[kSecAttrSynchronizable as String] = true
        if SecItemAdd(item as CFDictionary, nil) != errSecSuccess {
            // Synk ikke tilgjengelig: lagre bare på denne enheten
            item[kSecAttrSynchronizable as String] = false
            SecItemAdd(item as CFDictionary, nil)
        }
    }

    static func data(for account: String) -> Data? {
        var query = base(account)
        query[kSecAttrSynchronizable as String] = kSecAttrSynchronizableAny
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        if SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess { return result as? Data }
        #if os(macOS)
        // Eldre Mac-versjoner lagret i den gamle fil-nøkkelringen: flytt det over så det synkes
        let legacy: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var old: AnyObject?
        if SecItemCopyMatching(legacy as CFDictionary, &old) == errSecSuccess, let d = old as? Data {
            setData(d, for: account)
            return d
        }
        #endif
        return nil
    }

    static func delete(_ account: String) {
        var query = base(account)
        query[kSecAttrSynchronizable as String] = kSecAttrSynchronizableAny
        SecItemDelete(query as CFDictionary)
    }

    static func setPassword(_ password: String, for id: UUID) { setData(Data(password.utf8), for: id.uuidString) }

    static func password(for id: UUID) -> String? {
        data(for: id.uuidString).flatMap { String(data: $0, encoding: .utf8) }
    }

    static func deletePassword(for id: UUID) { delete(id.uuidString) }

    /// Lagrer et passord som bare lå på denne enheten på nytt, så det synkes (kjøres ved oppstart)
    static func migrateToSync(_ id: UUID) {
        var query = base(id.uuidString)
        query[kSecAttrSynchronizable as String] = false
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let d = result as? Data else { return }
        setData(d, for: id.uuidString)
    }
}
