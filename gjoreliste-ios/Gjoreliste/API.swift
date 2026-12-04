import Foundation
import Felles
import Security

/// Supabase-prosjektet «gjoreliste». Nøkkelen er den offentlige (publishable) nøkkelen –
/// dataene er beskyttet av innlogging og radtilgang (RLS) i databasen.
enum Config {
    static let url = Supabase.url
    static let key = Supabase.nokkel
}

/// Innloggingen (felles type i felles/Sources/Felles/Supabase.swift)
typealias Session = SupabaseOkt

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
        session = try await Supabase.loggInn(epost: email, passord: password)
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
            replaceActive(try await Supabase.forny(s))
        } catch let feil as SupabaseFeil where feil.erUtlopt {
            signOut()
            throw APIError.notLoggedIn
        }
    }


    private func rest(_ method: String, _ path: String, query: [URLQueryItem] = [],
                      body: Data? = nil, prefer: String? = nil) async throws -> Data {
        guard let s = session else { throw APIError.notLoggedIn }
        if s.expires_at - 60 < Date().timeIntervalSince1970 { try await refresh() }
        for attempt in 0..<2 {
            guard let token = session?.access_token else { throw APIError.notLoggedIn }
            var comps = URLComponents(url: Config.url.appendingPathComponent("rest/v1/" + path), resolvingAgainstBaseURL: false)!
            if !query.isEmpty { comps.queryItems = query }
            var req = URLRequest(url: comps.url!)
            req.httpMethod = method
            // Dårlig mobilnett skal ikke la dra-hjulet stå i et helt minutt (standard er 60 s)
            req.timeoutInterval = 15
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

    func select<T: Decodable>(_ table: String, _ query: [URLQueryItem] = []) async throws -> [T] {
        let data = try await rest("GET", table, query: [URLQueryItem(name: "select", value: "*")] + query)
        return try JSONDecoder().decode([T].self, from: data)
    }

    /// Henter ALLE radene, side for side (Tor 4.12.2026: «laster for lite»). Supabase gir høyst 1000 rader
    /// per kall og kutter resten uten å si fra. tasks vokser med ~25 rader om dagen og passerer 1000 i slutten
    /// av desember – da ville appen stille begynt å miste oppgaver.
    func selectAlle<T: Decodable>(_ table: String, _ query: [URLQueryItem] = [], side: Int = 500) async throws -> [T] {
        var alle: [T] = []
        var fra = 0
        while true {
            let q = query + [URLQueryItem(name: "order", value: "id.asc"),
                             URLQueryItem(name: "limit", value: String(side)),
                             URLQueryItem(name: "offset", value: String(fra))]
            let bit: [T] = try await select(table, q)
            alle += bit
            if bit.count < side || fra > 50_000 { return alle }
            fra += side
        }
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

    /// Setter inn, eller oppdaterer raden med samme primærnøkkel.
    func upsert(_ table: String, _ fields: [String: Any]) async throws {
        _ = try await rest("POST", table, body: try JSONSerialization.data(withJSONObject: fields),
                           prefer: "resolution=merge-duplicates,return=minimal")
    }

    // MARK: Klokka (Apple Watch Smart Stack, 4.12.2026)

    private var klokkeJobb: Task<Void, Never>?

    /// Legger widget-øyeblikksbildet i tabellen `klokke`, så klokke-widgeten kan hente det selv.
    /// Venter litt, så mange endringer på rad blir ett kall.
    func lastOppKlokke(_ snap: Data) {
        guard isLoggedIn, let obj = try? JSONSerialization.jsonObject(with: snap) else { return }
        klokkeJobb?.cancel()
        klokkeJobb = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if Task.isCancelled { return }
            try? await self?.upsert("klokke", ["app": "gjoreliste", "data": obj,
                                               "oppdatert": ISO8601DateFormatter().string(from: Date())])
        }
    }
}

/// Lagrer innloggingen i nøkkelringen på telefonen.
enum Keychain {
    private static let account = "gjoreliste-session"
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
        [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: "gjoreliste-sessions"]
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
