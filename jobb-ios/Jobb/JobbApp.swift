import Felles
import SwiftUI
import UserNotifications

@main
struct JobbApp: App {
    init() {
        Krasjrapport.start(app: "jobb")
        JobbVarsler.registrer()
        // Filer lagret av eldre versjoner: ta dem ut av iCloud-sikkerhetskopien og krypter dem
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        for navn in ["telefonliste.txt", "tpo.json"] {
            let url = dir.appendingPathComponent(navn)
            if FileManager.default.fileExists(atPath: url.path) { Personvern.beskytt(url) }
        }
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}

// MARK: - Knapp i TPO-varslene: «Åpne TPO» (design-review 1.12.2026)

@MainActor
final class JobbVarsler: NSObject, UNUserNotificationCenterDelegate {
    static let delegat = JobbVarsler()
    static let kategori = "tpo"
    /// Siden som skal vises når appen åpnes fra et varsel (ContentView følger med på den)
    static let visSide = Notification.Name("jobb.visSide")

    static func registrer() {
        let apne = UNNotificationAction(identifier: "apne-tpo", title: "Åpne TPO", options: [.foreground],
                                        icon: UNNotificationActionIcon(systemImageName: "person.2.badge.gearshape"))
        UNUserNotificationCenter.current().setNotificationCategories([
            UNNotificationCategory(identifier: kategori, actions: [apne], intentIdentifiers: [])
        ])
        UNUserNotificationCenter.current().delegate = delegat
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard response.notification.request.content.categoryIdentifier == JobbVarsler.kategori else { return }
        await MainActor.run { NotificationCenter.default.post(name: JobbVarsler.visSide, object: Site.tpo.rawValue) }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}
