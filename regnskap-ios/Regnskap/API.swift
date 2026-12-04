import Foundation
import Felles

/// Snakker med Supabase: RPC-en `regnskap_data`, Edge-funksjonen `regnskap` (Fiken-nøkkelen ligger bare der)
/// og gjøremålene i Gjøreliste. Ingen eksterne pakker, ingen hemmeligheter i koden.
enum API {
    static let innlogging = LagretInnlogging(tjeneste: "no.sparhell.regnskap", konto: "supabase")

    struct Feil: LocalizedError {
        let errorDescription: String?
    }

    private static func tilgang() async throws -> String {
        guard let t = await innlogging.tilgang() else { throw Feil(errorDescription: "Du er ikke logget inn.") }
        return t
    }

    private static func send(_ url: URL, _ body: [String: Any]?, timeout: TimeInterval = 60) async throws -> (Data, HTTPURLResponse) {
        let t = try await tilgang()
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = timeout
        req.setValue(Supabase.nokkel, forHTTPHeaderField: "apikey")
        req.setValue("Bearer \(t)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body ?? [:])
        let (data, resp) = try await URLSession.shared.data(for: req)
        let http = resp as? HTTPURLResponse
        let kode = http?.statusCode ?? 0
        guard (200..<300).contains(kode), let http else {
            if kode == 401 { innlogging.loggUt() }
            throw Feil(errorDescription: feiltekst(data, kode))
        }
        return (data, http)
    }

    private static func feiltekst(_ data: Data, _ kode: Int) -> String {
        if let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            for felt in ["feil", "message", "msg", "error"] { if let m = j[felt] as? String { return m } }
        }
        return "Feil \(kode): " + String((String(data: data, encoding: .utf8) ?? "").prefix(200))
    }

    static func rpc(_ navn: String, _ body: [String: Any] = [:]) async throws -> Data {
        try await send(Supabase.url.appendingPathComponent("rest/v1/rpc/\(navn)"), body).0
    }

    /// Kaller en handling i Edge-funksjonen `regnskap`
    @discardableResult
    static func funksjon(_ handling: String, _ body: [String: Any] = [:], timeout: TimeInterval = 90) async throws -> (Data, HTTPURLResponse) {
        try await send(Supabase.url.appendingPathComponent("functions/v1/regnskap/\(handling)"), body, timeout: timeout)
    }

    static func hentData() async throws -> RegnskapData {
        try JSONDecoder().decode(RegnskapData.self, from: try await rpc("regnskap_data"))
    }

    /// Bilaget i Fiken-innboksen, eller et e-postvedlegg
    static func fil(bilag: Int? = nil, vedlegg: Int? = nil) async throws -> (Data, String) {
        let data: Data, resp: HTTPURLResponse
        if let bilag {
            (data, resp) = try await funksjon("dokument", ["document_id": bilag])
        } else {
            (data, resp) = try await funksjon("vedlegg", ["id": vedlegg ?? 0])
        }
        return (data, resp.value(forHTTPHeaderField: "Content-Type") ?? "")
    }

    /// Svar fra handlingene som endrer noe i Fiken
    struct Svar: Decodable {
        var ok: Bool?
        var kjop_id: String?
        var faktura_id: String?
        var vedlagt: Bool?
        var merknad: String?
    }

    static func handling(_ navn: String, _ body: [String: Any]) async throws -> Svar {
        let (data, _) = try await funksjon(navn, body, timeout: 120)
        return (try? JSONDecoder().decode(Svar.self, from: data)) ?? Svar(ok: true)
    }

    // MARK: Gjøremål (Gjøreliste, prosjekt «oko»)

    static func oppgaver() async throws -> [Oppgave] {
        let t = try await tilgang()
        var c = URLComponents(url: Supabase.url.appendingPathComponent("rest/v1/tasks"), resolvingAgainstBaseURL: false)!
        c.queryItems = [
            URLQueryItem(name: "select", value: "id,t,d,frist,note,done,dropped"),
            URLQueryItem(name: "p", value: "eq.oko"),
            URLQueryItem(name: "done", value: "not.is.true"),
            URLQueryItem(name: "dropped", value: "not.is.true"),
            URLQueryItem(name: "order", value: "d.asc.nullslast,id"),
        ]
        var req = URLRequest(url: c.url!)
        req.setValue(Supabase.nokkel, forHTTPHeaderField: "apikey")
        req.setValue("Bearer \(t)", forHTTPHeaderField: "Authorization")
        let (data, resp) = try await URLSession.shared.data(for: req)
        let kode = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(kode) else { throw Feil(errorDescription: feiltekst(data, kode)) }
        return try JSONDecoder().decode([Oppgave].self, from: data)
    }

    /// Merker et e-postvedlegg som ferdig uten å sende det til Fiken (eller angrer det)
    static func ignorer(vedlegg: Int, angre: Bool = false) async throws {
        let t = try await tilgang()
        var c = URLComponents(url: Supabase.url.appendingPathComponent("rest/v1/regnskap_sendt"), resolvingAgainstBaseURL: false)!
        if angre { c.queryItems = [URLQueryItem(name: "vedlegg_id", value: "eq.\(vedlegg)")] }
        var req = URLRequest(url: c.url!)
        req.httpMethod = angre ? "DELETE" : "POST"
        req.setValue(Supabase.nokkel, forHTTPHeaderField: "apikey")
        req.setValue("Bearer \(t)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("resolution=merge-duplicates", forHTTPHeaderField: "Prefer")
        if !angre { req.httpBody = try JSONSerialization.data(withJSONObject: ["vedlegg_id": vedlegg, "svar": "ignorert"]) }
        let (data, resp) = try await URLSession.shared.data(for: req)
        let kode = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(kode) else { throw Feil(errorDescription: feiltekst(data, kode)) }
    }

    /// Samme funksjon som Brev bruker, så poengene i Gjøreliste telles likt
    static func fullfor(_ id: String, _ gjort: Bool) async throws {
        _ = try await rpc("brev_fullfor_oppgave", ["p_id": id, "p_done": gjort])
    }
}
