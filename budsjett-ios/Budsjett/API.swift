import Foundation
import Felles
import Security

/// Supabase-prosjektet «gjoreliste». Nøkkelen er den offentlige (publishable) nøkkelen.
/// Budsjettdataene ligger i et privat skjema og nås bare gjennom funksjonen «budsjett»,
/// som sjekker at det er Tor som er logget inn.
enum Config {
    static let url = Supabase.url
    static let key = Supabase.nokkel
    static var funksjon: URL { url.appendingPathComponent("functions/v1/budsjett") }
}

/// Innloggingen (felles type i felles/Sources/Felles/Supabase.swift)
typealias Session = SupabaseOkt


enum APIError: LocalizedError {
    case http(Int, String)
    case notLoggedIn
    var errorDescription: String? {
        switch self {
        case .http(_, let msg):
            if let d = msg.data(using: .utf8),
               let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
               let f = j["feil"] as? String { return f }
            return String(msg.prefix(200))
        case .notLoggedIn: return "Du er ikke logget inn."
        }
    }
}

/// Snakker med Supabase Auth og budsjett-funksjonen over HTTPS. Ingen eksterne pakker.
final class API {
    static let shared = API()
    private(set) var session: Session? {
        didSet { if let s = session { Keychain.save(s) } else { Keychain.clear() } }
    }
    init() { session = Keychain.load() }
    var isLoggedIn: Bool { session != nil }

    func signIn(email: String, password: String) async throws {
        session = try await Supabase.loggInn(epost: email, passord: password)
    }

    func signOut() { session = nil }

    private func refresh() async throws {
        guard let s = session else { throw APIError.notLoggedIn }
        do {
            session = try await Supabase.forny(s)
        } catch let feil as SupabaseFeil where feil.erUtlopt {
            session = nil
            throw APIError.notLoggedIn
        }
    }


    /// Kaller en handling i budsjett-funksjonen, f.eks. «oversikt» eller «fordel».
    /// Satt når siste svar kom fra lageret på telefonen (uten nett): tidspunktet dataene ble hentet
    @MainActor static var frakobletData: Date?

    @discardableResult
    func kall(_ handling: String, _ body: [String: Any] = [:]) async throws -> Data {
        guard Mellomlager.lese.contains(handling) else { return try await kallNett(handling, body) }
        do {
            let data = try await kallNett(handling, body)
            Mellomlager.lagre(data, handling, body)
            await MainActor.run { API.frakobletData = nil }
            return data
        } catch let e as URLError where e.code != .cancelled {
            // Uten nett: bruk det som sist ble hentet
            if let lagret = Mellomlager.hent(handling, body) {
                await MainActor.run { API.frakobletData = lagret.tid }
                return lagret.data
            }
            if handling == "transaksjoner", let liste = Mellomlager.filtrer(body),
               let data = try? JSONEncoder().encode(["transaksjoner": liste]) {
                await MainActor.run { API.frakobletData = Date.distantPast }
                return data
            }
            throw e
        }
    }

    private func kallNett(_ handling: String, _ body: [String: Any]) async throws -> Data {
        guard let s = session else { throw APIError.notLoggedIn }
        if s.expires_at - 60 < Date().timeIntervalSince1970 { try await refresh() }
        for attempt in 0..<2 {
            guard let token = session?.access_token else { throw APIError.notLoggedIn }
            var req = URLRequest(url: Config.funksjon.appendingPathComponent(handling))
            req.httpMethod = "POST"
            req.timeoutInterval = 90
            req.setValue(Config.key, forHTTPHeaderField: "apikey")
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
            let (data, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if code == 401 && attempt == 0 { try await refresh(); continue }
            guard (200..<300).contains(code) else {
                throw APIError.http(code, String(data: data, encoding: .utf8) ?? "")
            }
            return data
        }
        throw APIError.notLoggedIn
    }

    func hent<T: Decodable>(_ type: T.Type, _ handling: String, _ body: [String: Any] = [:]) async throws -> T {
        let data = try await kall(handling, body)
        return try JSONDecoder().decode(T.self, from: data)
    }
}

/// Gjør en valgfri verdi om til noe JSON tåler (nil blir null).
func jsonVerdi<T>(_ v: T?) -> Any {
    if let v { return v }
    return NSNull()
}

/// Lagrer innloggingen i nøkkelringen på telefonen.
enum Keychain {
    private static let account = "budsjett-session"
    private static var base: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: account]
    }
    static func save(_ s: Session) {
        guard let data = try? JSONEncoder().encode(s) else { return }
        clear()
        var q = base
        q[kSecValueData as String] = data
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(q as CFDictionary, nil)
    }
    static func load() -> Session? {
        var q = base
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return try? JSONDecoder().decode(Session.self, from: data)
    }
    static func clear() { SecItemDelete(base as CFDictionary) }
}
