import Foundation
#if os(iOS)
import UIKit
#endif
import UserNotifications
import SwiftMail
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
    /// Message-ID for e-posten i varselet, så den finnes selv om UID-en ikke stemmer lenger
    var openMessageID: String?
    @Published private(set) var authorized = false

    private let center = UNUserNotificationCenter.current()
    static let mailCategory = "brev.mail"

    /// Settes av appen ved oppstart, så handlingene i varselet (arkiver/svar) kan utføres i bakgrunnen
    private weak var accounts: AccountStore?
    private weak var mail: MailStore?

    override init() {
        super.init()
        center.delegate = self
        registerCategories()
    }

    func syncScheduled() async { await mail?.syncScheduled() }

    /// Fra push i bakgrunnen: hent e-posten (og bildene) før du åpner den
    func prefetch(accountID: UUID, uid: UInt32) async {
        // Hver ny e-post vekker Brev: send det som er planlagt og har passert tidspunktet
        await mail?.flushOutbox()
        await mail?.prefetchFromPush(accountID: accountID, uid: uid)
    }

    func configure(accounts: AccountStore, mail: MailStore) {
        self.accounts = accounts
        self.mail = mail
    }

    /// Hold inne et e-postvarsel: bare Arkiver (Tor 1.12.2026: hurtigsvar fjernet).
    /// Ingen egen varselutvidelse: varselet har teksten fra start, så det endrer ikke størrelse og
    /// knappene står stille når du trykker.
    private func registerCategories() {
        let archive = UNNotificationAction(identifier: "archive", title: "Arkiver", options: [],
                                           icon: UNNotificationActionIcon(systemImageName: "archivebox"))
        let mailCategory = UNNotificationCategory(identifier: Self.mailCategory, actions: [archive],
                                                  intentIdentifiers: [], options: [])
        center.setNotificationCategories([mailCategory])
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
        // Send det som ligger i utboksen først
        await mail?.flushOutbox()
        var unreadTotal = 0
        for account in accounts.active {
            let prefs = settings.notify(for: account.id)
            guard let mails = try? await MailService(account: account).fetchInbox(limit: 25) else { continue }
            unreadTotal += mails.filter { !$0.isSeen }.count
            let lastSeen = Self.lastSeenUID(account.id)
            let kopier = EgenKopi.ids   // kopien til deg selv av det du sender fra sparhell, varsles ikke
            let fresh = mails.filter { $0.uid > lastSeen && !$0.isSeen && !kopier.contains($0.info.messageId?.description ?? "") }
                .sorted { $0.date < $1.date }
            if let maxUID = mails.map(\.uid).max() { Self.setLastSeenUID(maxUID, for: account.id) }
            // Reglene kjøres også når appen ikke er åpen, og det de rydder bort (spam o.l.) varsles ikke (fra 0.24)
            let quiet = await self.mail?.applyRulesInBackground(fresh) ?? []
            // Med ekte push varsler serveren (brev-push), så Brev ikke varsler to ganger
            guard prefs.enabled, lastSeen > 0, !PushAPI.aktiv else { continue }
            let service = MailService(account: account)
            for mail in fresh.filter({ !quiet.contains($0.id) }).suffix(5) {
                // Hent teksten før varselet vises (som Spark): da står forhåndsvisningen der fra start
                var message: Message?
                if prefs.showPreview { message = try? await service.fetchMessage(mail) }
                await notify(mail, message: message, account: account, prefs: prefs)
            }
            await service.disconnect()
        }
        await mail?.ryddEgenKopi()
        if settings.badgeUnread { try? await center.setBadgeCount(unreadTotal) }
    }

    private func notify(_ mail: MailItem, message: Message?, account: Account, prefs: AccountNotify) async {
        let content = UNMutableNotificationContent()
        content.title = mail.senderName
        if prefs.showPreview {
            content.subtitle = mail.subject
            // Omtrent fire linjer, som Spark. Kort nok til at varselet ikke vokser når du holder inne.
            let text = message.map(MailStore.preview(of:)) ?? mail.preview ?? ""
            content.body = String(Self.cleanPreview(text).prefix(170))
        } else {
            content.body = "Ny e-post til \(account.label)"
        }
        if prefs.sound { content.sound = .default }
        content.threadIdentifier = "brev"   // alle Brev-varsler i én stabel (Tor 2.12.2026)
        content.categoryIdentifier = Self.mailCategory
        var info: [String: Any] = [
            "itemID": mail.id,
            "accountID": account.id.uuidString,
            "uid": Int(mail.uid),
            "folder": mail.folder,
            "replyTo": mail.replyAddress?.address ?? mail.senderAddress,
            "senderName": mail.senderName,
            "subject": mail.subject,
            "date": mail.date.timeIntervalSince1970,
        ]
        if let id = mail.info.messageId?.description { info["messageID"] = id }
        info["references"] = ((mail.info.references ?? []) + [mail.info.messageId].compactMap { $0 }).map(\.description)
        if let message {
            let body = message.textBody ?? message.htmlBody.map(HTMLText.plain) ?? ""
            info["quote"] = String(body.prefix(4000))
        }
        content.userInfo = info
        let request = UNNotificationRequest(identifier: "mail-" + mail.id, content: content, trigger: nil)
        try? await center.add(request)
    }

    /// Fjerner vanlig nyhetsbrev-støy øverst («Har du problemer med å se denne e-posten? …»)
    static func cleanPreview(_ text: String) -> String {
        var t = text
        let noise = [
            "(?i)^har du problemer med å se (denne )?e-?posten\\??\\s*(vis (denne e-?posten )?i (nettleseren|nettleser)( din)?\\.?)?\\s*",
            "(?i)^(se|vis|åpne) (denne )?e-?posten i (nettleseren|nettleser)( din)?\\.?\\s*",
            "(?i)^(having trouble viewing this (e-?mail|message)\\??|view (this e-?mail )?in (your )?browser\\.?)\\s*",
        ]
        for _ in 0..<2 {
            for pattern in noise { t = t.replacingOccurrences(of: pattern, with: "", options: .regularExpression) }
        }
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Handlinger fra varselet

    private func handleMailAction(_ response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        guard let accountText = info["accountID"] as? String, let accountID = UUID(uuidString: accountText),
              let uid = info["uid"] as? Int, let account = accounts?.account(accountID) else { return }
        let folder = info["folder"] as? String ?? "INBOX"
        let itemID = info["itemID"] as? String

        switch response.actionIdentifier {
        case "archive":
            if let itemID, let mail, let item = mail.item(itemID) {
                await mail.archive(item, quiet: true)
            } else {
                let service = MailService(account: account)
                try? await service.archive(UInt32(uid), in: folder)
                await service.disconnect()
            }
        case "reply":
            guard let text = (response as? UNTextInputNotificationResponse)?.userText,
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            do {
                try await sendQuickReply(text, info: info, account: account)
                let service = MailService(account: account)
                try? await service.setSeen(UInt32(uid), true, in: folder)
                await service.disconnect()
            } catch {
                let content = UNMutableNotificationContent()
                content.title = "Svaret ble ikke sendt"
                content.body = "Til \(info["senderName"] as? String ?? "mottakeren"): \(MailStore.describe(error))"
                content.sound = .default
                content.userInfo = ["itemID": itemID ?? ""]
                try? await center.add(UNNotificationRequest(identifier: "replyfail-" + UUID().uuidString,
                                                            content: content, trigger: nil))
            }
        default:
            break
        }
    }

    /// Hurtigsvar: samme oppsett som «Svar» i appen (Sv:-emne, signatur, sitat, svar-tråd, «send fra»-konto)
    private func sendQuickReply(_ text: String, info: [AnyHashable: Any], account: Account) async throws {
        guard let to = info["replyTo"] as? String else { return }
        let sending = accounts?.sendingAccount(for: account.id) ?? account
        let subject = info["subject"] as? String ?? ""
        let replySubject = Emne.svar(subject)

        var body = text
        let signature = (account.signature ?? sending.signature)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !signature.isEmpty { body += "\n\n-- \n" + signature }
        if let quote = info["quote"] as? String, !quote.isEmpty {
            let date = Date(timeIntervalSince1970: info["date"] as? Double ?? Date().timeIntervalSince1970)
            let name = info["senderName"] as? String ?? to
            body += "\n\n\(DateText.long.string(from: date)) skrev \(name):\n"
                + quote.components(separatedBy: .newlines).map { "> " + $0 }.joined(separator: "\n")
        }

        var email = Email(
            sender: EmailAddress(name: sending.displayName.isEmpty ? nil : sending.displayName, address: sending.email),
            recipients: [EmailAddress(address: to)],
            subject: replySubject,
            textBody: body
        )
        var headers: [String: String] = [:]
        if let id = info["messageID"] as? String { headers["In-Reply-To"] = id }
        if let refs = info["references"] as? [String], !refs.isEmpty { headers["References"] = refs.joined(separator: " ") }
        if !headers.isEmpty { email.additionalHeaders = headers }

        let service = MailService(account: sending)
        try await service.send(email)
        await service.disconnect()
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
    // MARK: Utboks

    /// Varsel om e-posten fortsatt ikke er sendt etter 15 minutter. Fjernes når den blir sendt.
    /// Varselet sier alltid hvorfor e-posten ikke er sendt, når Brev vet det (Tor 2.12.2026).
    /// Kalles på nytt etter hvert mislykket forsøk, så teksten har siste grunn.
    func scheduleOutboxReminder(_ entry: OutboxEntry, reason: String? = nil) async {
        let content = UNMutableNotificationContent()
        content.title = "E-post ikke sendt"
        let subject = entry.subject.isEmpty ? "(uten emne)" : entry.subject
        let til = entry.recipients.first?.address ?? "mottakeren"
        if let reason, !reason.isEmpty {
            content.body = "«\(subject)» til \(til): \(reason). Brev prøver igjen – åpne Utboks for å rette eller sende nå."
        } else {
            content.body = "«\(subject)» til \(til) er ikke sendt ennå. Åpne Brev for å prøve igjen."
        }
        content.sound = .default
        content.userInfo = ["outbox": entry.id.uuidString]
        // Planlagt (Send senere): påminnelsen kommer 15 minutter etter tidspunktet, hvis den ikke er sendt
        // (Ved et nytt forsøk beholdes tidspunktet: 15 minutter etter at du trykket Send, eller etter planlagt tid)
        let start = entry.scheduled == true ? (entry.sendAfter ?? entry.created) : entry.created
        let frist = max(5, start.addingTimeInterval(15 * 60).timeIntervalSinceNow)
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: frist, repeats: false)
        try? await center.add(UNNotificationRequest(identifier: "outbox-" + entry.id.uuidString,
                                                    content: content, trigger: trigger))
    }

    /// Feil som ikke går over av seg selv: varsel med en gang, med grunnen og hva du kan gjøre
    func notifyOutboxStopped(_ entry: OutboxEntry, reason: String) async {
        center.removePendingNotificationRequests(withIdentifiers: ["outbox-" + entry.id.uuidString])
        let content = UNMutableNotificationContent()
        content.title = "E-post ikke sendt"
        let subject = entry.subject.isEmpty ? "(uten emne)" : entry.subject
        content.body = "«\(subject)»: \(reason) Den ligger i Utboks – trykk for å rette den."
        content.sound = .default
        content.userInfo = ["outbox": entry.id.uuidString]
        try? await center.add(UNNotificationRequest(identifier: "outbox-" + entry.id.uuidString, content: content, trigger: nil))
    }

    func cancelOutboxReminder(_ id: UUID) {
        center.removePendingNotificationRequests(withIdentifiers: ["outbox-" + id.uuidString])
        center.removeDeliveredNotifications(withIdentifiers: ["outbox-" + id.uuidString])
    }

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
        let action = response.actionIdentifier
        if action == "archive" || action == "reply" {
            await handleMailAction(response)
            return
        }
        let info = response.notification.request.content.userInfo
        let id = info["itemID"] as? String
        let messageID = info["messageID"] as? String
        await MainActor.run {
            self.openMessageID = messageID
            self.openItemID = id
        }
    }
}
