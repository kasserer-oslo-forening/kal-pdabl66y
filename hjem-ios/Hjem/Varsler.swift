import SwiftUI
import UIKit
import UserNotifications

/// Varsel ved nye beskjeder og ting på listene (0.3, Tor 2.12.2026).
/// Telefonen registrerer push-tokenet sitt og hvem som bruker den i `hjem_push_enheter`.
/// Triggerne på hjem_beskjed og hjem_liste kaller Edge-funksjonen hjem-push, som sender varselet med APNs
/// til de andre: beskjeder til den de er til (eller alle andre enn avsenderen), listeting til alle andre enn den som la dem til.
@MainActor
final class Varsler: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    static let shared = Varsler()

    /// Standard: på for iPhone, av for iPad (veggskjermen skal ikke pipe)
    @Published var pa: Bool = UserDefaults.standard.object(forKey: "varsler") as? Bool
        ?? (UIDevice.current.userInterfaceIdiom == .phone) {
        didSet {
            UserDefaults.standard.set(pa, forKey: "varsler")
            Task { await oppdater() }
        }
    }
    @Published var feil: String?
    private var token: String? = UserDefaults.standard.string(forKey: "pushToken")

    func start() {
        UNUserNotificationCenter.current().delegate = self
        Task { await oppdater() }
    }

    /// Kalles ved oppstart, når bryteren endres og når «Hvem bruker den» endres
    func oppdater() async {
        guard API.shared.isLoggedIn else { return }
        if pa {
            let ok = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
            guard ok else { feil = "Varsler er slått av for Hjem i iPhone-innstillingene."; return }
            feil = nil
            UIApplication.shared.registerForRemoteNotifications()
            if let token { await registrer(token) }
        } else if let token {
            _ = try? await API.shared.rest("DELETE", "hjem_push_enheter", query: [URLQueryItem(name: "token", value: "eq." + token)])
        }
    }

    func nyttToken(_ t: String) {
        token = t
        UserDefaults.standard.set(t, forKey: "pushToken")
        guard pa else { return }
        Task { await registrer(t) }
    }

    private func registrer(_ t: String) async {
        let rad: [String: Any] = ["token": t, "hvem": Store.shared.hvem, "oppdatert": Dato.iso()]
        do {
            _ = try await API.shared.rest("POST", "hjem_push_enheter", body: try JSONSerialization.data(withJSONObject: rad),
                                          prefer: "resolution=merge-duplicates,return=minimal")
        } catch {
            feil = error.localizedDescription
        }
    }

    // Mens appen er åpen, vises det nye uansett (appen henter hvert 20. sekund), så ingen banner da
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        []
    }
}

final class HjemAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        let t = deviceToken.map { String(format: "%02x", $0) }.joined()
        Task { @MainActor in Varsler.shared.nyttToken(t) }
    }
}
