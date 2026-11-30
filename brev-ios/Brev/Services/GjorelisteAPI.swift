import Foundation

/// Snakker med Gjøreliste i Supabase gjennom brev_*-funksjonene, med Tors innlogging (GjorelisteInnlogging).
/// Den gamle felles nøkkelen (BREV_TOKEN) brukes bare til Tor har logget inn på enheten.
enum GjorelisteAPI {

    struct Project: Decodable, Hashable, Identifiable {
        let k: String
        let n: String
        var id: String { k }
    }

    struct Setup: Decodable {
        let prosjekter: [Project]
        let kontekster: [String]
    }

    /// Et gjøremål som er knyttet til en e-post (via Message-ID)
    struct LinkedTask: Decodable, Hashable {
        let mid: String
        let id: String
        let t: String
        let done: Bool?
        let dropped: Bool?
        let d: String?
    }

    /// Forslag til gjøremål som venter på godkjenning
    struct Suggestion: Decodable, Identifiable, Hashable {
        let id: UUID
        let message_id: String
        let forslag: Proposal
        let kilde: String?
    }

    struct Proposal: Codable, Hashable {
        var t: String?
        var w: String?
        var p: String?
        var c: String?
        var d: String?
    }

    struct Created: Decodable {
        let id: String
        let t: String
    }

    enum APIError: LocalizedError {
        case server(String)
        var errorDescription: String? {
            if case .server(let text) = self { return "Gjøreliste: \(text)" }
            return nil
        }
    }

    // MARK: Kall

    static func setup() async throws -> Setup {
        try JSONDecoder().decode(Setup.self, from: try await rpc("brev_oppsett", [:]))
    }

    static func createTask(_ task: [String: Any], suggestionID: UUID?) async throws -> Created {
        var params: [String: Any] = ["p_oppgave": task]
        if let suggestionID { params["p_forslag_id"] = suggestionID.uuidString }
        return try JSONDecoder().decode(Created.self, from: try await rpc("brev_lag_oppgave", params))
    }

    static func linkedTasks(messageIDs: [String]) async throws -> [LinkedTask] {
        guard !messageIDs.isEmpty else { return [] }
        return try JSONDecoder().decode([LinkedTask].self,
                                        from: try await rpc("brev_oppgaver_for_epost", ["p_mids": messageIDs]))
    }

    static func suggestions(messageIDs: [String]) async throws -> [Suggestion] {
        guard !messageIDs.isEmpty else { return [] }
        return try JSONDecoder().decode([Suggestion].self,
                                        from: try await rpc("brev_forslag", ["p_mids": messageIDs]))
    }

    static func saveSuggestion(messageID: String, account: String, subject: String, from: String,
                               received: Date, proposal: Proposal, source: String) async throws -> UUID {
        let proposalJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(proposal))
        let data = try await rpc("brev_lagre_forslag", ["p_forslag": [
            "message_id": messageID, "konto": account, "emne": subject, "fra": from,
            "mottatt": ISO8601DateFormatter().string(from: received),
            "forslag": proposalJSON, "kilde": source
        ]])
        guard let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: CharacterSet(charactersIn: "\" \n")),
              let id = UUID(uuidString: text) else { throw APIError.server("ugyldig svar") }
        return id
    }

    static func rejectSuggestion(_ id: UUID) async throws {
        _ = try await rpc("brev_avvis_forslag", ["p_id": id.uuidString])
    }

    // MARK: Hjelper

    private static func rpc(_ name: String, _ params: [String: Any]) async throws -> Data {
        guard let url = URL(string: Secrets.supabaseURL + "/rest/v1/rpc/" + name) else { throw APIError.server("ugyldig adresse") }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(Secrets.supabaseAnonKey, forHTTPHeaderField: "apikey")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var body = params
        if let tilgang = await GjorelisteInnlogging.tilgang() {
            // Logget inn i gjørelista: funksjonene godtar innloggingen (is_owner), ingen felles nøkkel trengs
            request.setValue("Bearer " + tilgang, forHTTPHeaderField: "Authorization")
            body["p_token"] = NSNull()
        } else {
            request.setValue("Bearer " + Secrets.supabaseAnonKey, forHTTPHeaderField: "Authorization")
            body["p_token"] = Secrets.brevToken
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw APIError.server("HTTP \(status) " + String((String(data: data, encoding: .utf8) ?? "").prefix(160)))
        }
        return data
    }
}
