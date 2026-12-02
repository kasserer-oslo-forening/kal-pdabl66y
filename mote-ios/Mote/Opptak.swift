import Foundation
import AVFoundation
import Speech
import Observation
import Security

// MARK: - Opptak og referat i Møter (2.12.2026, Tor: «slå sammen Referat inn i Møter»)
//
// Et opptak lagres i tabellen referat_sessions i samme format som Referat-appen og Møter-artefakten i Claude:
// segments (tekst med tidspunkt), notes (notater, spørsmål, «SAK …» og «TALER: …»-merker), summary, og i tillegg
// mote_id (møtet opptaket hører til) og talere (navnene Tor har lagt inn). Lyden tas opp i biter på 30 sekunder
// og gjøres om til tekst av taletjenesten Tor har valgt (Apple på enheten, Gemini eller OpenAI).

struct OpptakBit: Codable, Hashable, Identifiable {
    var id: String
    var t: Double
    var text: String
    var status: String?
}

struct OpptakNotat: Codable, Hashable, Identifiable {
    var id: String
    var t: Double
    var text: String
    var kind: String          // "note" eller "q" (som i Referat)
    var answer: String?

    var erTaler: Bool { text.hasPrefix("TALER: ") }
    var erSak: Bool { text.hasPrefix("SAK ") }
}

struct OpptakOppgave: Codable, Hashable { var who: String?; var what: String; var due: String? }
struct OpptakQA: Codable, Hashable { var q: String; var a: String? }

struct OpptakReferat: Codable, Hashable {
    var title: String?
    var type: String?
    var summary: String?
    var keyPoints: [String]?
    var decisions: [String]?
    var tasks: [OpptakOppgave]?
    var qa: [OpptakQA]?
    var notes: [String]?
    var open: [String]?

    /// Første avsnitt av referatet, uten overskriften «KORT SAMMENDRAG»
    var kortSammendrag: String? {
        guard let s = summary else { return nil }
        let avsnitt = s.components(separatedBy: "\n\n").map { a in
            a.split(separator: "\n").filter { l in l.rangeOfCharacter(from: .lowercaseLetters) != nil }.joined(separator: " ")
        }
        return avsnitt.first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    /// Hele referatet som lesbar tekst (Referat-appen lagrer det i deler, Møter og artefakten som én tekst)
    var somTekst: String {
        var d: [String] = []
        if let s = summary, !s.isEmpty { d.append(s) }
        func liste(_ navn: String, _ a: [String]?) { if let a, !a.isEmpty { d.append(navn + "\n" + a.map { "– " + $0 }.joined(separator: "\n")) } }
        liste("HOVEDPUNKTER", keyPoints); liste("BESLUTNINGER", decisions)
        liste("OPPGAVER", tasks?.map { [$0.who, $0.what, $0.due].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " – ") })
        liste("UAVKLART", open)
        return d.joined(separator: "\n\n")
    }
}

struct Opptak: Codable, Hashable, Identifiable {
    var id: String = UUID().uuidString.lowercased()
    var title: String = ""
    var created: String = ISO8601DateFormatter().string(from: Date())
    var dur: Double = 0
    var segments: [OpptakBit] = []
    var notes: [OpptakNotat] = []
    var summary: OpptakReferat?
    var updated: Double?
    var mote_id: String?
    /// Saken opptaket ble tatt opp under (2.12.2026: vises rett under saken i sakslista)
    var sak_id: String?
    /// «Claude følger med»: sjekker det som sies mot Tors arkiv og legger lapper i opptaket (2.12.2026)
    var vakt: Bool?
    var talere: [String]?
    var kilde: String?

    init() {}

    // Tåler felt vi ikke kjenner, eller som mangler (Referat-appen og artefakten skriver samme tabell)
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
        created = (try? c.decodeIfPresent(String.self, forKey: .created)) ?? ISO8601DateFormatter().string(from: Date())
        dur = (try? c.decodeIfPresent(Double.self, forKey: .dur)) ?? 0
        segments = (try? c.decodeIfPresent([OpptakBit].self, forKey: .segments)) ?? []
        notes = (try? c.decodeIfPresent([OpptakNotat].self, forKey: .notes)) ?? []
        summary = try? c.decodeIfPresent(OpptakReferat.self, forKey: .summary)
        updated = try? c.decodeIfPresent(Double.self, forKey: .updated)
        mote_id = try? c.decodeIfPresent(String.self, forKey: .mote_id)
        sak_id = try? c.decodeIfPresent(String.self, forKey: .sak_id)
        vakt = try? c.decodeIfPresent(Bool.self, forKey: .vakt)
        talere = try? c.decodeIfPresent([String].self, forKey: .talere)
        kilde = try? c.decodeIfPresent(String.self, forKey: .kilde)
    }

    var dato: Date { Dato.les(created) ?? Date() }

    /// Hører opptaket til saken? Satt direkte, eller merket med «Vi er her» under opptaket.
    func gjelder(_ sak: Sak) -> Bool {
        if sak_id == sak.id { return true }
        guard let nr = sak.nr, !nr.isEmpty else { return false }
        return notes.contains { $0.erSak && $0.text.hasPrefix("SAK \(nr): ") }
    }
    /// Opptaket er knyttet til minst én sak i lista
    func gjelderEn(av saker: [Sak]) -> Bool { saker.contains { gjelder($0) } }

    var harInnhold: Bool { !segments.isEmpty || !notes.isEmpty }

    /// Alt i tidsrekkefølge: tekstbiter og notater/merker
    var linjer: [OpptakLinje] {
        (segments.filter { !$0.text.isEmpty && $0.status != "fail" }.map { OpptakLinje(id: $0.id, t: $0.t, tekst: $0.text, art: .tale) }
         + notes.map { n in
            if n.erTaler { return OpptakLinje(id: n.id, t: n.t, tekst: String(n.text.dropFirst(7)), art: .taler) }
            if n.erSak { return OpptakLinje(id: n.id, t: n.t, tekst: n.text, art: .sak) }
            if n.kind == "vakt" { return OpptakLinje(id: n.id, t: n.t, tekst: n.text, art: .vakt) }
            return OpptakLinje(id: n.id, t: n.t, tekst: n.text, art: n.kind == "q" ? .sporsmal : .notat)
         })
        .sorted { $0.t == $1.t ? $0.art.rekke < $1.art.rekke : $0.t < $1.t }
    }

    /// Teksten slik KI-en får den til referatet
    var tekstForReferat: String {
        linjer.filter { $0.art != .vakt }.map { l in
            let tid = Opptak.tid(l.t)
            switch l.art {
            case .tale: return "[\(tid)] \(l.tekst)"
            case .taler: return "[\(tid)] (Nå snakker: \(l.tekst))"
            case .sak: return "[\(tid)] --- \(l.tekst) ---"
            case .notat: return "[\(tid)] NOTAT: \(l.tekst)"
            case .sporsmal: return "[\(tid)] SPØRSMÅL: \(l.tekst)"
            case .vakt: return ""
            }
        }.joined(separator: "\n")
    }

    static func tid(_ s: Double) -> String { String(format: "%02d:%02d", Int(s) / 60, Int(s) % 60) }
}

struct OpptakLinje: Identifiable, Hashable {
    enum Art: Hashable { case taler, sak, tale, notat, sporsmal, vakt
        var rekke: Int {
            switch self {
            case .sak: return 0
            case .taler: return 1
            case .tale: return 2
            case .notat: return 3
            case .sporsmal: return 4
            case .vakt: return 5
            }
        }
    }
    let id: String; let t: Double; let tekst: String; let art: Art
}

// MARK: - Taletjenester

enum Taletjeneste: String, CaseIterable, Identifiable {
    case apple, gemini, openai
    var id: String { rawValue }
    var navn: String {
        switch self {
        case .apple: "Apple (på enheten, gratis)"
        case .gemini: "Gemini"
        case .openai: "OpenAI (Whisper)"
        }
    }
    static var valgt: Taletjeneste {
        get { Taletjeneste(rawValue: UserDefaults.standard.string(forKey: "taletjeneste") ?? "") ?? .gemini }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "taletjeneste") }
    }
}

struct TaleFeil: LocalizedError {
    let melding: String
    var errorDescription: String? { melding }
}

/// Nøkler Tor selv legger inn (OpenAI). Ligger bare i nøkkelringen på enheten.
enum Nokkel {
    private static func base(_ navn: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "no.sparhell.mote.nokkel", kSecAttrAccount as String: navn]
    }
    static func hent(_ navn: String) -> String {
        var q = base(navn); q[kSecReturnData as String] = true
        var r: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &r) == errSecSuccess, let d = r as? Data else { return "" }
        return String(data: d, encoding: .utf8) ?? ""
    }
    static func lagre(_ navn: String, _ verdi: String) {
        SecItemDelete(base(navn) as CFDictionary)
        guard !verdi.isEmpty else { return }
        var q = base(navn); q[kSecValueData as String] = Data(verdi.utf8)
        SecItemAdd(q as CFDictionary, nil)
    }
}

enum Tale {
    /// Gemini-nøkkelen deles med Referat via tabellen referat_settings
    @MainActor static var geminiNokkel: String?

    @MainActor static func gjorOmTilTekst(_ fil: URL, tjeneste: Taletjeneste) async throws -> String {
        switch tjeneste {
        case .apple: return try await apple(fil)
        case .gemini: return try await gemini(fil)
        case .openai: return try await openai(fil)
        }
    }

    // Apple: talegjenkjenning på enheten (norsk bokmål). Gratis og uten nett når enheten støtter det.
    @MainActor private static func apple(_ fil: URL) async throws -> String {
        let status: SFSpeechRecognizerAuthorizationStatus = await withCheckedContinuation { k in
            SFSpeechRecognizer.requestAuthorization { k.resume(returning: $0) }
        }
        guard status == .authorized else { throw TaleFeil(melding: "Talegjenkjenning er ikke tillatt. Slå den på i Innstillinger.") }
        guard let r = SFSpeechRecognizer(locale: Locale(identifier: "nb-NO")), r.isAvailable else {
            throw TaleFeil(melding: "Apples talegjenkjenning for norsk er ikke tilgjengelig nå")
        }
        let req = SFSpeechURLRecognitionRequest(url: fil)
        req.requiresOnDeviceRecognition = r.supportsOnDeviceRecognition
        req.addsPunctuation = true
        req.shouldReportPartialResults = false
        return try await withCheckedThrowingContinuation { k in
            var ferdig = false
            r.recognitionTask(with: req) { res, err in
                guard !ferdig else { return }
                if let res, res.isFinal { ferdig = true; k.resume(returning: res.bestTranscription.formattedString) }
                else if let err {
                    ferdig = true
                    // «Ingen tale» er ikke en feil
                    if (err as NSError).code == 1110 { k.resume(returning: "") } else { k.resume(throwing: err) }
                }
            }
        }
    }

    @MainActor private static func gemini(_ fil: URL) async throws -> String {
        let nokkel = try await hentGeminiNokkel()
        let data = try Data(contentsOf: fil)
        let tekst = try await geminiKall(nokkel: nokkel, deler: [
            ["text": "Transkriber talen i dette lydklippet på norsk. Skriv det som blir sagt så ordrett som mulig, med riktig tegnsetting. Svar kun med teksten. Er det ingen tydelig tale, svar med en tom streng."],
            ["inline_data": ["mime_type": "audio/mp4", "data": data.base64EncodedString()]]
        ])
        return tekst
    }

    @MainActor static func hentGeminiNokkel() async throws -> String {
        if let k = geminiNokkel, !k.isEmpty { return k }
        struct Rad: Decodable { let gemini_key: String? }
        let rader: [Rad] = (try? await API.shared.select("referat_settings")) ?? []
        guard let k = rader.compactMap(\.gemini_key).first(where: { !$0.isEmpty }) else {
            throw TaleFeil(melding: "Fant ikke Gemini-nøkkelen (den legges inn i Referat). Velg en annen taletjeneste.")
        }
        geminiNokkel = k
        return k
    }

    static func geminiKall(nokkel: String, deler: [[String: Any]]) async throws -> String {
        var siste = "Ukjent feil"
        for modell in ["gemini-flash-latest", "gemini-3.5-flash", "gemini-flash-lite-latest"] {
            var req = URLRequest(url: URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(modell):generateContent")!)
            req.httpMethod = "POST"
            req.timeoutInterval = 180
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue(nokkel, forHTTPHeaderField: "x-goog-api-key")
            req.httpBody = try JSONSerialization.data(withJSONObject: ["contents": [["role": "user", "parts": deler]]])
            let (data, resp) = try await URLSession.shared.data(for: req)
            let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            if status == 200 {
                let deler = ((j?["candidates"] as? [[String: Any]])?.first?["content"] as? [String: Any])?["parts"] as? [[String: Any]] ?? []
                return deler.compactMap { $0["text"] as? String }.joined().trimmingCharacters(in: .whitespacesAndNewlines)
            }
            siste = (j?["error"] as? [String: Any])?["message"] as? String ?? "HTTP \(status)"
            if [400, 401, 403].contains(status) { break }
        }
        throw TaleFeil(melding: "Gemini: " + siste)
    }

    // OpenAI: gpt-4o-transcribe (Whisper-familien). Nøkkelen legges inn i appen.
    @MainActor private static func openai(_ fil: URL) async throws -> String {
        let nokkel = Nokkel.hent("openai")
        guard !nokkel.isEmpty else { throw TaleFeil(melding: "Legg inn OpenAI-nøkkelen under «Taletjeneste» først") }
        let grense = "mote-" + UUID().uuidString
        var body = Data()
        func felt(_ navn: String, _ verdi: String) {
            body.append(Data("--\(grense)\r\nContent-Disposition: form-data; name=\"\(navn)\"\r\n\r\n\(verdi)\r\n".utf8))
        }
        felt("model", "gpt-4o-transcribe")
        felt("language", "no")
        felt("response_format", "json")
        body.append(Data("--\(grense)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"bit.m4a\"\r\nContent-Type: audio/mp4\r\n\r\n".utf8))
        body.append(try Data(contentsOf: fil))
        body.append(Data("\r\n--\(grense)--\r\n".utf8))
        var req = URLRequest(url: URL(string: "https://api.openai.com/v1/audio/transcriptions")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 180
        req.setValue("Bearer \(nokkel)", forHTTPHeaderField: "Authorization")
        req.setValue("multipart/form-data; boundary=\(grense)", forHTTPHeaderField: "Content-Type")
        req.httpBody = body
        let (data, resp) = try await URLSession.shared.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard status == 200 else {
            throw TaleFeil(melding: "OpenAI: " + (((j?["error"] as? [String: Any])?["message"] as? String) ?? "HTTP \(status)"))
        }
        return (j?["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - Opptakene (lagring, synk og selve opptaket)

@MainActor @Observable
final class OpptakStore {
    static let shared = OpptakStore()

    var alle: [Opptak] = []
    var feil: String?
    /// Opptaket som tas opp nå (eller sist ble vist)
    var aktivt: Opptak?
    var tarOpp = false
    var sekunder: Double = 0
    var taler: String?
    var venter = 0
    var lagerReferat = false
    var tjeneste: Taletjeneste = Taletjeneste.valgt { didSet { Taletjeneste.valgt = tjeneste } }

    @ObservationIgnored private var opptaker: AVAudioRecorder?
    @ObservationIgnored private var bitStart: Double = 0
    @ObservationIgnored private var bitFil: URL?
    @ObservationIgnored private var bitTimer: Timer?
    @ObservationIgnored private var klokke: Timer?
    @ObservationIgnored private var startTid: Date?
    @ObservationIgnored private var forTid: Double = 0
    @ObservationIgnored private var ko: [(opptak: String, t: Double, fil: URL)] = []
    @ObservationIgnored private var arbeider = false
    @ObservationIgnored private var lagreOppgave: Task<Void, Never>?
    static let bitLengde: TimeInterval = 30

    private static var lagerFil: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("mote-opptak.json")
    }
    static var lydmappe: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        var dir = base.appendingPathComponent("mote-lyd", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var v = URLResourceValues(); v.isExcludedFromBackup = true
        try? dir.setResourceValues(v)
        return dir
    }

    private init() {
        if let d = try? Data(contentsOf: Self.lagerFil), let l = try? JSONDecoder().decode([Opptak].self, from: d) { alle = l }
    }

    private func lagreLokalt() {
        if let d = try? JSONEncoder().encode(alle) { try? d.write(to: Self.lagerFil, options: .atomic) }
    }

    func opptak(forMote id: String) -> [Opptak] { alle.filter { $0.mote_id == id }.sorted { $0.dato > $1.dato } }
    var utenMote: [Opptak] { alle.filter { $0.mote_id == nil }.sorted { $0.dato > $1.dato } }
    func erAktivt(forMote id: String?) -> Bool { tarOpp && aktivt?.mote_id == id }
    func opptak(forSak sak: Sak) -> [Opptak] { opptak(forMote: sak.mote_id).filter { $0.gjelder(sak) } }

    // MARK: Synk med referat_sessions

    private struct Rad: Decodable { let id: String; let data: Opptak?; let deleted: Bool? }

    func hent() async {
        do {
            let data = try await API.shared.rest("GET", "referat_sessions", query: [URLQueryItem(name: "select", value: "id,data,deleted")])
            let rader = try JSONDecoder().decode([Rad].self, from: data)
            var nye = alle
            for r in rader {
                if r.deleted == true { nye.removeAll { $0.id == r.id }; continue }
                guard let o = r.data, o.id == r.id else { continue }
                if tarOpp, o.id == aktivt?.id { continue }
                if let i = nye.firstIndex(where: { $0.id == o.id }) {
                    if (o.updated ?? 0) > (nye[i].updated ?? 0) { nye[i] = o }
                } else { nye.append(o) }
            }
            alle = nye
            if let a = aktivt, !tarOpp, let ny = alle.first(where: { $0.id == a.id }) { aktivt = ny }
            lagreLokalt()
            feil = nil
        } catch { feil = "Kunne ikke hente opptakene: \(error.localizedDescription)" }
    }

    /// Lagrer opptaket lokalt med en gang og i databasen like etter
    func lagre(_ o: Opptak, straks: Bool = false) {
        var o = o
        o.updated = Date().timeIntervalSince1970 * 1000
        o.kilde = o.kilde ?? "møter"
        if let i = alle.firstIndex(where: { $0.id == o.id }) { alle[i] = o } else { alle.append(o) }
        if aktivt?.id == o.id { aktivt = o }
        lagreLokalt()
        lagreOppgave?.cancel()
        let kopi = o
        lagreOppgave = Task {
            if !straks { try? await Task.sleep(for: .seconds(2)) }
            guard !Task.isCancelled else { return }
            do {
                let body = try JSONSerialization.data(withJSONObject: [[
                    "id": kopi.id,
                    "data": try JSONSerialization.jsonObject(with: JSONEncoder().encode(kopi)),
                    "deleted": false,
                    "updated_at": ISO8601DateFormatter().string(from: Date()),
                ]])
                _ = try await API.shared.rest("POST", "referat_sessions", query: [URLQueryItem(name: "on_conflict", value: "id")],
                                              body: body, prefer: "resolution=merge-duplicates,return=minimal")
                feil = nil
            } catch { feil = "Lagret på enheten, men ikke i skyen ennå" }
        }
    }

    func slett(_ o: Opptak) {
        alle.removeAll { $0.id == o.id }
        lagreLokalt()
        Task {
            _ = try? await API.shared.rest("PATCH", "referat_sessions", query: [URLQueryItem(name: "id", value: "eq.\(o.id)")],
                                           body: try JSONSerialization.data(withJSONObject: ["deleted": true, "updated_at": ISO8601DateFormatter().string(from: Date())]),
                                           prefer: "return=minimal")
        }
    }

    // MARK: Åpne og endre

    /// Viser siste opptak for møtet (eller uten møte), eller et nytt. Et pågående opptak vises alltid.
    func aapne(moteId: String?, tittel: String, opptakId: String? = nil, sak: Sak? = nil) {
        if tarOpp { return }
        if let opptakId, let o = alle.first(where: { $0.id == opptakId }) { aktivt = o; return }
        if let sak {
            // Opptaket som alt gjelder saken, ellers møtets siste opptak (saken merkes når opptaket starter), ellers et nytt
            if let a = aktivt, a.mote_id == moteId, a.gjelder(sak) { return }
            let liste = moteId.map { opptak(forMote: $0) } ?? []
            if let o = liste.first(where: { $0.gjelder(sak) }) ?? liste.first { aktivt = o; return }
            nytt(moteId: moteId, tittel: tittel); return
        }
        if let a = aktivt, a.mote_id == moteId, a.harInnhold || alle.contains(where: { $0.id == a.id }) { return }
        if let o = (moteId.map { opptak(forMote: $0) } ?? utenMote).first { aktivt = o; return }
        nytt(moteId: moteId, tittel: tittel)
    }

    func nytt(moteId: String?, tittel: String) {
        guard !tarOpp else { return }
        var o = Opptak(); o.mote_id = moteId; o.title = tittel
        aktivt = o
    }

    func velg(_ o: Opptak) { if !tarOpp { aktivt = o } }

    private func endre(_ f: (inout Opptak) -> Void) {
        guard var o = aktivt else { return }
        f(&o)
        aktivt = o
        lagre(o)
    }

    var naa: Double { tarOpp ? sekunder : (aktivt?.dur ?? 0) }

    func leggTilNotat(_ tekst: String, sporsmal: Bool = false) {
        let t = tekst.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        let tid = naa
        endre { $0.notes.append(OpptakNotat(id: UUID().uuidString, t: tid, text: t, kind: sporsmal ? "q" : "note")) }
    }

    /// Merker saken i opptaket hvis det ikke alt er saken som sist ble merket
    func merkSak(_ sak: Sak) {
        let tekst = "SAK " + (sak.nr.map { $0 + ": " } ?? "") + sak.tittel
        if aktivt?.notes.last(where: { $0.erSak })?.text == tekst { return }
        viErHer(sak)
    }

    func viErHer(_ sak: Sak) {
        let tid = naa
        let tekst = "SAK " + (sak.nr.map { $0 + ": " } ?? "") + sak.tittel
        endre { $0.notes.append(OpptakNotat(id: UUID().uuidString, t: tid, text: tekst, kind: "note")) }
    }

    func velgTaler(_ navn: String?) {
        taler = navn
        guard let navn else { return }
        let tid = naa
        endre { $0.notes.append(OpptakNotat(id: UUID().uuidString, t: tid, text: "TALER: " + navn, kind: "note")) }
    }

    func leggTilTaler(_ navn: String) {
        let n = navn.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { return }
        endre { o in var t = o.talere ?? []; t.removeAll { $0 == n }; t.append(n); o.talere = t }
        velgTaler(n)
    }

    func fjernTaler(_ navn: String) {
        endre { o in o.talere = (o.talere ?? []).filter { $0 != navn } }
        if taler == navn { taler = nil }
    }

    func settTittel(_ t: String) { endre { $0.title = t } }

    // MARK: Opptak

    func start() async {
        guard !tarOpp, aktivt != nil else { return }
        feil = nil
        guard await AVAudioApplication.requestRecordPermission() else {
            feil = "Mikrofonen er ikke tillatt. Slå den på i Innstillinger → Møter."
            return
        }
        #if os(iOS)
        do {
            let s = AVAudioSession.sharedInstance()
            try s.setCategory(.record, mode: .default)
            try s.setActive(true)
        } catch { feil = "Kunne ikke starte lyd: \(error.localizedDescription)"; return }
        #endif
        forTid = aktivt?.dur ?? 0
        sekunder = forTid
        startTid = Date()
        tarOpp = true
        nyBit()
        klokke = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let s = self.startTid else { return }
                self.sekunder = self.forTid + Date().timeIntervalSince(s)
            }
        }
        if let t = taler { velgTaler(t) }
    }

    func stopp() {
        guard tarOpp else { return }
        bitTimer?.invalidate(); klokke?.invalidate()
        avsluttBit()
        tarOpp = false
        endre { $0.dur = sekunder }
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
        lagre(aktivt!, straks: true)
    }

    private func nyBit() {
        guard let o = aktivt else { return }
        let dir = Self.lydmappe.appendingPathComponent(o.id, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let fil = dir.appendingPathComponent(UUID().uuidString + ".m4a")
        let innst: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 16000, AVNumberOfChannelsKey: 1,
                                    AVEncoderBitRateKey: 32000, AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue]
        do {
            let r = try AVAudioRecorder(url: fil, settings: innst)
            guard r.record() else { feil = "Opptaket startet ikke"; return }
            opptaker = r; bitFil = fil; bitStart = sekunder
            bitTimer = Timer.scheduledTimer(withTimeInterval: Self.bitLengde, repeats: false) { [weak self] _ in
                Task { @MainActor in guard let self, self.tarOpp else { return }; self.avsluttBit(); self.nyBit() }
            }
        } catch { feil = "Kunne ikke ta opp: \(error.localizedDescription)" }
    }

    private func avsluttBit() {
        opptaker?.stop(); opptaker = nil
        guard let fil = bitFil, let o = aktivt else { return }
        bitFil = nil
        ko.append((opptak: o.id, t: bitStart, fil: fil))
        venter = ko.count
        Task { await arbeid() }
    }

    /// Gjør bitene om til tekst, én om gangen. Feiler en bit, blir lyden liggende og kan prøves igjen.
    private func arbeid() async {
        guard !arbeider else { return }
        arbeider = true
        defer { arbeider = false; venter = ko.count }
        while let jobb = ko.first {
            do {
                let tekst = try await Tale.gjorOmTilTekst(jobb.fil, tjeneste: tjeneste)
                ko.removeFirst()
                venter = ko.count
                if !tekst.isEmpty { leverTekst(tekst, opptak: jobb.opptak, t: jobb.t) }
            } catch {
                feil = "Tekst mangler for \(ko.count) bit(er): \(error.localizedDescription)"
                return
            }
        }
    }

    func provIgjen() { Task { await arbeid() } }

    private func leverTekst(_ tekst: String, opptak id: String, t: Double) {
        let bit = OpptakBit(id: UUID().uuidString, t: t, text: tekst)
        if aktivt?.id == id { endre { $0.segments.append(bit) } }
        else if var o = alle.first(where: { $0.id == id }) { o.segments.append(bit); lagre(o) }
        if let o = (aktivt?.id == id ? aktivt : alle.first(where: { $0.id == id })), o.vakt == true {
            Task { await sjekk(o, t: t) }
        }
    }

    // MARK: Claude følger med (Edge-funksjonen mote-vakt: Haiku vakter, Sonnet sjekker funn)

    func settVakt(_ på: Bool) { endre { $0.vakt = på } }

    private struct VaktSvar: Decodable {
        struct Lapp: Decodable { let lapp: String?; let pastand: String?; let status: String? }
        let lapper: [Lapp]
    }

    /// Sender de siste bitene (ca. ett minutt) til vakta og legger lappene den gir i opptaket
    private func sjekk(_ o: Opptak, t: Double) async {
        let biter = o.segments.filter { $0.t >= t - 45 && $0.status != "fail" }.map(\.text).joined(separator: " ")
        guard biter.count > 60 else { return }
        let sak = o.notes.last(where: { $0.erSak && $0.t <= t })?.text.replacingOccurrences(of: "SAK ", with: "")
        var b: [String: Any] = ["tekst": biter]
        if let m = o.mote_id { b["mote_id"] = m }
        if let sak { b["sak"] = sak }
        do {
            let data = try await API.shared.raw("functions/v1/mote-vakt", body: try JSONSerialization.data(withJSONObject: b), timeout: 90)
            let svar = try JSONDecoder().decode(VaktSvar.self, from: data)
            for l in svar.lapper {
                guard let tekst = l.lapp, !tekst.isEmpty else { continue }
                let notat = OpptakNotat(id: UUID().uuidString, t: t, text: tekst, kind: "vakt")
                let f: (inout Opptak) -> Void = { op in
                    // Samme påstand to ganger på rad gir bare én lapp
                    if !op.notes.contains(where: { $0.kind == "vakt" && $0.text == tekst }) { op.notes.append(notat) }
                }
                if aktivt?.id == o.id { endre(f) } else if var x = alle.first(where: { $0.id == o.id }) { f(&x); lagre(x) }
            }
        } catch { /* vakta er et tillegg – opptaket går videre uansett */ }
    }

    // MARK: Referat (Gemini, som i Referat-appen)

    func lagReferat(saker: [Sak], mote: Mote?) async {
        guard let o = aktivt, o.harInnhold else { return }
        lagerReferat = true
        defer { lagerReferat = false }
        do {
            let nokkel = try await Tale.hentGeminiNokkel()
            let liste = saker.map { "– " + ($0.nr.map { $0 + " " } ?? "") + $0.tittel }.joined(separator: "\n")
            let prompt = """
            Du lager referat av et møte på norsk bokmål for Tor Sparhell. Transkripsjonen er automatisk og kan ha feilhørte ord.
            «(Nå snakker: X)» viser hvem som snakket fra det tidspunktet (markert for hånd, kan mangle). «--- SAK … ---» viser når møtet gikk over til en sak.
            NOTAT og SPØRSMÅL er Tors egne notater. Ikke finn på noe.

            Skriv uten markdown-tegn, med disse delene:
            KORT SAMMENDRAG (3–5 setninger)
            \(saker.isEmpty ? "HOVEDPUNKTER (punktliste med «–»)" : "PER SAK (for hver sak som ble behandlet: hva som ble sagt, av hvem, og hva som ble bestemt)")
            BESLUTNINGER (eller «Ingen tydelige»)
            OPPGAVER (hvem gjør hva, frist hvis nevnt)
            MINE NOTATER (Tors notater, renskrevet og satt i sammenheng)
            UAVKLART / TIL NESTE MØTE

            Møte: \(mote?.tittel ?? o.title)
            \(saker.isEmpty ? "" : "Saksliste:\n" + liste)

            TRANSKRIPSJON:
            \(o.tekstForReferat)
            """
            let tekst = try await Tale.geminiKall(nokkel: nokkel, deler: [["text": prompt]])
            endre { $0.summary = OpptakReferat(title: mote?.tittel, summary: tekst) }
            lagre(aktivt!, straks: true)
        } catch { feil = "Kunne ikke lage referat: \(error.localizedDescription)" }
    }
}
