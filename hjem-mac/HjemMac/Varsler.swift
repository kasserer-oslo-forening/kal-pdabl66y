import Foundation
import SwiftUI
import UserNotifications

/// Varsler på Mac: appen henter hvert 20. sekund (også når vinduet er lukket, fra menylinjen),
/// og sender et vanlig macOS-varsel når det kommer en ny beskjed til den som bruker Mac-en,
/// eller noen andre legger noe på listene. Samme regler som push-varslene på iPhone.
@MainActor
final class Varsler: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    static let shared = Varsler()

    @Published var pa: Bool = UserDefaults.standard.object(forKey: "varsler") as? Bool ?? true {
        didSet { UserDefaults.standard.set(pa, forKey: "varsler"); Task { await oppdater() } }
    }
    @Published var feil: String?

    /// Det som allerede er sett (så vi ikke varsler om gamle ting ved oppstart)
    private var kjenteBeskjeder: Set<String>?
    private var kjenteListe: Set<String>?

    func start() {
        UNUserNotificationCenter.current().delegate = self
        Task { await oppdater() }
    }

    /// Kalles ved oppstart, når bryteren endres og når «Hvem bruker den» endres
    func oppdater() async {
        guard pa else { feil = nil; return }
        let ok = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        feil = ok ? nil : "Varsler er slått av for Hjem i Systeminnstillinger → Varslinger."
    }

    /// Sammenligner med forrige henting og varsler om det som er nytt
    func sjekk(_ store: Store) {
        let b = Set(store.beskjeder.map(\.id)), l = Set(store.liste.map(\.id))
        defer { kjenteBeskjeder = b; kjenteListe = l }
        guard pa, let kb = kjenteBeskjeder, let kl = kjenteListe else { return }
        for x in store.beskjeder where !kb.contains(x.id) && x.fra != store.hvem && store.erTilMeg(x) {
            send("Beskjed fra \(x.fra ?? "?")", x.tekst?.isEmpty == false ? x.tekst! : "Tegnet noe til deg ❤️")
        }
        for x in store.liste where !kl.contains(x.id) && !x.done && x.laget_av != nil && x.laget_av != store.hvem {
            send(x.liste == "handle" ? "Handlelista" : "Huskelista", "\(x.laget_av ?? "") la til «\(x.tekst)»")
        }
    }

    private func send(_ tittel: String, _ tekst: String) {
        let c = UNMutableNotificationContent()
        c.title = tittel
        c.body = tekst
        c.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil))
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}
