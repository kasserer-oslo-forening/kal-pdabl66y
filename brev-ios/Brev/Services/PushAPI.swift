import Foundation

/// Kall til Supabase-funksjonene for ekte push (brev_push_*). Krever innloggingen i gjørelista.
enum PushAPI {
    enum Feil: LocalizedError {
        case ikkeInnlogget, server(String)
        var errorDescription: String? {
            switch self {
            case .ikkeInnlogget: return "Logg inn i gjørelista først (Innstillinger → Gjøremål → Gjøreliste-konto)."
            case .server(let t): return "Push-serveren: \(t)"
            }
        }
    }

    @discardableResult
    static func rpc(_ name: String, _ params: [String: Any] = [:]) async throws -> Data {
        guard let tilgang = await GjorelisteInnlogging.tilgang() else { throw Feil.ikkeInnlogget }
        guard let url = URL(string: Secrets.supabaseURL + "/rest/v1/rpc/" + name) else { throw Feil.server("ugyldig adresse") }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue(Secrets.supabaseAnonKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer " + tilgang, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: params)
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw Feil.server("HTTP \(status) " + String((String(data: data, encoding: .utf8) ?? "").prefix(160)))
        }
        return data
    }

    /// Er ekte push slått på på denne enheten? (Brev varsler da ikke selv fra bakgrunnssjekken.)
    static let aktivNokkel = "brev.ektePush"
    static var aktiv: Bool { UserDefaults.standard.bool(forKey: aktivNokkel) }
}
