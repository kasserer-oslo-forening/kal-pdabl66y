import Foundation
import Security

/// Innlogging i Supabase-prosjektet «gjoreliste» (oqdjxiokzjepznvhbvkn), felles for alle appene (3.12.2026).
/// Nøkkelen er den offentlige (publishable) nøkkelen – dataene er beskyttet av innlogging og radtilgang (RLS).
/// Hver app lagrer fortsatt innloggingen i sin egen nøkkelring, så ingen blir logget ut av omleggingen.
public enum Supabase {
    public static let url = URL(string: "https://oqdjxiokzjepznvhbvkn.supabase.co")!
    public static let nokkel = "sb_publishable_PxQBW9-6M1Xm3YKiSWI6ow_1XNsT0YH"

    /// Logg inn med e-post og passord (Gjøreliste-kontoen)
    public static func loggInn(epost: String, passord: String) async throws -> SupabaseOkt {
        let r = try await token(grant: "password", body: ["email": epost, "password": passord])
        return SupabaseOkt(access_token: r.access_token, refresh_token: r.refresh_token,
                           expires_at: Date().timeIntervalSince1970 + (r.expires_in ?? 3600),
                           email: r.user?.email ?? epost)
    }

    /// Ny tilgangsnøkkel. Kaster `SupabaseFeil` med `erUtlopt` når innloggingen ikke gjelder lenger.
    public static func forny(_ okt: SupabaseOkt) async throws -> SupabaseOkt {
        let r = try await token(grant: "refresh_token", body: ["refresh_token": okt.refresh_token])
        return SupabaseOkt(access_token: r.access_token, refresh_token: r.refresh_token,
                           expires_at: Date().timeIntervalSince1970 + (r.expires_in ?? 3600),
                           email: r.user?.email ?? okt.email)
    }

    /// E-postadressen kontoen faktisk har i Supabase (nil uten nett)
    public static func epost(tilgang: String) async -> String? {
        var req = URLRequest(url: url.appendingPathComponent("auth/v1/user"))
        req.setValue(nokkel, forHTTPHeaderField: "apikey")
        req.setValue("Bearer \(tilgang)", forHTTPHeaderField: "Authorization")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return (try? JSONDecoder().decode(Bruker.self, from: data))?.email
    }

    private struct Svar: Decodable {
        let access_token: String
        let refresh_token: String
        let expires_in: Double?
        let user: Bruker?
    }
    private struct Bruker: Decodable { let email: String? }

    private static func token(grant: String, body: [String: String]) async throws -> Svar {
        var comps = URLComponents(url: url.appendingPathComponent("auth/v1/token"), resolvingAgainstBaseURL: false)!
        comps.queryItems = [URLQueryItem(name: "grant_type", value: grant)]
        var req = URLRequest(url: comps.url!)
        req.httpMethod = "POST"
        req.setValue(nokkel, forHTTPHeaderField: "apikey")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await URLSession.shared.data(for: req)
        let kode = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(kode) else {
            throw SupabaseFeil.http(kode, String(data: data, encoding: .utf8) ?? "")
        }
        return try JSONDecoder().decode(Svar.self, from: data)
    }
}

/// En innlogging. Feltnavnene er de samme som appene alltid har lagret, så lagrede innlogginger leses som før.
public struct SupabaseOkt: Codable, Sendable, Equatable {
    public var access_token: String
    public var refresh_token: String
    public var expires_at: Double
    public var email: String?

    public init(access_token: String, refresh_token: String, expires_at: Double, email: String?) {
        self.access_token = access_token
        self.refresh_token = refresh_token
        self.expires_at = expires_at
        self.email = email
    }

    /// Går ut innen et minutt
    public var gaarUtSnart: Bool { expires_at - 60 < Date().timeIntervalSince1970 }
}

public enum SupabaseFeil: LocalizedError {
    case http(Int, String)

    /// Feil passord, eller innloggingen er utløpt/trukket tilbake
    public var erUtlopt: Bool {
        if case .http(let kode, _) = self { return kode == 400 || kode == 401 }
        return false
    }

    public var errorDescription: String? {
        switch self {
        case .http(let kode, let tekst):
            if let d = tekst.data(using: .utf8),
               let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
                for felt in ["msg", "message", "error_description"] {
                    if let m = j[felt] as? String { return m }
                }
            }
            return "Feil \(kode): " + String(tekst.prefix(200))
        }
    }
}

/// Én lagret innlogging i appens nøkkelring, med fornying ved behov (som Brev og Almanakk har brukt).
/// Hver app beholder sin egen oppføring (tjeneste + konto), så ingen blir logget ut.
public struct LagretInnlogging: Sendable {
    public let tjeneste: String
    public let konto: String

    public init(tjeneste: String, konto: String) {
        self.tjeneste = tjeneste
        self.konto = konto
    }

    public struct Feil: LocalizedError {
        public let errorDescription: String?
    }

    private var base: [String: Any] {
        var q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: tjeneste,
                                kSecAttrAccount as String: konto]
        #if os(macOS)
        q[kSecUseDataProtectionKeychain as String] = true
        #endif
        return q
    }

    public func les() -> SupabaseOkt? {
        var q = base
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var ut: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &ut) == errSecSuccess, let d = ut as? Data else { return nil }
        return try? JSONDecoder().decode(SupabaseOkt.self, from: d)
    }

    public func lagre(_ o: SupabaseOkt?) {
        SecItemDelete(base as CFDictionary)
        guard let o, let d = try? JSONEncoder().encode(o) else { return }
        var q = base
        q[kSecValueData as String] = d
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(q as CFDictionary, nil)
    }

    public var innloggetSom: String? { les()?.email }

    public func loggInn(epost: String, passord: String) async throws {
        do {
            lagre(try await Supabase.loggInn(epost: epost.trimmingCharacters(in: .whitespaces).lowercased(), passord: passord))
        } catch let f as SupabaseFeil {
            if f.erUtlopt { throw Feil(errorDescription: "Feil e-post eller passord.") }
            throw Feil(errorDescription: "Innloggingen feilet (\(f.localizedDescription)).")
        }
    }

    public func loggUt() { lagre(nil) }

    /// Gyldig tilgangsnøkkel, fornyet ved behov. nil = ikke logget inn.
    public func tilgang() async -> String? {
        guard var o = les() else { return nil }
        if o.gaarUtSnart {
            do { o = try await Supabase.forny(o); lagre(o) }
            catch is SupabaseFeil { lagre(nil); return nil }   // utløpt: logg inn på nytt
            catch { return o.access_token }                    // uten nett: prøv med den vi har
        }
        return o.access_token
    }
}
