import Foundation
#if os(iOS)
import UIKit
#endif
import UserNotifications
#if os(iOS)
import BackgroundTasks
#endif

/// Varsler: ny e-post (sjekkes i bakgrunnen når iOS tillater det) og kalenderhendelser.
@MainActor
final class NotificationManager: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationManager()
    static let refreshTaskID = "no.sparhell.brev.refresh"

    /// E-posten som skal åpnes etter trykk på et varsel (MailItem.id)
    @Published var openItemID: String?
    @Published private(set) var authorized = false

    private let center = UNUserNotificationCenter.current()

    override init() {
        super.init()
        center.delegate = self
    }

    func refreshStatus() async {
        let status = await center.notificationSettings().authorizationStatus
        authorized = status == .authorized || status == .provisional
    }

    @discardableResult
    func requestPermission() async -> Bool {
        let granted = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        authorized = granted
        return granted
    }

    // MARK: Bakgrunnssjekk

    func scheduleBackgroundRefresh() {
        #if os(iOS)
        let request = BGAppRefreshTaskRequest(identifier: Self.refreshTaskID)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        try? BGTaskScheduler.shared.submit(request)
        #endif
    }

    /// Kjøres i bakgrunnen: sjekker innboksene og varsler om ny, ulest e-post
    func checkForNewMail(accounts: AccountStore, settings: SettingsStore) async {
        scheduleBackgroundRefresh()
        var unreadTotal = 0
        for account in accounts.inboxAccounts {
            let prefs = settings.notify(for: account.id)
            guard let mails = try? await MailService(account: account).fetchInbox(limit: 25) else { continue }
            unreadTotal += mails.filter { !$0.isSeen }.count
            let lastSeen = Self.lastSeenUID(account.id)
            let fresh = mails.filter { $0.uid > lastSeen && !$0.isSeen }.sorted { $0.date < $1.date }
            if let maxUID = mails.map(\.uid).max() { Self.setLastSeenUID(maxUID, for: account.id) }
            guard prefs.enabled, lastSeen > 0 else { continue }
            for mail in fresh.suffix(5) {
                await notify(mail, account: account, prefs: prefs)
            }
        }
        if settings.badgeUnread { try? await center.setBadgeCount(unreadTotal) }
    }

    private func notify(_ mail: MailItem, account: Account, prefs: AccountNotify) async {
        let content = UNMutableNotificationContent()
        content.title = mail.senderName
        if prefs.showPreview {
            content.subtitle = mail.subject
            if let preview = mail.preview { content.body = String(preview.prefix(180)) }
        } else {
            content.body = "Ny e-post til \(account.label)"
        }
        if prefs.sound { content.sound = .default }
        content.threadIdentifier = account.id.uuidString
        content.userInfo = ["itemID": mail.id]
        let request = UNNotificationRequest(identifier: "mail-" + mail.id, content: content, trigger: nil)
        try? await center.add(request)
    }

    // Høyeste UID vi har sett per konto (så bare nye e-poster varsles)
    static func lastSeenUID(_ id: UUID) -> UInt32 {
        UInt32(UserDefaults.standard.integer(forKey: "brev.lastUID." + id.uuidString))
    }

    static func setLastSeenUID(_ uid: UInt32, for id: UUID) {
        if uid > lastSeenUID(id) { UserDefaults.standard.set(Int(uid), forKey: "brev.lastUID." + id.uuidString) }
    }

    func updateBadge(unread: Int, enabled: Bool) {
        Task { try? await center.setBadgeCount(enabled ? unread : 0) }
    }

    // MARK: Utsatt e-post

    /// Varsel når en utsatt e-post kommer tilbake i innboksen
    func scheduleSnoozeReturn(_ item: MailItem, at date: Date) {
        Task {
            if !authorized { await requestPermission() }
            let content = UNMutableNotificationContent()
            content.title = item.senderName
            content.subtitle = item.subject
            content.body = "Tilbake i innboksen"
            content.sound = .default
            content.userInfo = ["itemID": item.id]
            let comps = CalendarMath.cal.dateComponents([.year, .month, .day, .hour, .minute], from: date)
            let request = UNNotificationRequest(identifier: "snooze-" + item.id, content: content,
                                                trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: false))
            try? await center.add(request)
        }
    }

    func cancelSnoozeReturn(_ item: MailItem) {
        center.removePendingNotificationRequests(withIdentifiers: ["snooze-" + item.id])
    }

    // MARK: Kalendervarsler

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
            let fire: Date = event.allDay
                ? (CalendarMath.cal.date(bySettingHour: 9, minute: 0, second: 0, of: event.start) ?? event.start)
                : event.start.addingTimeInterval(Double(-minutesBefore * 60))
            guard fire > now else { continue }
            let content = UNMutableNotificationContent()
            content.title = event.title
            content.body = event.allDay ? "I dag" : "\(f.string(from: event.start))–\(f.string(from: event.end))"
                + ((event.location?.isEmpty == false) ? " · \(event.location!)" : "")
            content.sound = .default
            let comps = CalendarMath.cal.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
            let request = UNNotificationRequest(identifier: "event-" + event.id, content: content,
                                                trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: false))
            try? await center.add(request)
            count += 1
            if count >= 50 { break }
        }
    }

    // MARK: Delegat

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        // E-postvarsler vises ikke mens appen er åpen (du ser e-posten i lista); kalendervarsler vises
        let id = notification.request.identifier
        return id.hasPrefix("event-") || id.hasPrefix("snooze-") ? [.banner, .sound] : []
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let id = response.notification.request.content.userInfo["itemID"] as? String
        await MainActor.run { self.openItemID = id }
    }
}
