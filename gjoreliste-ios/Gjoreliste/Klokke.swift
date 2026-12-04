import Foundation
import CryptoKit
import WatchConnectivity

/// Kobler iPhone-appen til klokkeappen (Apple Watch Smart Stack, 4.12.2026).
///
/// Klokka får en egen tilfeldig nøkkel som bare kan lese raden «gjoreliste» i tabellen `klokke`
/// (RPC `klokke_hent`). Databasen lagrer bare sha256 av nøkkelen. Nøkkelen og siste øyeblikksbilde
/// sendes til klokka med WatchConnectivity; etterpå henter klokke-widgeten selv fra Supabase.
final class Klokke: NSObject, WCSessionDelegate {
    static let shared = Klokke()

    private let nokkelKey = "klokkeNokkel"
    private let registrertKey = "klokkeNokkelRegistrert"
    private var sisteSnap: Data?

    func start() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func send(_ snap: Data) {
        sisteSnap = snap
        Task { await sendTilKlokka() }
    }

    private func nokkel() -> String {
        if let n = UserDefaults.standard.string(forKey: nokkelKey) { return n }
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let n = Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        UserDefaults.standard.set(n, forKey: nokkelKey)
        UserDefaults.standard.set(false, forKey: registrertKey)
        return n
    }

    private func sendTilKlokka() async {
        guard WCSession.isSupported() else { return }
        let s = WCSession.default
        guard s.activationState == .activated, s.isPaired, s.isWatchAppInstalled, API.shared.isLoggedIn else { return }
        let n = nokkel()
        if !UserDefaults.standard.bool(forKey: registrertKey) {
            let hash = SHA256.hash(data: Data(n.utf8)).map { String(format: "%02x", $0) }.joined()
            do {
                try await API.shared.upsert("klokke_nokler", ["hash": hash, "app": "gjoreliste"])
                UserDefaults.standard.set(true, forKey: registrertKey)
            } catch { return }
        }
        var ctx: [String: Any] = ["nokkel": n]
        if let d = sisteSnap { ctx["snap"] = d }
        try? s.updateApplicationContext(ctx)
    }

    // MARK: WCSessionDelegate

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        Task { await sendTilKlokka() }
    }
    func sessionWatchStateDidChange(_ session: WCSession) {
        Task { await sendTilKlokka() }
    }
    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) { WCSession.default.activate() }
}
