import Foundation
import AuthenticationServices
import CryptoKit
#if os(iOS)
import UIKit
#else
import AppKit
#endif

public enum GoogleAuthError: LocalizedError {
    case cancelled, noCode, noRefreshToken, needsSignIn, server(String)
    public var errorDescription: String? {
        switch self {
        case .cancelled: return "Innloggingen ble avbrutt."
        case .noCode, .noRefreshToken: return "Google svarte ikke som forventet. Prøv å logge inn på nytt."
        case .needsSignIn: return GoogleAuth.oppsett.utgattTekst
        case .server(let text): return "Google: \(text)"
        }
    }
}

/// Det hver app må sette før første innlogging (i appens init).
public struct GoogleOppsett: Sendable {
    /// Hvilke Google-tilganger appen ber om (mellomromsdelt)
    public var scopes: String
    /// Teksten brukeren ser når innloggingen har gått ut – si hvor i appen man logger inn på nytt
    public var utgattTekst: String
    /// Henter lagret refresh token for kontoen fra appens nøkkelring
    public var refreshToken: @Sendable (UUID) -> String?

    public init(scopes: String, utgattTekst: String, refreshToken: @escaping @Sendable (UUID) -> String?) {
        self.scopes = scopes
        self.utgattTekst = utgattTekst
        self.refreshToken = refreshToken
    }
}

/// «Logg inn med Google» (OAuth 2.0 med PKCE), felles for Almanakk, Brev og senere de andre appene.
/// Appen lagrer bare en «refresh token» i nøkkelringen – aldri passordet ditt.
public actor GoogleAuth {
    public static let shared = GoogleAuth()

    /// Settes av appen ved oppstart (GoogleAuth.oppsett = GoogleOppsett(...))
    nonisolated(unsafe) public static var oppsett = GoogleOppsett(
        scopes: "openid email",
        utgattTekst: "Google-innloggingen har gått ut. Logg inn på nytt under Innstillinger.",
        refreshToken: { _ in nil })

    /// OAuth-klienten «Brev iOS» i Google Cloud-prosjektet brev-516113 (torsparhell@gmail.com)
    public static let clientID = "519873067283-3ncrts506266do5o4nvgafrrvbj5a5ne.apps.googleusercontent.com"
    public static var redirectScheme: String {
        "com.googleusercontent.apps." + clientID.replacingOccurrences(of: ".apps.googleusercontent.com", with: "")
    }
    public static var redirectURI: String { redirectScheme + ":/oauthredirect" }
    public static var scopes: String { oppsett.scopes }

    private static let tokenURL = URL(string: "https://oauth2.googleapis.com/token")!

    public struct SignInResult: Sendable {
        public let email: String
        public let refreshToken: String
        public let accessToken: String
        public let expiresIn: Double
    }

    private var cache: [UUID: (token: String, expires: Date)] = [:]

    // MARK: Innlogging

    @MainActor
    public static func signIn(hint: String?) async throws -> SignInResult {
        let verifier = randomString(64)
        let challenge = base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))

        var c = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        c.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: scopes),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "access_type", value: "offline"),
            URLQueryItem(name: "include_granted_scopes", value: "true"),
            URLQueryItem(name: "prompt", value: "consent")
        ]
        if let hint, !hint.isEmpty { c.queryItems?.append(URLQueryItem(name: "login_hint", value: hint)) }

        let callback = try await WebAuth.start(url: c.url!, scheme: redirectScheme)
        guard let code = URLComponents(url: callback, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "code" })?.value else {
            throw GoogleAuthError.noCode
        }

        let tokens = try await tokenRequest([
            "client_id": clientID,
            "code": code,
            "code_verifier": verifier,
            "grant_type": "authorization_code",
            "redirect_uri": redirectURI
        ])
        guard let refresh = tokens.refresh_token else { throw GoogleAuthError.noRefreshToken }
        let email = try await fetchEmail(accessToken: tokens.access_token ?? "")
        return SignInResult(email: email, refreshToken: refresh,
                            accessToken: tokens.access_token ?? "", expiresIn: tokens.expires_in ?? 3000)
    }

    /// Husk den ferske tilgangsnøkkelen fra innloggingen, så første henting går rett på.
    public func remember(_ result: SignInResult, for id: UUID) {
        cache[id] = (result.accessToken, Date().addingTimeInterval(result.expiresIn))
    }

    public func forget(_ id: UUID) { cache[id] = nil }

    // MARK: Tilgangsnøkkel (fornyes automatisk)

    public func accessToken(for id: UUID) async throws -> String {
        if let c = cache[id], c.expires.timeIntervalSinceNow > 60 { return c.token }
        guard let refresh = Self.oppsett.refreshToken(id), !refresh.isEmpty else { throw GoogleAuthError.needsSignIn }
        let tokens = try await Self.tokenRequest([
            "client_id": Self.clientID,
            "refresh_token": refresh,
            "grant_type": "refresh_token"
        ])
        guard let token = tokens.access_token else { throw GoogleAuthError.needsSignIn }
        cache[id] = (token, Date().addingTimeInterval(tokens.expires_in ?? 3000))
        return token
    }

    // MARK: Nettverk

    private struct TokenResponse: Decodable {
        let access_token: String?
        let expires_in: Double?
        let refresh_token: String?
        let error: String?
        let error_description: String?
    }

    private static func tokenRequest(_ fields: [String: String]) async throws -> TokenResponse {
        var request = URLRequest(url: tokenURL)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        request.httpBody = fields
            .map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }
            .joined(separator: "&")
            .data(using: .utf8)
        let (data, _) = try await URLSession.shared.data(for: request)
        let response = try JSONDecoder().decode(TokenResponse.self, from: data)
        if let error = response.error {
            if error == "invalid_grant" { throw GoogleAuthError.needsSignIn }
            throw GoogleAuthError.server(response.error_description ?? error)
        }
        return response
    }

    private static func fetchEmail(accessToken: String) async throws -> String {
        var request = URLRequest(url: URL(string: "https://openidconnect.googleapis.com/v1/userinfo")!)
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        let (data, _) = try await URLSession.shared.data(for: request)
        struct Info: Decodable { let email: String? }
        guard let email = try JSONDecoder().decode(Info.self, from: data).email else {
            throw GoogleAuthError.server("fant ikke e-postadressen")
        }
        return email
    }

    private static func randomString(_ length: Int) -> String {
        let chars = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return String((0..<length).map { _ in chars.randomElement()! })
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

/// Viser Googles innloggingsside i et sikkert nettleservindu fra iOS.
@MainActor
public final class WebAuth: NSObject, ASWebAuthenticationPresentationContextProviding {
    private static var current: WebAuth?
    private var session: ASWebAuthenticationSession?

    public static func start(url: URL, scheme: String) async throws -> URL {
        let auth = WebAuth()
        current = auth
        defer { current = nil }
        return try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: scheme) { callback, error in
                if let callback {
                    continuation.resume(returning: callback)
                } else if let error = error as? ASWebAuthenticationSessionError, error.code == .canceledLogin {
                    continuation.resume(throwing: GoogleAuthError.cancelled)
                } else {
                    continuation.resume(throwing: error ?? GoogleAuthError.noCode)
                }
            }
            session.presentationContextProvider = auth
            session.prefersEphemeralWebBrowserSession = false
            auth.session = session
            session.start()
        }
    }

    nonisolated public func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            #if os(iOS)
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            return scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? ASPresentationAnchor()
            #else
            return NSApplication.shared.keyWindow ?? NSApplication.shared.windows.first ?? ASPresentationAnchor()
            #endif
        }
    }
}
