import Foundation
import Security

/// Supabase-prosjektet «gjoreliste». Nøkkelen er den offentlige (publishable) nøkkelen –
/// dataene er beskyttet av innlogging og radtilgang (RLS) i databasen.
enum Config {
    static let url = URL(string: "https://oqdjxiokzjepznvhbvkn.supabase.co")!
    static let key = "sb_publishable_PxQBW9-6M1Xm3YKiSWI6ow_1XNsT0YH"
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
        case .http(let code, let msg): return "Feil \(code): \(msg.prefix(200))"
        case .notLoggedIn: return "Du er ikke logget inn."
        }
    }
}

/// Snakker med Supabase over vanlig HTTPS (Auth og PostgREST). Ingen eksterne pakker.
final class API {
    static let shared = API()
    /// Alle kontoene som er logget inn på telefonen. Den aktive er `session`.
    private(set) var sessions: [Session] = []
    private(set) var session: Session? {
        didSet {
            if let s = session {
                if let i = sessions.firstIndex(where: { $0.email == s.email }) { sessions[i] = s } else { sessions.append(s) }
            }
            Keychain.saveAll(sessions)
            UserDefaults.standard.set(session?.email, forKey: "activeEmail")
        }
    }
    init() {
        sessions = Keychain.loadAll()
        if sessions.isEmpty, let old = Keychain.load() { sessions = [old]; Keychain.clear(); Keychain.saveAll(sessions) }
        let active = UserDefaults.standard.string(forKey: "activeEmail")
        session = sessions.first { $0.email == active } ?? sessions.first
    }
    var isLoggedIn: Bool { session != nil }
    var email: String? { session?.email }
    var accounts: [String] { sessions.compactMap { $0.email } }

    /// Erstatter den aktive innloggingen, også når e-postadressen på kontoen er endret.
    private func replaceActive(_ new: Session) {
        if let old = session?.email, old != new.email { sessions.removeAll { $0.email == old } }
        session = new
    }

    /// Henter e-postadressen kontoen faktisk har i Supabase, så appen viser riktig konto.
    func syncEmail() async {
        guard let s = session else { return }
        var req = URLRequest(url: Config.url.appendingPathComponent("auth/v1/user"))
        req.setValue(Config.key, forHTTPHeaderField: "apikey")
        req.setValue("Bearer \(s.access_token)", forHTTPHeaderField: "Authorization")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let u = try? JSONDecoder().decode(AuthUser.self, from: data),
              let mail = u.email, mail != s.email else { return }
        var n = s
        n.email = mail
        replaceActive(n)
    }

    /// Bytter til en annen konto som allerede er logget inn.
    func switchTo(_ email: String) {
        if let s = sessions.first(where: { $0.email == email }) { session = s }
    }

    func signIn(email: String, password: String) async throws {
        let r: AuthResponse = try await auth(grant: "password", body: ["email": email, "password": password])
        session = Session(access_token: r.access_token, refresh_token: r.refresh_token,
                          expires_at: Date().timeIntervalSince1970 + (r.expires_in ?? 3600),
                          email: r.user?.email ?? email)
    }

    /// Logger ut av den aktive kontoen. Er flere logget inn, blir neste konto aktiv.
    func signOut() {
        let mail = session?.email
        sessions.removeAll { $0.email == mail }
        session = sessions.first
        if session == nil { Keychain.saveAll([]) }
    }

    private func refresh() async throws {
        guard let s = session else { throw APIError.notLoggedIn }
        do {
            let r: AuthResponse = try await auth(grant: "refresh_token", body: ["refresh_token": s.refresh_token])
            replaceActive(Session(access_token: r.access_token, refresh_token: r.refresh_token,
                                  expires_at: Date().timeIntervalSince1970 + (r.expires_in ?? 3600),
                                  email: r.user?.email ?? s.email))
        } catch APIError.http(let code, _) where code == 400 || code == 401 {
            signOut()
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

    func rest(_ method: String, _ path: String, query: [URLQueryItem] = [],
                      body: Data? = nil, prefer: String? = nil) async throws -> Data {
        guard let s = session else { throw APIError.notLoggedIn }
        if s.expires_at - 60 < Date().timeIntervalSince1970 { try await refresh() }
        for attempt in 0..<2 {
            guard let token = session?.access_token else { throw APIError.notLoggedIn }
            var comps = URLComponents(url: Config.url.appendingPathComponent("rest/v1/" + path), resolvingAgainstBaseURL: false)!
            if !query.isEmpty { comps.queryItems = query }
            var req = URLRequest(url: comps.url!)
            req.httpMethod = method
            req.setValue(Config.key, forHTTPHeaderField: "apikey")
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            if let prefer { req.setValue(prefer, forHTTPHeaderField: "Prefer") }
            req.httpBody = body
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

    /// Kall utenfor PostgREST (Edge-funksjoner og Storage) med Tors innlogging.
    func raw(_ path: String, method: String = "POST", body: Data? = nil,
             contentType: String = "application/json", timeout: TimeInterval = 120) async throws -> Data {
        guard let s = session else { throw APIError.notLoggedIn }
        if s.expires_at - 60 < Date().timeIntervalSince1970 { try await refresh() }
        for attempt in 0..<2 {
            guard let token = session?.access_token else { throw APIError.notLoggedIn }
            var req = URLRequest(url: Config.url.appendingPathComponent(path))
            req.httpMethod = method
            req.timeoutInterval = timeout
            req.setValue(Config.key, forHTTPHeaderField: "apikey")
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            req.setValue(contentType, forHTTPHeaderField: "Content-Type")
            req.httpBody = body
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

    func select<T: Decodable>(_ table: String, _ query: [URLQueryItem] = []) async throws -> [T] {
        let data = try await rest("GET", table, query: [URLQueryItem(name: "select", value: "*")] + query)
        return try JSONDecoder().decode([T].self, from: data)
    }

    func update(_ table: String, id: String, _ fields: [String: Any], stamp: Bool = true) async throws {
        var f = fields
        if stamp { f["updated_at"] = ISO8601DateFormatter().string(from: Date()) }
        _ = try await rest("PATCH", table, query: [URLQueryItem(name: "id", value: "eq.\(id)")],
                           body: try JSONSerialization.data(withJSONObject: f), prefer: "return=minimal")
    }

    func delete(_ table: String, id: String) async throws {
        _ = try await rest("DELETE", table, query: [URLQueryItem(name: "id", value: "eq.\(id)")], prefer: "return=minimal")
    }

    func insert(_ table: String, _ fields: [String: Any]) async throws {
        _ = try await rest("POST", table, body: try JSONSerialization.data(withJSONObject: fields), prefer: "return=minimal")
    }
}

/// Lagrer innloggingen i nøkkelringen på telefonen.
enum Keychain {
    private static let account = "mote-session"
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

    // Flere kontoer lagres som én liste
    private static var listBase: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: "mote-sessions"]
    }
    static func saveAll(_ list: [Session]) {
        SecItemDelete(listBase as CFDictionary)
        guard !list.isEmpty, let data = try? JSONEncoder().encode(list) else { return }
        var q = listBase
        q[kSecValueData as String] = data
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(q as CFDictionary, nil)
    }
    static func loadAll() -> [Session] {
        var q = listBase
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return [] }
        return (try? JSONDecoder().decode([Session].self, from: data)) ?? []
    }
}
