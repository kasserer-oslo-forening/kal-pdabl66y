import Foundation
import Security
import SwiftUI

/// Innlogging i gjørelista (Supabase) med Tors vanlige e-post og passord, som de andre appene (01.12.2026).
/// Erstatter den felles nøkkelen BREV_TOKEN som var bakt inn i appen. Hver enhet (iPhone, Mac) logger inn én gang;
/// innloggingen lagres bare i nøkkelringen på denne enheten (ikke synket, fordi Supabase bytter nøkkel ved hver fornying).
enum GjorelisteInnlogging {
    private struct Okt: Codable { var access_token: String; var refresh_token: String; var expires_at: Double; var email: String? }
    private struct Svar: Decodable { let access_token: String; let refresh_token: String; let expires_in: Double?; let user: Bruker? }
    private struct Bruker: Decodable { let email: String? }

    private static let konto = "gjoreliste-okt"
    private static var base: [String: Any] {
        var q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: "no.sparhell.brev.gjoreliste",
                                kSecAttrAccount as String: konto]
        #if os(macOS)
        q[kSecUseDataProtectionKeychain as String] = true
        #endif
        return q
    }

    private static func les() -> Okt? {
        var q = base
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var ut: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &ut) == errSecSuccess, let d = ut as? Data else { return nil }
        return try? JSONDecoder().decode(Okt.self, from: d)
    }

    private static func lagre(_ o: Okt?) {
        SecItemDelete(base as CFDictionary)
        guard let o, let d = try? JSONEncoder().encode(o) else { return }
        var q = base
        q[kSecValueData as String] = d
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(q as CFDictionary, nil)
    }

    static var innloggetSom: String? { les()?.email }

    private static func auth(_ grant: String, _ body: [String: Any]) async throws -> Okt {
        var c = URLComponents(string: Secrets.supabaseURL + "/auth/v1/token")!
        c.queryItems = [URLQueryItem(name: "grant_type", value: grant)]
        var r = URLRequest(url: c.url!)
        r.httpMethod = "POST"
        r.setValue(Secrets.supabaseAnonKey, forHTTPHeaderField: "apikey")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await URLSession.shared.data(for: r)
        let kode = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(kode) else {
            if kode == 400 || kode == 401 { throw GjorelisteAPI.APIError.server("feil e-post eller passord") }
            throw GjorelisteAPI.APIError.server("innlogging feilet (HTTP \(kode))")
        }
        let s = try JSONDecoder().decode(Svar.self, from: data)
        return Okt(access_token: s.access_token, refresh_token: s.refresh_token,
                   expires_at: Date().timeIntervalSince1970 + (s.expires_in ?? 3600), email: s.user?.email ?? les()?.email)
    }

    static func loggInn(epost: String, passord: String) async throws {
        lagre(try await auth("password", ["email": epost.trimmingCharacters(in: .whitespaces).lowercased(), "password": passord]))
    }

    static func loggUt() { lagre(nil) }

    /// Gyldig tilgangsnøkkel, fornyet ved behov. nil = ikke logget inn (da brukes den gamle nøkkelen).
    static func tilgang() async -> String? {
        guard var o = les() else { return nil }
        if o.expires_at - 60 < Date().timeIntervalSince1970 {
            do { o = try await auth("refresh_token", ["refresh_token": o.refresh_token]); lagre(o) }
            catch let e as GjorelisteAPI.APIError { _ = e; lagre(nil); return nil }   // utløpt: logg inn på nytt
            catch { return o.access_token }   // uten nett: prøv med den vi har
        }
        return o.access_token
    }
}

/// Skjema for innlogging i gjørelista (Innstillinger → Gjøremål på iPhone, Innstillinger → Generelt på Mac)
struct GjorelisteInnloggingView: View {
    @State private var epost = ""
    @State private var passord = ""
    @State private var feil: String?
    @State private var jobber = false
    @State private var som = GjorelisteInnlogging.innloggetSom

    var body: some View {
        Form {
            if let som {
                Section {
                    LabeledContent("Logget inn som", value: som)
                    Button("Logg ut", role: .destructive) { GjorelisteInnlogging.loggUt(); self.som = nil }
                } footer: {
                    Text("Brev lager gjøremål og henter forslag med innloggingen din. Den ligger bare i nøkkelringen på denne enheten.")
                }
            } else {
                Section {
                    TextField("E-post", text: $epost)
                        .textContentType(.username)
                        #if os(iOS)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        #endif
                        .autocorrectionDisabled()
                    SecureField("Passord", text: $passord)
                        .textContentType(.password)
                    Button {
                        Task {
                            jobber = true; feil = nil
                            do { try await GjorelisteInnlogging.loggInn(epost: epost, passord: passord); som = GjorelisteInnlogging.innloggetSom ?? epost; passord = "" }
                            catch { feil = error.localizedDescription }
                            jobber = false
                        }
                    } label: {
                        if jobber { ProgressView() } else { Text("Logg inn") }
                    }
                    .disabled(jobber || epost.isEmpty || passord.isEmpty)
                    if let feil { Text(feil).foregroundStyle(.red) }
                } footer: {
                    Text("Samme e-post og passord som i Gjøreliste. Gjøres én gang på hver enhet.")
                }
            }
        }
        .navigationTitle("Gjøreliste")
    }
}
