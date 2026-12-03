import Foundation
import Felles
import Security

/// Supabase-prosjektet «gjoreliste». Nøkkelen er den offentlige (publishable) nøkkelen.
/// Tabellene hjem_liste, hjem_beskjed og hjem_innstillinger er beskyttet med RLS (is_owner()).
enum Config {
    static let url = Supabase.url
    static let key = Supabase.nokkel
}

/// Innloggingen (felles type i felles/Sources/Felles/Supabase.swift)
typealias Session = SupabaseOkt


enum APIError: LocalizedError {
    case http(Int, String)
    case notLoggedIn
    var errorDescription: String? {
        switch self {
        case .http(let code, let msg):
            if let d = msg.data(using: .utf8),
               let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
                if let m = j["msg"] as? String { return m }
                if let m = j["message"] as? String { return m }
                if let m = j["error_description"] as? String { return m }
            }
            return "Feil \(code): " + String(msg.prefix(200))
        case .notLoggedIn: return "Du er ikke logget inn."
        }
    }
}

/// Snakker med Supabase Auth og PostgREST over HTTPS. Ingen eksterne pakker.
final class API: @unchecked Sendable {
    static let shared = API()
    private(set) var session: Session? {
        didSet { if let s = session { Keychain.save(s) } else { Keychain.clear() } }
    }
    init() { session = Keychain.load() }
    var isLoggedIn: Bool { session != nil }
    var email: String? { session?.email }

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


    /// Ett kall mot PostgREST, f.eks. rest("GET", "hjem_liste", query: [...]).
    @discardableResult
    func rest(_ method: String, _ table: String, query: [URLQueryItem] = [], body: Data? = nil, prefer: String? = nil) async throws -> Data {
        guard let s = session else { throw APIError.notLoggedIn }
        if s.expires_at - 60 < Date().timeIntervalSince1970 { try await refresh() }
        for attempt in 0..<2 {
            guard let token = session?.access_token else { throw APIError.notLoggedIn }
            var comps = URLComponents(url: Config.url.appendingPathComponent("rest/v1/" + table), resolvingAgainstBaseURL: false)!
            if !query.isEmpty { comps.queryItems = query }
            var req = URLRequest(url: comps.url!)
            req.httpMethod = method
            req.timeoutInterval = 30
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

    /// Kall til Edge-funksjonen «hjem» (Home Assistant, julegavearket, album), f.eks. funksjon("ha-status").
    @discardableResult
    func funksjon(_ handling: String, _ body: [String: Any] = [:]) async throws -> Data {
        guard let s = session else { throw APIError.notLoggedIn }
        if s.expires_at - 60 < Date().timeIntervalSince1970 { try await refresh() }
        for attempt in 0..<2 {
            guard let token = session?.access_token else { throw APIError.notLoggedIn }
            var req = URLRequest(url: Config.url.appendingPathComponent("functions/v1/hjem/" + handling))
            req.httpMethod = "POST"
            req.timeoutInterval = 40
            req.setValue(Config.key, forHTTPHeaderField: "apikey")
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
            let (data, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if code == 401 && attempt == 0 { try await refresh(); continue }
            guard (200..<300).contains(code) else {
                let melding = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["feil"] as? String
                throw APIError.http(code, melding ?? String(data: data, encoding: .utf8) ?? "")
            }
            return data
        }
        throw APIError.notLoggedIn
    }

    func hent<T: Decodable>(_ type: T.Type, _ table: String, query: [URLQueryItem]) async throws -> T {
        let data = try await rest("GET", table, query: query)
        return try JSONDecoder().decode(T.self, from: data)
    }

    func settInn<T: Encodable, R: Decodable>(_ table: String, _ rad: T, som: R.Type) async throws -> R {
        let data = try await rest("POST", table, body: try JSONEncoder().encode(rad), prefer: "return=representation")
        let rader = try JSONDecoder().decode([R].self, from: data)
        guard let f = rader.first else { throw APIError.http(0, "Tomt svar") }
        return f
    }

    func oppdater(_ table: String, id: String, _ felter: [String: Any]) async throws {
        let body = try JSONSerialization.data(withJSONObject: felter)
        try await rest("PATCH", table, query: [URLQueryItem(name: "id", value: "eq.\(id)")], body: body, prefer: "return=minimal")
    }

    func slett(_ table: String, id: String) async throws {
        try await rest("DELETE", table, query: [URLQueryItem(name: "id", value: "eq.\(id)")], prefer: "return=minimal")
    }
}

/// Lagrer innloggingen i nøkkelringen.
enum Keychain {
    private static let account = "hjem-session"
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
