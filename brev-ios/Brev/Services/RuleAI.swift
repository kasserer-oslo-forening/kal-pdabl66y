import Foundation

/// Spør Claude (Edge-funksjonen brev-regelforslag) om et godt filtermønster for en e-post.
/// Krever innloggingen i gjørelista (samme som ekte push). Nøkkelen til Claude ligger på serveren.
enum RuleAI {
    struct Forslag: Decodable, Sendable {
        struct Betingelse: Decodable, Sendable {
            let felt: String
            let op: String
            let verdi: String
        }
        let navn: String
        let forklaring: String
        let match: String
        let betingelser: [Betingelse]
        let handlinger: [String]
        let mappe: String?
        let har_vedlegg: Bool?
        let treffer_av_lignende: Int?
        /// Satt når Claude heller vil utvide en regel du har, enn å lage en ny
        let utvid_regel_id: String?
    }

    enum Feil: LocalizedError {
        case ikkeInnlogget, server(String)
        var errorDescription: String? {
            switch self {
            case .ikkeInnlogget: return "Logg inn i gjørelista for å få forslag fra Claude (Innstillinger → Gjøremål)."
            case .server(let t): return t
            }
        }
    }

    @MainActor
    static func suggest(for item: MailItem, text: String, similar: [MailItem], folders: [String],
                        rules: [(rule: MailRule, examples: [String])]) async throws -> Forslag {
        guard let tilgang = await GjorelisteInnlogging.tilgang() else { throw Feil.ikkeInnlogget }
        guard let url = URL(string: Secrets.supabaseURL + "/functions/v1/brev-regelforslag") else {
            throw Feil.server("ugyldig adresse")
        }
        let dato = DateFormatter()
        dato.dateFormat = "dd.MM.yy"
        let body: [String: Any] = [
            "fra_navn": item.senderName,
            "fra_adresse": item.senderAddress,
            "til": MailItem.all(item.info.toAddresses + item.info.ccAddresses).map(\.address),
            "emne": item.subject,
            "har_vedlegg": item.hasAttachments,
            "tekst": String(text.prefix(2500)),
            "lignende": similar.prefix(40).map {
                ["fra": "\($0.senderName) <\($0.senderAddress)>", "emne": $0.subject, "dato": dato.string(from: $0.date)]
            },
            "mapper": folders,
            // Reglene du har, så Claude kan utvide en av dem i stedet for å lage en ny
            "regler": rules.map { entry -> [String: Any] in
                let r = entry.rule
                return [
                    "id": r.id.uuidString,
                    "navn": r.name,
                    "match": r.match == .any ? "any" : "all",
                    "betingelser": r.conditions.map { ["felt": $0.field.rawValue, "op": $0.op.rawValue, "verdi": $0.value] },
                    "handlinger": r.effectiveActions.map(\.rawValue),
                    "mappe": r.folder,
                    "eksempler": entry.examples,
                ]
            },
        ]
        var request = URLRequest(url: url, timeoutInterval: 25)
        request.httpMethod = "POST"
        request.setValue(Secrets.supabaseAnonKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer " + tilgang, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let melding = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["feil"] as? String
            throw Feil.server(melding ?? "Claude svarte ikke (\(status))")
        }
        return try JSONDecoder().decode(Forslag.self, from: data)
    }
}

extension MailRule {
    /// Fyller regelen fra Claudes forslag (beholder konto og id)
    mutating func apply(_ f: RuleAI.Forslag) {
        name = f.navn
        note = f.forklaring
        match = f.match == "any" ? .any : .all
        let conds = f.betingelser.compactMap { b -> RuleCondition? in
            guard let field = RuleField(rawValue: b.felt), let op = RuleOperator(rawValue: b.op),
                  !b.verdi.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
            return RuleCondition(field: field, op: op, value: b.verdi)
        }
        if !conds.isEmpty { conditions = conds }
        let acts = f.handlinger.compactMap(RuleAction.init(rawValue:))
        if !acts.isEmpty {
            actions = acts
            action = acts.first { $0.removesFromInbox } ?? acts[0]
        }
        if let mappe = f.mappe, !mappe.isEmpty { folder = mappe }
        hasAttachment = f.har_vedlegg == true ? true : nil
    }
}
