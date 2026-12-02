import Foundation
import AVFoundation
import MediaPlayer
import Observation

// MARK: - Avspilling av opptaket (1.3, Tor 2.12.2026)
// Bitene settes sammen til én lydspor med AVMutableComposition, på samme tidslinje som teksten
// (en bit som startet 12:00 inn i opptaket, spilles av 12:00 inn). Trykk på tidsmerket ved teksten
// for å høre stedet. Spiller videre i bakgrunnen og kan styres fra låseskjermen.

@MainActor
@Observable
final class Avspiller {
    static let shared = Avspiller()

    private(set) var opptak: String?
    private(set) var tittel = ""
    private(set) var spiller = false
    private(set) var tid: Double = 0
    private(set) var lengde: Double = 0
    private(set) var laster = false
    var feil: String?
    var fart: Float = 1 {
        didSet { player?.defaultRate = fart; if spiller { player?.rate = fart }; oppdaterLaas() }
    }

    private var player: AVPlayer?
    private var observator: Any?
    private var slutt: NSObjectProtocol?

    private init() {
        let c = MPRemoteCommandCenter.shared()
        c.playCommand.addTarget { [weak self] _ in Task { @MainActor in self?.spill() }; return .success }
        c.pauseCommand.addTarget { [weak self] _ in Task { @MainActor in self?.pause() }; return .success }
        c.togglePlayPauseCommand.addTarget { [weak self] _ in Task { @MainActor in self?.veksle() }; return .success }
        c.skipBackwardCommand.preferredIntervals = [15]
        c.skipForwardCommand.preferredIntervals = [15]
        c.skipBackwardCommand.addTarget { [weak self] _ in Task { @MainActor in self?.hopp(-15) }; return .success }
        c.skipForwardCommand.addTarget { [weak self] _ in Task { @MainActor in self?.hopp(15) }; return .success }
        c.changePlaybackPositionCommand.addTarget { [weak self] e in
            let t = (e as? MPChangePlaybackPositionCommandEvent)?.positionTime ?? 0
            Task { @MainActor in self?.sok(til: t) }
            return .success
        }
    }

    /// Spiller av fra et tidspunkt i opptaket (laster opptaket først hvis et annet er lastet)
    func spill(_ opptak: String, tittel: String, fra t: Double? = nil) async {
        if self.opptak != opptak || player == nil { await last(opptak, tittel: tittel) }
        guard player != nil else { return }
        if let t { sok(til: t) }
        spill()
    }

    func veksle() { spiller ? pause() : spill() }

    func spill() {
        guard let player else { return }
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
            try AVAudioSession.sharedInstance().setActive(true)
        } catch { feil = "Kunne ikke spille av: \(error.localizedDescription)"; return }
        if lengde > 0, tid >= lengde - 0.5 { sok(til: 0) }
        player.defaultRate = fart
        player.play()
        spiller = true
        oppdaterLaas()
    }

    func pause() {
        player?.pause()
        spiller = false
        oppdaterLaas()
    }

    func hopp(_ sek: Double) { sok(til: tid + sek) }

    func sok(til t: Double) {
        let ny = max(0, min(t, max(0, lengde - 0.1)))
        tid = ny
        player?.seek(to: CMTime(seconds: ny, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        oppdaterLaas()
    }

    /// Stopper og glemmer opptaket (f.eks. når et nytt opptak startes)
    func stopp() {
        pause()
        if let observator { player?.removeTimeObserver(observator) }
        observator = nil
        if let slutt { NotificationCenter.default.removeObserver(slutt) }
        slutt = nil
        player = nil
        opptak = nil
        tid = 0; lengde = 0
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    private func last(_ id: String, tittel: String) async {
        stopp()
        laster = true
        defer { laster = false }
        feil = nil
        let biter = Transkripsjon.shared.lydbiter(id)
        guard !biter.isEmpty else { feil = "Lyden finnes ikke på denne telefonen."; return }
        let komp = AVMutableComposition()
        guard let spor = komp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { return }
        var slutten = CMTime.zero
        for bit in biter {
            let asset = AVURLAsset(url: bit.url)
            guard let kilde = try? await asset.loadTracks(withMediaType: .audio).first,
                  let varighet = try? await asset.load(.duration), varighet.seconds > 0 else { continue }
            var start = CMTime(seconds: bit.at, preferredTimescale: 600)
            if start > slutten {
                // Hull (for eksempel en telefonsamtale): stillhet, så tidene stemmer med teksten
                spor.insertEmptyTimeRange(CMTimeRange(start: slutten, end: start))
            } else {
                start = slutten
            }
            try? spor.insertTimeRange(CMTimeRange(start: .zero, duration: varighet), of: kilde, at: start)
            slutten = start + varighet
        }
        guard slutten.seconds > 0 else { feil = "Lyden kunne ikke leses."; return }
        let p = AVPlayer(playerItem: AVPlayerItem(asset: komp))
        p.defaultRate = fart
        player = p
        opptak = id
        self.tittel = tittel.isEmpty ? "Opptak" : tittel
        lengde = slutten.seconds
        tid = 0
        observator = p.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self] t in
            Task { @MainActor in self?.tid = t.seconds }
        }
        slutt = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: p.currentItem, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.spiller = false; self?.oppdaterLaas() }
        }
    }

    private func oppdaterLaas() {
        guard opptak != nil else { return }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: tittel,
            MPMediaItemPropertyArtist: "Referat",
            MPMediaItemPropertyPlaybackDuration: lengde,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: tid,
            MPNowPlayingInfoPropertyPlaybackRate: spiller ? Double(fart) : 0,
        ]
    }
}

// MARK: - Lydfil: gjør en AAC-bit om til WAV hvis Gemini ikke tar imot AAC

enum Lydfil {
    static func wav(fra url: URL) throws -> Data {
        let inn = try AVAudioFile(forReading: url)
        let format = inn.processingFormat
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(inn.length)) else {
            throw ServiceError(message: "Kunne ikke lese lyden")
        }
        try inn.read(into: buffer)
        let ut = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: ut) }
        do {
            let fil = try AVAudioFile(forWriting: ut, settings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: format.sampleRate,
                AVNumberOfChannelsKey: format.channelCount,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
            ], commonFormat: format.commonFormat, interleaved: format.isInterleaved)
            try fil.write(from: buffer)
        }
        return try Data(contentsOf: ut)
    }
}
