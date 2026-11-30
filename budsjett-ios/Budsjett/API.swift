import Foundation
import Security

/// Supabase-prosjektet «gjoreliste». Nøkkelen er den offentlige (publishable) nøkkelen.
/// Budsjettdataene ligger i et privat skjema og nås bare gjennom funksjonen «budsjett»,
/// som sjekker at det er Tor som er logget inn.
enum Config {
    static let url = URL(string: "https://oqdjxiokzjepznvhbvkn.supabase.co")!
    static let key = "sb_publishable_PxQBW9-6M1Xm3YKiSWI6ow_1XNsT0YH"
    static var funksjon: URL { url.appendingPathComponent("functions/v1/budsjett") }
}

struct Session: Codable {
    var access_token: String
    var refresh_token: String
    var expires_at: Double
    var email: String?
}

private struct AuthResponse: Decodable {
    let access_token: String
    let refresh_token: String
    let expires_in: Double?
    let user: AuthUser?
}
private struct AuthUser: Decodable { let email: String? }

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
        let r: AuthResponse = try await auth(grant: "password", body: ["email": email, "password": password])
        session = Session(access_token: r.access_token, refresh_token: r.refresh_token,
                          expires_at: Date().timeIntervalSince1970 + (r.expires_in ?? 3600),
                          email: r.user?.email ?? email)
    }

    func signOut() { session = nil }

    private func refresh() async throws {
        guard let s = session else { throw APIError.notLoggedIn }
        do {
            let r: AuthResponse = try await auth(grant: "refresh_token", body: ["refresh_token": s.refresh_token])
            session = Session(access_token: r.access_token, refresh_token: r.refresh_token,
                              expires_at: Date().timeIntervalSince1970 + (r.expires_in ?? 3600),
                              email: s.email)
        } catch APIError.http(let code, _) where code == 400 || code == 401 {
            session = nil
            throw APIError.notLoggedIn
        }
    }

    private func auth<T: Decodable>(grant: String, body: [String: String]) async throws -> T {
        var comps = URLComponents(url: Config.url.appendingPathComponent("auth/v1/token"), resolvingAgainstBaseURL: false)!
        comps.queryItems = [URLQueryItem(name: "grant_type", value: grant)]
        var req = URLRequest(url: comps.url!)
        req.httpMethod = "POST"
        req.setValue(Config.key, forHTTPHeaderField: "apikey")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            throw APIError.http(code, String(data: data, encoding: .utf8) ?? "")
        }
        return try JSONDecoder().decode(T.self, from: data)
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
