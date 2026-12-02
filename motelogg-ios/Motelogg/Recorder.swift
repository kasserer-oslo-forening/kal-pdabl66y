import Foundation
import AVFoundation
import Observation
import ActivityKit

// MARK: - Opptak: tar opp i biter (16 kHz mono AAC, 32 kbit/s fra 1.3) og sender hver bit til transkripsjon
// AAC tar ca. 14 MB i timen (8 timer ≈ 115 MB). WAV tok 115 MB i timen. Virker ikke AAC, brukes WAV som før.

@MainActor
@Observable
final class Recorder {
    var session = RecSession() { didSet { onSessionChange?(session) } }
    /// Lagrer endringene i opptaket, også når opptaksskjermen ikke vises
    var onSessionChange: ((RecSession) -> Void)?
    var isRecording = false
    /// Pause (1.3): opptaket er i gang, men ingen lyd tas opp. Klokka og tidsmerkene står stille.
    var isPaused = false
    var elapsed: TimeInterval = 0
    /// Biter som venter på tekst (ligger trygt på disk i Transkripsjon-køen)
    var pending: Int { Transkripsjon.shared.ventende(session.id) }
    var lastError: String?
    var chunkSeconds: Double = 60

    private var recorder: AVAudioRecorder?
    private var currentURL: URL?
    private var chunkStart: TimeInterval = 0
    private var chunkTimer: Timer?
    private var clockTimer: Timer?
    private var accumulated: TimeInterval = 0
    private var runStart: Date?
    private var currentRelative: String?
    private var observing = false

    var statusText: String {
        if isPaused { return pending > 0 ? "Pause · \(pending) bit(er) behandles" : "Pause" }
        if isRecording { return pending > 0 ? "Tar opp · \(pending) bit(er) behandles" : "Tar opp" }
        return pending > 0 ? "Behandler \(pending) bit(er) …" : "Klar"
    }

    var liveMinute: Int? { isRecording && !isPaused ? Int(elapsed / 60) : nil }

    func start() async {
        lastError = nil
        Avspiller.shared.stopp()
        guard await AVAudioApplication.requestRecordPermission() else {
            lastError = "Mikrofonen er ikke tillatt. Slå den på under Innstillinger → Referat."
            return
        }
        do {
            let s = AVAudioSession.sharedInstance()
            try s.setCategory(.record, mode: .default)
            try s.setActive(true)
        } catch {
            lastError = "Kunne ikke starte lyd: \(error.localizedDescription)"
            return
        }
        observeInterruptions()
        koble()
        accumulated = session.dur
        isRecording = true
        runStart = Date()
        startChunk()
        clockTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        startAktivitet()
    }

    // MARK: Live Activity (Dynamic Island og låseskjermen)
    private var aktivitet: Activity<ReferatAktivitet>?

    private func startAktivitet() {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let state = ReferatAktivitet.ContentState(start: Date().addingTimeInterval(-accumulated),
                                                  tittel: session.title.isEmpty ? "Opptak" : session.title)
        aktivitet = try? Activity.request(attributes: ReferatAktivitet(), content: .init(state: state, staleDate: nil))
    }

    private func stoppAktivitet() {
        guard let a = aktivitet else { return }
        aktivitet = nil
        Task { await a.end(nil, dismissalPolicy: .immediate) }
    }

    /// Pause: biten som tas opp sendes til transkripsjon, og ingenting tas opp før du fortsetter.
    func pause() {
        guard isRecording, !isPaused else { return }
        finishChunk()
        clockTimer?.invalidate()
        tick()
        accumulated = elapsed
        session.dur = elapsed
        runStart = nil
        isPaused = true
        stoppAktivitet()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    func fortsett() async {
        guard isRecording, isPaused else { return }
        do {
            let s = AVAudioSession.sharedInstance()
            try s.setCategory(.record, mode: .default)
            try s.setActive(true)
        } catch {
            lastError = "Kunne ikke fortsette: \(error.localizedDescription)"
            return
        }
        isPaused = false
        runStart = Date()
        startChunk()
        clockTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        startAktivitet()
    }

    func stop() {
        guard isRecording else { return }
        let varPause = isPaused
        isRecording = false
        isPaused = false
        if varPause {
            // Klokka står allerede stille, og lyden er sendt
            session.dur = accumulated
            elapsed = accumulated
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            return
        }
        finishChunk()
        clockTimer?.invalidate()
        tick()
        accumulated = elapsed
        session.dur = elapsed
        runStart = nil
        stoppAktivitet()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func tick() {
        if let runStart { elapsed = accumulated + Date().timeIntervalSince(runStart) }
    }

    func addNote(_ raw: String, minute: Int?) {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let kind = text.hasPrefix("?") ? "q" : "note"
        if kind == "q" { text = String(text.dropFirst()).trimmingCharacters(in: .whitespaces) }
        tick()
        let t: Double = minute.map { Double($0 * 60) + 30 } ?? (isRecording ? elapsed : session.dur)
        session.notes.append(Note(id: newId(), t: t, text: text, kind: kind, answer: ""))
    }

    /// Teksten fra køen går rett inn i opptaket som vises
    func koble() {
        Transkripsjon.shared.live[session.id] = { [weak self] seg in
            guard let self else { return }
            if seg.status == "fail" {
                if !self.session.segments.contains(where: { $0.id == seg.id }) { self.session.segments.append(seg) }
            } else {
                self.session.segments.removeAll { $0.id == "feil-\(Int(seg.t))" }
                self.session.segments.append(seg)
            }
            self.session.segments.sort { $0.t < $1.t }
        }
    }

    func frakoble() { Transkripsjon.shared.live[session.id] = nil }

    /// Faller tilbake til WAV resten av økten hvis AAC ikke kan tas opp på denne telefonen
    private static var aacVirker = true

    private func startChunk() {
        var startet = false
        if Self.aacVirker {
            let (url, relativ) = Transkripsjon.nyFil(opptak: session.id, filtype: "aac")
            let aac: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 16000,
                AVNumberOfChannelsKey: 1,
                AVEncoderBitRateKey: 32000,
                AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
            ]
            if let r = try? AVAudioRecorder(url: url, settings: aac), r.record() {
                recorder = r; currentURL = url; currentRelative = relativ; startet = true
            } else {
                Self.aacVirker = false
                try? FileManager.default.removeItem(at: url)
            }
        }
        if !startet {
            let (url, relativ) = Transkripsjon.nyFil(opptak: session.id, filtype: "wav")
            let wav: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: 16000,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false
            ]
            do {
                let r = try AVAudioRecorder(url: url, settings: wav)
                r.record()
                recorder = r; currentURL = url; currentRelative = relativ
            } catch {
                lastError = "Opptak feilet: \(error.localizedDescription)"
                stop()
                return
            }
        }
        tick()
        chunkStart = elapsed
        chunkTimer = Timer.scheduledTimer(withTimeInterval: max(10, chunkSeconds), repeats: false) { [weak self] _ in
            Task { @MainActor in self?.rotate() }
        }
    }

    private func rotate() {
        finishChunk()
        if isRecording { startChunk() }
    }

    private func finishChunk() {
        chunkTimer?.invalidate()
        chunkTimer = nil
        recorder?.stop()
        recorder = nil
        if currentURL != nil, let rel = currentRelative {
            // Biten ligger allerede i lydmappa; køen tar seg av resten (også uten nett og om appen lukkes)
            Transkripsjon.shared.leggTil(relativ: rel, opptak: session.id, at: chunkStart)
        }
        currentURL = nil
        currentRelative = nil
    }

    // Telefonsamtaler o.l. avbryter opptaket; vi fortsetter når avbruddet er over.
    private func observeInterruptions() {
        guard !observing else { return }
        observing = true
        NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            Task { @MainActor in self?.handleInterruption(raw) }
        }
    }

    private func handleInterruption(_ raw: UInt?) {
        guard isRecording, !isPaused, let raw, let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        switch type {
        case .began: finishChunk()
        case .ended:
            try? AVAudioSession.sharedInstance().setActive(true)
            startChunk()
        @unknown default: break
        }
    }
}

// MARK: - Gemini (bytt eller legg til en annen tjeneste her senere, f.eks. Claude for oppsummering)

struct ServiceError: LocalizedError {
    let message: String
    var status = 0
    var errorDescription: String? { message }
}

@MainActor
enum Gemini {
    static var key: String { GeminiNokkel.verdi }
    static var vocab: [String] {
        (UserDefaults.standard.string(forKey: "vocab") ?? "").split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.prefix(100).map { $0 }
    }
    static var model: String {
        let m = UserDefaults.standard.string(forKey: "geminiModel") ?? ""
        return m.isEmpty ? "gemini-flash-latest" : m
    }
    private static var transcribeModelWorks = true

    /// Gemini 3.5 Transcribe (laget for tale, norsk nb-NO). Faller tilbake til vanlig Gemini.
    static func transcribe(lyd: Data, mime: String) async throws -> String {
        guard !key.isEmpty else { throw ServiceError(message: "Mangler Gemini-nøkkel i Innstillinger") }
        let b64 = lyd.base64EncodedString()
        if transcribeModelWorks {
            do {
                let t = try await interact(b64: b64, mime: mime)
                if !t.isEmpty { return t }
            } catch let e as ServiceError where e.status == 400 || e.status == 404 {
                transcribeModelWorks = false
            }
        }
        let hint = vocab.isEmpty ? "" : " Ord og navn som kan forekomme: " + vocab.joined(separator: ", ")
        return try await call(parts: [
            ["text": "Transkriber talen i dette lydklippet på norsk. Skriv det som blir sagt så ordrett som mulig, men med riktig tegnsetting og hele setninger. Svar kun med teksten. Er det ingen tydelig tale, svar med en tom streng." + hint],
            ["inline_data": ["mime_type": mime, "data": b64]]
        ])
    }

    private static func interact(b64: String, mime: String) async throws -> String {
        var cfg: [String: Any] = ["language_codes": ["nb-NO"], "mode": "smart"]
        if !vocab.isEmpty { cfg["custom_vocabulary"] = vocab }
        let body: [String: Any] = [
            "model": "gemini-3.5-transcribe",
            "input": [["type": "audio", "data": b64, "mime_type": mime]],
            "generation_config": ["transcription_config": cfg]
        ]
        var req = URLRequest(url: URL(string: "https://generativelanguage.googleapis.com/v1beta/interactions")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 120
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await URLSession.shared.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        var json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard (200..<300).contains(status) else {
            let msg = (json["error"] as? [String: Any])?["message"] as? String ?? "HTTP \(status)"
            throw ServiceError(message: msg, status: status)
        }
        // Svaret kan komme før teksten er ferdig: spør igjen til den er klar
        func done(_ j: [String: Any]) -> Bool { ["completed", "succeeded", "done"].contains((j["status"] as? String ?? "").lowercased()) }
        var i = 0
        while let id = json["id"] as? String, !done(json), read(json).isEmpty, i < 40 {
            if ["failed", "cancelled", "canceled", "error"].contains((json["status"] as? String ?? "").lowercased()) {
                throw ServiceError(message: "Transkripsjon feilet")
            }
            try await Task.sleep(for: .seconds(1.5))
            var g = URLRequest(url: URL(string: "https://generativelanguage.googleapis.com/v1beta/interactions/\(id)")!)
            g.setValue(key, forHTTPHeaderField: "x-goog-api-key")
            let (d2, _) = try await URLSession.shared.data(for: g)
            json = (try? JSONSerialization.jsonObject(with: d2)) as? [String: Any] ?? json
            i += 1
        }
        return read(json)
    }

    private static func read(_ j: [String: Any]) -> String {
        if let t = j["output_text"] as? String { return t.trimmingCharacters(in: .whitespacesAndNewlines) }
        let steps = (j["steps"] as? [[String: Any]] ?? []).filter { s in
            let type = s["type"] as? String ?? ""
            return type.isEmpty || type.lowercased().contains("output") || type.lowercased().contains("model")
        }
        let texts = steps.flatMap { $0["content"] as? [[String: Any]] ?? [] }.compactMap { $0["text"] as? String }
        return texts.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func summarize(_ s: RecSession) async throws -> Summary {
        let prompt = """
        Du lager referat av et opptak på norsk. Det kan være et møte, seminar, konferanse, foredrag eller en samtale. Transkripsjonen er automatisk (kan ha feilhørte ord, ingen talernavn). Linjer merket [MITT NOTAT] og [MITT SPØRSMÅL] er brukerens egne notater, knyttet til minuttet de står under.

        Regler:
        - Se alltid etter beslutninger og oppgaver, men ta dem bare med hvis de faktisk forekommer. Ikke finn på noe.
        - Renskriv brukerens notater og spørsmål/svar til klar, fullstendig tekst, i sammenheng med det som ble sagt.
        - Skriv på norsk bokmål.

        Svar KUN med JSON i dette formatet:
        {"title":"kort, beskrivende tittel (maks 8 ord)","type":"Møte | Seminar | Konferanse | Foredrag | Samtale | Annet","summary":"3–6 setninger","keyPoints":["…"],"decisions":["…"],"tasks":[{"who":"navn eller rolle, tom hvis ukjent","what":"…","due":"frist hvis nevnt, ellers tom"}],"qa":[{"q":"renskrevet spørsmål","a":"renskrevet svar, tom hvis ubesvart"}],"notes":["renskrevne notater"],"open":["uavklarte ting / til oppfølging"]}

        Brukerens tittel: \(s.title.isEmpty ? "(ingen)" : s.title)

        TRANSKRIPSJON:
        \(s.transcriptForAI)
        """
        var raw = try await call(parts: [["text": prompt]], json: true)
        raw = raw.replacingOccurrences(of: "```json", with: "").replacingOccurrences(of: "```", with: "")
        guard let data = raw.data(using: .utf8) else { throw ServiceError(message: "Tomt svar") }
        return try JSONDecoder().decode(Summary.self, from: data)
    }

    private static func call(parts: [[String: Any]], json: Bool = false) async throws -> String {
        guard !key.isEmpty else { throw ServiceError(message: "Mangler Gemini-nøkkel i Innstillinger") }
        var models = [model]
        for m in ["gemini-3.5-flash", "gemini-3-flash-preview", "gemini-flash-lite-latest"] where !models.contains(m) { models.append(m) }
        var last = "Ukjent feil"
        for m in models {
            for attempt in 0..<3 {
                guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(m):generateContent") else { break }
                var req = URLRequest(url: url)
                req.httpMethod = "POST"
                req.timeoutInterval = 120
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                req.setValue(key, forHTTPHeaderField: "x-goog-api-key")
                var body: [String: Any] = ["contents": [["role": "user", "parts": parts]]]
                if json { body["generationConfig"] = ["responseMimeType": "application/json"] }
                req.httpBody = try JSONSerialization.data(withJSONObject: body)

                let data: Data, response: URLResponse
                do { (data, response) = try await URLSession.shared.data(for: req) }
                catch { last = "Nettverksfeil: \(error.localizedDescription)"; try await Task.sleep(for: .seconds(2 * (attempt + 1))); continue }
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
                if status == 200 {
                    let candidates = j?["candidates"] as? [[String: Any]]
                    let content = candidates?.first?["content"] as? [String: Any]
                    let ps = content?["parts"] as? [[String: Any]] ?? []
                    return ps.compactMap { $0["text"] as? String }.joined().trimmingCharacters(in: .whitespacesAndNewlines)
                }
                let msg = (j?["error"] as? [String: Any])?["message"] as? String ?? "HTTP \(status)"
                last = "\(m): \(msg)"
                if [400, 401, 403].contains(status) { throw ServiceError(message: last, status: status) }
                if status == 404 { break }
                try await Task.sleep(for: .seconds(2 * (attempt + 1)))
            }
        }
        throw ServiceError(message: last)
    }
}

// MARK: - Live Activity mens opptaket går (samme definisjon ligger i ReferatWidget/ReferatWidgets.swift – hold dem like)

struct ReferatAktivitet: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// Tidspunktet opptaket ville startet hvis det aldri hadde vært pause, så klokka kan telle selv.
        var start: Date
        var tittel: String
    }
}
