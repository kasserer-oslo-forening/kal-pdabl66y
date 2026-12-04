import SwiftUI
import WidgetKit
import WatchConnectivity

/// Klokkeappen til Gjøreliste (4.12.2026). Først og fremst en bærer for widgeten i Smart Stack,
/// men viser også dagsmålet og de neste oppgavene.
@main
struct GjorelisteKlokkeApp: App {
    @StateObject private var mottak = KlokkeMottak.shared

    var body: some Scene {
        WindowGroup {
            KlokkeListe().environmentObject(mottak)
        }
    }
}

/// Tar imot nøkkelen og øyeblikksbildet fra iPhone-appen.
final class KlokkeMottak: NSObject, ObservableObject, WCSessionDelegate {
    static let shared = KlokkeMottak()

    @Published var snap: WidgetSnapshot = KlokkeData.lagret()
    @Published var tilkoblet: Bool = KlokkeData.tilkoblet

    override init() {
        super.init()
        if WCSession.isSupported() {
            WCSession.default.delegate = self
            WCSession.default.activate()
        }
    }

    func oppdater() async {
        let s = await KlokkeData.hent()
        await MainActor.run { snap = s; tilkoblet = KlokkeData.tilkoblet }
    }

    private func ta(_ ctx: [String: Any]) {
        if let n = ctx["nokkel"] as? String { KlokkeData.lagre(nokkel: n) }
        if let d = ctx["snap"] as? Data { KlokkeData.lagre(snap: d) }
        WidgetCenter.shared.reloadAllTimelines()
        DispatchQueue.main.async {
            self.snap = KlokkeData.lagret()
            self.tilkoblet = KlokkeData.tilkoblet
        }
    }

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        if !session.receivedApplicationContext.isEmpty { ta(session.receivedApplicationContext) }
    }
    func session(_ session: WCSession, didReceiveApplicationContext ctx: [String: Any]) { ta(ctx) }
}

struct KlokkeListe: View {
    @EnvironmentObject var m: KlokkeMottak

    var body: some View {
        NavigationStack {
            List {
                if !m.tilkoblet {
                    Section {
                        Label("Åpne Gjøreliste på iPhonen for å koble til klokka.", systemImage: "iphone")
                            .font(.footnote)
                    }
                } else {
                    let s = m.snap.visible(at: .now)
                    Section { DagsmalRad(s: s) }
                    Section("Neste") {
                        if s.items.isEmpty {
                            Text("Alt er gjort").foregroundStyle(.secondary)
                        }
                        ForEach(s.items.prefix(8)) { i in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(i.t).font(.body).lineLimit(3)
                                Text([i.dueLabel, i.kl, i.context.isEmpty ? nil : i.context]
                                        .compactMap { $0 }.joined(separator: " · "))
                                    .font(.caption2)
                                    .foregroundStyle(i.urgent ? Color.accentColor : .secondary)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
            }
            .navigationTitle("Gjøreliste")
        }
        .task { await m.oppdater() }
    }
}

struct DagsmalRad: View {
    let s: WidgetSnapshot
    var body: some View {
        let verdi = s.mal != nil ? (s.lukket ?? 0) : s.points
        let mal = s.mal ?? s.goal
        VStack(alignment: .leading, spacing: 4) {
            Text(verdi >= mal ? "Dagsmålet er nådd" : (s.mal != nil ? "\(verdi) av \(mal) unna" : "\(verdi) av \(mal) poeng"))
                .font(.headline)
            Gauge(value: min(1, Double(verdi) / Double(max(1, mal)))) { EmptyView() }
                .gaugeStyle(.accessoryLinearCapacity)
                .tint(Color.accentColor)
            if let a = s.ajour { Text("🎯 " + a).font(.caption2).foregroundStyle(.secondary) }
        }
        .accessibilityElement(children: .combine)
    }
}
