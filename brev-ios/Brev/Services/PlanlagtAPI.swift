import Foundation

/// «Send senere» fra serveren (Tor 2.12.2026): e-posten legges i tabellen brev_planlagt i Supabase,
/// og brev-push sender den når tidspunktet kommer, også når telefonen sover.
/// Bruker innloggingen i gjørelista (samme som Ekte push).
enum PlanlagtAPI {
    struct Status: Decodable {
        let id: UUID
        let status: String
        let feil: String?
    }

    private static func request(_ path: String, body: Any, prefer: String? = nil) async throws -> Data {
        guard let tilgang = await GjorelisteInnlogging.tilgang() else { throw PushAPI.Feil.ikkeInnlogget }
        guard let url = URL(string: Secrets.supabaseURL + path) else { throw PushAPI.Feil.server("ugyldig adresse") }
        var r = URLRequest(url: url, timeoutInterval: 60)
        r.httpMethod = "POST"
        r.setValue(Secrets.supabaseAnonKey, forHTTPHeaderField: "apikey")
        r.setValue("Bearer " + tilgang, forHTTPHeaderField: "Authorization")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let prefer { r.setValue(prefer, forHTTPHeaderField: "Prefer") }
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: r)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw PushAPI.Feil.server("HTTP \(status) " + String((String(data: data, encoding: .utf8) ?? "").prefix(160)))
        }
        return data
    }

    static func lastOpp(konto: UUID, sendAt: Date, smtpHost: String, smtpPort: Int, fra: String, mottakere: [String],
                        raw: String, messageID: String?, emne: String, lagreSendt: Bool) async throws -> UUID {
        let iso = ISO8601DateFormatter().string(from: sendAt)
        var row: [String: Any] = [
            "konto_id": konto.uuidString.lowercased(), "send_at": iso, "smtp_host": smtpHost, "smtp_port": smtpPort,
            "fra": fra, "mottakere": mottakere, "raw": raw, "emne": emne, "lagre_sendt": lagreSendt,
        ]
        if let messageID { row["message_id"] = messageID }
        let data = try await request("/rest/v1/brev_planlagt?select=id", body: row, prefer: "return=representation")
        struct Rad: Decodable { let id: UUID }
        guard let id = try JSONDecoder().decode([Rad].self, from: data).first?.id else {
            throw PushAPI.Feil.server("fikk ikke id tilbake")
        }
        return id
    }

    static func status(_ ids: [UUID]) async throws -> [Status] {
        let data = try await request("/rest/v1/rpc/brev_planlagt_status", body: ["p_ids": ids.map { $0.uuidString.lowercased() }])
        return try JSONDecoder().decode([Status].self, from: data)
    }

    /// true = tatt bort før den ble sendt
    static func avbryt(_ id: UUID) async throws -> Bool {
        let data = try await request("/rest/v1/rpc/brev_planlagt_avbryt", body: ["p_id": id.uuidString.lowercased()])
        return (try? JSONDecoder().decode(Bool.self, from: data)) ?? false
    }
}
