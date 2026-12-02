import Foundation
#if os(iOS)
import UIKit
#else
import AppKit
#endif
import UserNotifications

/// Varsler før kalenderhendelser.
@MainActor
final class NotificationManager: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationManager()

    @Published private(set) var authorized = false
    private let center = UNUserNotificationCenter.current()

    override init() {
        super.init()
        center.delegate = self
        // Knapper i varselet (design-review 1.12.2026): utsett 10 min, og vis veien når hendelsen har sted
        let utsett = UNNotificationAction(identifier: "utsett", title: "Om 10 min", options: [],
                                          icon: UNNotificationActionIcon(systemImageName: "clock.arrow.circlepath"))
        let veien = UNNotificationAction(identifier: "veien", title: "Vis veien", options: [.foreground],
                                         icon: UNNotificationActionIcon(systemImageName: "map"))
        center.setNotificationCategories([
            UNNotificationCategory(identifier: "hendelse", actions: [utsett], intentIdentifiers: []),
            UNNotificationCategory(identifier: "hendelse-sted", actions: [utsett, veien], intentIdentifiers: []),
        ])
    }

    func refreshStatus() async {
        let status = await center.notificationSettings().authorizationStatus
        authorized = status == .authorized || status == .provisional
    }

    @discardableResult
    func requestPermission() async -> Bool {
        let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        authorized = granted
        return granted
    }

    /// Planlegger varsler for hendelser de neste sju dagene (iOS tillater maks 64 ventende varsler)
    func scheduleEventAlerts(_ events: [CalEvent], minutesBefore: Int, enabled: Bool) async {
        let pending = await center.pendingNotificationRequests()
        center.removePendingNotificationRequests(withIdentifiers: pending.map(\.identifier).filter { $0.hasPrefix("event-") })
        guard enabled, authorized else { return }
        let now = Date()
        let limit = now.addingTimeInterval(7 * 86400)
        let f = DateFormatter()
        f.locale = Locale(identifier: "nb_NO")
        f.dateFormat = "HH:mm"
        var count = 0
        for event in events.sorted(by: { $0.start < $1.start }) where event.start > now && event.start < limit {
            // Varsel per hendelse (0.9): «Ingen» hoppes over, et eget antall minutter går foran standarden
            if event.alertMinutes == -1 { continue }
            let minutter = event.alertMinutes ?? minutesBefore
            let fire: Date = event.allDay && event.alertMinutes == nil
                ? (CalendarMath.cal.date(bySettingHour: 9, minute: 0, second: 0, of: event.start) ?? event.start)
                : event.start.addingTimeInterval(Double(-minutter * 60))
            guard fire > now else { continue }
            let content = UNMutableNotificationContent()
            content.title = event.title
            content.body = event.allDay ? "I dag" : "\(f.string(from: event.start))–\(f.string(from: event.end))"
                + ((event.location?.isEmpty == false) ? " · \(event.location!)" : "")
            content.sound = .default
            if let sted = event.location, !sted.isEmpty {
                content.categoryIdentifier = "hendelse-sted"
                content.userInfo = ["sted": sted]
            } else {
                content.categoryIdentifier = "hendelse"
            }
            let comps = CalendarMath.cal.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
            let request = UNNotificationRequest(identifier: "event-" + event.id, content: content,
                                                trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: false))
            try? await center.add(request)
            count += 1
            if count >= 50 { break }
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let req = response.notification.request
        switch response.actionIdentifier {
        case "utsett":
            // Samme varsel igjen om 10 minutter
            let ny = UNNotificationRequest(identifier: req.identifier + "-utsatt", content: req.content,
                                           trigger: UNTimeIntervalNotificationTrigger(timeInterval: 600, repeats: false))
            try? await center.add(ny)
        case "veien":
            if let sted = req.content.userInfo["sted"] as? String,
               let q = sted.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
               let url = URL(string: "maps://?daddr=" + q) {
                #if os(iOS)
                await MainActor.run { UIApplication.shared.open(url) }
                #else
                await MainActor.run { _ = NSWorkspace.shared.open(url) }
                #endif
            }
        default: break
        }
    }
}
