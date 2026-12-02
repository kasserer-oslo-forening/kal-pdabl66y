import Foundation
import UserNotifications
import SwiftMail

/// «Påminn meg hvis ingen svarer» (Tor 2.12.2026), som «Follow-up» i Spark og «Nudge» i Gmail.
/// Når du sender, kan du be Brev si fra om noen dager hvis ingen har svart. Kommer det et svar
/// (en e-post som viser til den du sendte), tas påminnelsen bort av seg selv.
struct Oppfolging: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    /// Message-ID-en til e-posten du sendte
    var messageID: String
    var accountID: UUID
    var subject: String
    /// Mottakeren (navn eller adresse), til teksten i påminnelsen
    var to: String
    var toAddress: String
    var sent = Date()
    var due: Date

    var isDue: Bool { due <= Date() }
}

@MainActor
final class OppfolgingStore: ObservableObject {
    static let shared = OppfolgingStore()
    @Published private(set) var all: [Oppfolging] = []
    private static let key = "brev.oppfolging"

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let list = try? JSONDecoder().decode([Oppfolging].self, from: data) { all = list }
    }

    /// Påminnelser som har gått ut uten svar
    var due: [Oppfolging] { all.filter(\.isDue).sorted { $0.due < $1.due } }

    /// Valgene i skrivevinduet
    static func choices(now: Date = Date()) -> [(title: String, date: Date)] {
        let cal = Calendar.current
        func morgen(_ days: Int) -> Date {
            let d = cal.date(byAdding: .day, value: days, to: now) ?? now
            return cal.date(bySettingHour: 9, minute: 0, second: 0, of: d) ?? d
        }
        return [("Om 1 dag", morgen(1)), ("Om 3 dager", morgen(3)), ("Om 1 uke", morgen(7))]
    }

    func add(_ o: Oppfolging) {
        all.append(o)
        save()
        Task { await Self.schedule(o) }
    }

    func remove(_ id: UUID) {
        all.removeAll { $0.id == id }
        save()
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["oppfolging-" + id.uuidString])
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["oppfolging-" + id.uuidString])
    }

    /// Utsett påminnelsen
    func snooze(_ id: UUID, until date: Date) {
        guard let i = all.firstIndex(where: { $0.id == id }) else { return }
        all[i].due = date
        save()
        let o = all[i]
        Task { await Self.schedule(o) }
    }

    /// Tar bort påminnelser der det har kommet svar (en e-post som viser til den du sendte)
    func check(against items: [MailItem]) {
        guard !all.isEmpty else { return }
        var svar = Set<String>()
        for item in items {
            for r in item.info.references ?? [] { svar.insert(r.description) }
            if let r = item.info.inReplyTo?.description { svar.insert(r) }
        }
        for o in all where svar.contains(o.messageID) { remove(o.id) }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(all) { UserDefaults.standard.set(data, forKey: Self.key) }
    }

    private static func schedule(_ o: Oppfolging) async {
        let content = UNMutableNotificationContent()
        content.title = "Ingen svar fra \(o.to)"
        content.body = "«\(o.subject.isEmpty ? "(uten emne)" : o.subject)» – vil du følge opp?"
        content.sound = .default
        let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: o.due)
        let request = UNNotificationRequest(identifier: "oppfolging-" + o.id.uuidString, content: content,
                                            trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false))
        try? await UNUserNotificationCenter.current().add(request)
    }
}

extension Oppfolging {
    /// Ny e-post som følger opp den du sendte (svar i samme samtale)
    var composeContext: ComposeContext {
        var c = ComposeContext(accountID: accountID)
        c.to = toAddress
        let s = subject.trimmingCharacters(in: .whitespaces)
        c.subject = s.lowercased().hasPrefix("re:") || s.lowercased().hasPrefix("sv:") ? s : "Re: " + s
        let rå = messageID.trimmingCharacters(in: CharacterSet(charactersIn: "<> "))
        if let mid = MessageID(messageID) ?? MessageID(rå) ?? MessageID("<" + rå + ">") {
            c.inReplyTo = mid
            c.references = [mid]
        }
        return c
    }
}
