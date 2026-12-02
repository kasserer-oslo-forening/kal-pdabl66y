import Foundation
import Network
import BackgroundTasks
import UIKit
import Observation
import Security

// MARK: - Varig kø for transkripsjon (30.11.2026)
//
// Lyden skal aldri gå tapt. Hver bit lagres i Application Support (`referat-lyd/<opptak>/`), og køen ligger på
// disk (`referat-ko.json`). Uten nett, ved feil eller hvis appen lukkes, ligger bitene der til de er transkribert:
// køen prøves på nytt når nettet kommer tilbake, når appen åpnes og med økende pause (opptil 5 minutter).
// Lyden beholdes i 90 dager (kan endres i Innstillinger), så et opptak kan spilles av og transkriberes på nytt.

@MainActor
@Observable
final class Transkripsjon {
    static let shared = Transkripsjon()

    struct Jobb: Codable, Identifiable, Hashable {
        var id = UUID()
        var opptak: String
        var fil: String          // relativt til lydmappa
        var at: Double
        var forsok = 0
        var feil: String?
        var stopp: Bool?         // feil som ikke skyldes nett (f.eks. nøkkel mangler): prøves igjen hvert 10. minutt
    }

    /// Ferdig transkriberte biter. Brukes til avspilling og «Transkriber på nytt».
    struct Bit: Codable, Hashable { var opptak: String; var fil: String; var at: Double; var ferdig: Date }

    private(set) var jobber: [Jobb] = []
    private var arkiv: [Bit] = []
    var sisteFeil: String?

    weak var store: SessionStore?
    /// Opptaket som tas opp akkurat nå får teksten rett inn (ellers oppdateres det lagrede opptaket).
    var live: [String: (Seg) -> Void] = [:]

    private var arbeider = false
    private var monitor: NWPathMonitor?
    private var vekker: Task<Void, Never>?

    static let lydmappe: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        var dir = base.appendingPathComponent("referat-lyd", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var v = URLResourceValues(); v.isExcludedFromBackup = true
        try? dir.setResourceValues(v)
        return dir
    }()
    private static var kofil: URL { lydmappe.deletingLastPathComponent().appendingPathComponent("referat-ko.json") }

    private struct Lagret: Codable { var jobber: [Jobb]; var arkiv: [Bit] }

    private init() {
        if let d = try? Data(contentsOf: Self.kofil), let l = try? JSONDecoder().decode(Lagret.self, from: d) {
            jobber = l.jobber; arkiv = l.arkiv
        }
        ryddGammelLyd()
        let m = NWPathMonitor()
        m.pathUpdateHandler = { [weak self] path in
            guard path.status == .satisfied else { return }
            Task { @MainActor in self?.start() }
        }
        m.start(queue: DispatchQueue(label: "referat.nett"))
        monitor = m
    }

    private func lagre() {
        if let d = try? JSONEncoder().encode(Lagret(jobber: jobber, arkiv: arkiv)) {
            try? d.write(to: Self.kofil, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }

    /// Ny fil for en bit i et opptak (i lydmappa, ikke tmp)
    static func nyFil(opptak: String, filtype: String = "aac") -> (url: URL, relativ: String) {
        let dir = lydmappe.appendingPathComponent(opptak, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let navn = "\(opptak)/\(UUID().uuidString).\(filtype)"
        return (lydmappe.appendingPathComponent(navn), navn)
    }

    func ventende(_ opptak: String) -> Int { jobber.filter { $0.opptak == opptak && $0.stopp != true }.count }
    func harLyd(_ opptak: String) -> Bool { arkiv.contains { $0.opptak == opptak } || jobber.contains { $0.opptak == opptak } }

    /// Lydbitene til et opptak i riktig rekkefølge (for avspilling). Bare filer som finnes på telefonen.
    func lydbiter(_ opptak: String) -> [(at: Double, url: URL)] {
        let alle = arkiv.filter { $0.opptak == opptak }.map { ($0.at, $0.fil) } + jobber.filter { $0.opptak == opptak }.map { ($0.at, $0.fil) }
        var sett = Set<String>()
        return alle.filter { sett.insert($0.1).inserted }
            .map { (at: $0.0, url: Self.lydmappe.appendingPathComponent($0.1)) }
            .filter { FileManager.default.fileExists(atPath: $0.url.path) }
            .sorted { $0.at < $1.at }
    }

    /// Hvor mye plass lyden tar på telefonen (byte)
    static func lydStorrelse() -> Int64 {
        guard let e = FileManager.default.enumerator(at: lydmappe, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var sum: Int64 = 0
        for case let u as URL in e { sum += Int64((try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        return sum
    }

    /// Hvor lenge lyden beholdes etter at den er transkribert (Innstillinger → Opptak). 0 = alltid.
    static var behold: Int {
        let d = UserDefaults.standard
        return d.object(forKey: "lydDager") == nil ? 90 : d.integer(forKey: "lydDager")
    }

    func leggTil(relativ: String, opptak: String, at: Double) {
        jobber.append(Jobb(opptak: opptak, fil: relativ, at: at))
        lagre()
        start()
        planleggBakgrunn()
    }

    // MARK: I bakgrunnen (BGProcessingTask, 01.12.2026)
    // Opptaket går alltid i bakgrunnen (lydmodus). Når opptaket er stoppet og appen ikke er åpen, gjør iOS ferdig
    // transkripsjonen med en bakgrunnsjobb så snart det er nett, også om appen er lukket.

    static let bakgrunnsId = "no.sparhell.motelogg.transkriber"

    /// Må kalles mens appen starter (før den er ferdig startet)
    nonisolated static func registrerBakgrunn() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: bakgrunnsId, using: nil) { task in
            guard let task = task as? BGProcessingTask else { return }
            let arbeid = Task { @MainActor in
                await Transkripsjon.shared.jobbIBakgrunn()
                Transkripsjon.shared.planleggBakgrunn()
                task.setTaskCompleted(success: Transkripsjon.shared.ventendeTotalt == 0)
            }
            task.expirationHandler = { arbeid.cancel() }
        }
    }

    var ventendeTotalt: Int { jobber.filter { $0.stopp != true }.count }

    /// Ber iOS om en bakgrunnsjobb når noe venter (krever nett, ikke strøm)
    func planleggBakgrunn() {
        guard ventendeTotalt > 0 else { return }
        let r = BGProcessingTaskRequest(identifier: Self.bakgrunnsId)
        r.requiresNetworkConnectivity = true
        r.requiresExternalPower = false
        try? BGTaskScheduler.shared.submit(r)
    }

    func jobbIBakgrunn() async {
        start()
        while ventendeTotalt > 0 && !Task.isCancelled {
            if !arbeider { await jobb() } else { try? await Task.sleep(for: .seconds(1)) }
        }
    }

    /// Når appen legges ned: be om litt ekstra tid til å gjøre ferdig, og planlegg resten
    func iBakgrunnen() {
        planleggBakgrunn()
        guard ventendeTotalt > 0 else { return }
        var id: UIBackgroundTaskIdentifier = .invalid
        id = UIApplication.shared.beginBackgroundTask(withName: "Transkriber") { UIApplication.shared.endBackgroundTask(id) }
        Task {
            await jobbIBakgrunn()
            UIApplication.shared.endBackgroundTask(id)
        }
    }

    /// Transkriberer hele opptaket på nytt fra lyden som er lagret.
    func transkriberPaaNytt(_ opptak: String) {
        let biter = arkiv.filter { $0.opptak == opptak }
        guard !biter.isEmpty else { return }
        arkiv.removeAll { $0.opptak == opptak }
        if var s = store?.session(opptak) {
            let tider = Set(biter.map(\.at))
            s.segments.removeAll { tider.contains($0.t) }
            store?.upsert(s)
        }
        for b in biter where !jobber.contains(where: { $0.fil == b.fil }) {
            jobber.append(Jobb(opptak: b.opptak, fil: b.fil, at: b.at))
        }
        jobber.sort { $0.at < $1.at }
        lagre()
        start()
    }

    /// Start arbeidet (når nettet kommer tilbake, appen åpnes eller en ny bit legges til)
    func start() {
        // Feil som ikke skyldes nett prøves igjen nå også (f.eks. når nøkkelen er lagt inn)
        for i in jobber.indices where jobber[i].stopp == true { jobber[i].stopp = nil }
        Task { await jobb() }
    }

    private func jobb() async {
        guard !arbeider else { return }
        arbeider = true
        defer { arbeider = false }
        var pause: Double = 5
        while !Task.isCancelled, let j = jobber.first(where: { $0.stopp != true }) {
            let url = Self.lydmappe.appendingPathComponent(j.fil)
            guard let data = try? Data(contentsOf: url) else {
                jobber.removeAll { $0.id == j.id }; lagre(); continue
            }
            do {
                let text = data.count > 4000 ? try await Self.transkriber(data, url: url) : ""
                if !text.isEmpty { leverer(Seg(id: newId(), t: j.at, text: text), opptak: j.opptak) }
                else { fjernFeilmerke(opptak: j.opptak, at: j.at) }
                jobber.removeAll { $0.id == j.id }
                arkiv.append(Bit(opptak: j.opptak, fil: j.fil, at: j.at, ferdig: Date()))
                lagre()
                sisteFeil = nil
                pause = 5
            } catch {
                guard let i = jobber.firstIndex(where: { $0.id == j.id }) else { continue }
                jobber[i].forsok += 1
                jobber[i].feil = error.localizedDescription
                let permanent = (error as? ServiceError).map { [400, 401, 403].contains($0.status) || $0.status == 0 && $0.message.contains("Gemini-nøkkel") } ?? false
                if permanent {
                    jobber[i].stopp = true
                    sisteFeil = "Teksten mangler for en del av opptaket (lyden er trygg): \(error.localizedDescription)"
                    markerFeil(opptak: j.opptak, at: j.at)
                    planleggNytt(om: 600)
                }
                lagre()
                if !permanent {
                    // Uten nett eller tjenesten svarer ikke: vent og prøv igjen, lyden ligger trygt på telefonen
                    try? await Task.sleep(for: .seconds(pause))
                    pause = min(pause * 2, 300)
                }
            }
        }
    }

    private func planleggNytt(om sek: Double) {
        vekker?.cancel()
        vekker = Task { [weak self] in
            try? await Task.sleep(for: .seconds(sek))
            guard !Task.isCancelled else { return }
            self?.start()
        }
    }

    private func leverer(_ seg: Seg, opptak: String) {
        fjernFeilmerke(opptak: opptak, at: seg.t)
        if let sink = live[opptak] { sink(seg); return }
        guard var s = store?.session(opptak) else { return }
        s.segments.append(seg)
        s.segments.sort { $0.t < $1.t }
        store?.upsert(s)
    }

    private func markerFeil(opptak: String, at: Double) {
        let merke = Seg(id: "feil-\(Int(at))", t: at, text: "", status: "fail")
        if let sink = live[opptak] { sink(merke); return }
        guard var s = store?.session(opptak), !s.segments.contains(where: { $0.id == merke.id }) else { return }
        s.segments.append(merke); s.segments.sort { $0.t < $1.t }
        store?.upsert(s)
    }

    private func fjernFeilmerke(opptak: String, at: Double) {
        guard var s = store?.session(opptak), s.segments.contains(where: { $0.id == "feil-\(Int(at))" }) else { return }
        s.segments.removeAll { $0.id == "feil-\(Int(at))" }
        store?.upsert(s)
    }

    /// AAC sendes som den er. Avviser Gemini formatet, gjøres biten om til WAV på telefonen og sendes igjen.
    private static func transkriber(_ data: Data, url: URL) async throws -> String {
        guard url.pathExtension.lowercased() != "wav" else { return try await Gemini.transcribe(lyd: data, mime: "audio/wav") }
        do {
            return try await Gemini.transcribe(lyd: data, mime: "audio/aac")
        } catch let e as ServiceError where e.status == 400 {
            return try await Gemini.transcribe(lyd: try Lydfil.wav(fra: url), mime: "audio/wav")
        }
    }

    /// Sletter lyd for biter som ble transkribert for lenger siden enn valgt (aldri lyd som venter)
    func ryddGammelLyd() {
        guard Self.behold > 0 else { return }
        let grense = Date().addingTimeInterval(-Double(Self.behold) * 86400)
        let gamle = arkiv.filter { $0.ferdig < grense }
        for b in gamle where !jobber.contains(where: { $0.fil == b.fil }) {
            try? FileManager.default.removeItem(at: Self.lydmappe.appendingPathComponent(b.fil))
        }
        arkiv.removeAll { $0.ferdig < grense }
        lagre()
    }
}

/// Gemini-nøkkelen ligger i nøkkelringen på telefonen (ikke i vanlige innstillinger).
enum GeminiNokkel {
    private static let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                              kSecAttrService as String: "no.sparhell.motelogg",
                                              kSecAttrAccount as String: "gemini-key"]
    static var verdi: String {
        get {
            var q = base
            q[kSecReturnData as String] = true
            q[kSecMatchLimit as String] = kSecMatchLimitOne
            var out: AnyObject?
            guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return "" }
            return String(data: d, encoding: .utf8) ?? ""
        }
        set {
            SecItemDelete(base as CFDictionary)
            guard !newValue.isEmpty else { return }
            var q = base
            q[kSecValueData as String] = Data(newValue.utf8)
            q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            SecItemAdd(q as CFDictionary, nil)
        }
    }

    /// Flytter nøkkelen fra UserDefaults (eldre versjoner) til nøkkelringen
    static func flyttFraInnstillinger() {
        let d = UserDefaults.standard
        if let k = d.string(forKey: "geminiKey"), !k.isEmpty {
            if verdi.isEmpty { verdi = k }
            d.removeObject(forKey: "geminiKey")
        }
    }
}
