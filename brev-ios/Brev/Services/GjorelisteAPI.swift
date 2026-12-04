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
        var mid: String?
        let id: String
        var t: String
        var done: Bool?
        let dropped: Bool?
        let d: String?
        /// Gmail-tråd (thread-f) gjøremålet peker på, når det er laget av den daglige kjøringen
        var thr: String? = nil
        /// Gjentakende gjøremål hukes ikke av fra Brev
        var gjentar: Bool? = nil
        /// Poengene gjøremålet gir når det er gjort (samme regel som i Gjøreliste)
        var pts: Int? = nil

        var isOpen: Bool { done != true && dropped != true }
        /// «Svar …»-gjøremål: hukes av når du svarer (Tor 1.12.2026)
        var isReplyTask: Bool {
            let title = t.lowercased().trimmingCharacters(in: .whitespaces)
            return title.hasPrefix("svar") || title.hasPrefix("send svar") || title.contains("svare ")
        }
    }

    struct Completed: Decodable { let id: String; let t: String; let done: Bool? }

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

    static func linkedTasks(gmailThreads: [String]) async throws -> [LinkedTask] {
        guard !gmailThreads.isEmpty else { return [] }
        return try JSONDecoder().decode([LinkedTask].self,
                                        from: try await rpc("brev_oppgaver_for_traad", ["p_thr": gmailThreads]))
    }

    /// Huker av (eller angrer) et gjøremål. nil = ingenting ble endret (allerede gjort, gjentar seg osv.)
    @discardableResult
    static func complete(taskID: String, done: Bool) async throws -> Completed? {
        let data = try await rpc("brev_fullfor_oppgave", ["p_id": taskID, "p_done": done])
        return try? JSONDecoder().decode(Completed.self, from: data)
    }

    /// Ny tittel på et gjøremål (Tor 4.12.2026: trykk på tittelen i Gjøremål-arket)
    @discardableResult
    static func rename(taskID: String, title: String) async throws -> Completed? {
        let data = try await rpc("brev_endre_oppgave", ["p_id": taskID, "p_t": title])
        return try? JSONDecoder().decode(Completed.self, from: data)
    }

    /// Dagens poeng og dagsmål, regnet ut i databasen med de samme reglene som Gjøreliste
    struct PoengStatus: Decodable, Equatable {
        var poeng: Int
        var lukket: Int
        var inn: Int
        var dagsmal: Int
        var tom_i_dag: Bool
        var tom_rekke: Int
        var ny: Bool?
    }

    static func poengStatus() async throws -> PoengStatus {
        try JSONDecoder().decode(PoengStatus.self, from: try await rpc("brev_poeng_status", [:]))
    }

    /// «svar», «svar-angre», «arkiv», «arkiv-angre» eller «tom»
    @discardableResult
    static func poeng(_ hendelse: String, id: String? = nil, tekst: String? = nil) async throws -> PoengStatus {
        var p: [String: Any] = ["p_hendelse": hendelse]
        if let id { p["p_id"] = id }
        if let tekst { p["p_tekst"] = tekst }
        return try JSONDecoder().decode(PoengStatus.self, from: try await rpc("brev_poeng", p))
    }

    /// Gjøremålet øverst i innboksen (Tor 4.12.2026): valgt i databasen ut fra frister, tid på døgnet,
    /// hvor mye som er gjort i dag og tommelen hans – det viktigste, det kjappeste eller mest for minst.
    struct NesteOppgave: Decodable, Equatable, Identifiable {
        let id: String
        let t: String
        let m: Int?
        let pts: Int?
        /// frist, start, kveld, mest eller viktigst
        let modus: String
        /// Kort forklaring, f.eks. «Kjapp start»
        let grunn: String
        let igjen: Int?
    }

    /// nil når det ikke er noe å vise
    static func nesteOppgave(hopp: [String]) async throws -> NesteOppgave? {
        let data = try await rpc("brev_neste_gjoremal", ["p_hopp": hopp])
        if String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) == "null" { return nil }
        return try JSONDecoder().decode(NesteOppgave.self, from: data)
    }

    /// «vist», «gjort», «annen», «apnet» eller «tommel» (verdi +1/-1)
    static func nesteLogg(_ hendelse: String, id: String?, modus: String?, verdi: Int? = nil) async {
        var p: [String: Any] = ["p_hendelse": hendelse]
        if let id { p["p_id"] = id }
        if let modus { p["p_modus"] = modus }
        if let verdi { p["p_verdi"] = verdi }
        _ = try? await rpc("brev_neste_logg", p)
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
        // Gjøremålslinja, poeng og avhuking skal ikke henge i et minutt på dårlig nett (standard er 60 s)
        request.timeoutInterval = 20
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
