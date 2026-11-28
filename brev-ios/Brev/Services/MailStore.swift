import Foundation
import SwiftMail

/// Felles innboks for alle kontoer. Det skjermene leser fra.
@MainActor
final class MailStore: ObservableObject {
    @Published private(set) var items: [MailItem] = []
    @Published private(set) var isLoading = false
    /// Feil per konto, vises som et banner øverst i innboksen
    @Published private(set) var accountErrors: [UUID: String] = [:]
    /// Siste feil fra en handling (arkiver, slett, send …)
    @Published var actionError: String?
    /// Hvilken postkasse som vises (alle innbokser, ulest, en konto, et filter …)
    @Published var scope: MailboxScope = .all

    typealias FetchResult = (UUID, Result<[MailItem], Error>)

    let accounts: AccountStore
    let settings: SettingsStore
    private var services: [UUID: MailService] = [:]
    private var bodies: [String: Message] = [:]

    private var folderCache: [UUID: [String]] = [:]

    /// Hendelser Brev har funnet i e-post (nøkkel: MailItem.id)
    @Published private(set) var suggestions: [String: EventSuggestion] = [:]
    private var scanCache = ScanCache.load()
    private var scanning = false

    init(accounts: AccountStore, settings: SettingsStore) {
        self.accounts = accounts
        self.settings = settings
        let dismissed = Set(scanCache.dismissed)
        suggestions = scanCache.found.filter { !dismissed.contains($0.key) && $0.value.end > Date() }
    }

    var visibleItems: [MailItem] { items(in: scope) }

    func items(in scope: MailboxScope) -> [MailItem] {
        switch scope {
        case .all: return items
        case .unread: return items.filter { !$0.isSeen }
        case .flagged: return items.filter(\.isFlagged)
        case .account(let id): return items.filter { $0.accountID == id }
        case .filter(let id):
            guard let f = settings.filter(id) else { return [] }
            return items.filter { f.includes($0) }
        }
    }

    func unreadCount(in scope: MailboxScope) -> Int {
        items(in: scope).filter { !$0.isSeen }.count
    }

    /// Kontoen nye e-poster skal sendes fra når man står i denne postkassen
    var defaultAccountID: UUID? {
        if case .account(let id) = scope { return id }
        if case .filter(let fid) = scope, let id = settings.filter(fid)?.accountID { return id }
        return accounts.accounts.first?.id
    }

    /// E-posten som kommer etter denne i lista som vises (brukes av «gå til neste»)
    func neighbor(after item: MailItem) -> MailItem? {
        let list = visibleItems
        guard let i = list.firstIndex(where: { $0.id == item.id }) else { return nil }
        if i + 1 < list.count { return list[i + 1] }
        return i > 0 ? list[i - 1] : nil
    }

    func item(_ id: String) -> MailItem? { items.first { $0.id == id } }

    // MARK: Tjenester

    func service(for account: Account) -> MailService {
        if let existing = services[account.id], existing.account == account {
            return existing
        }
        if let old = services[account.id] { Task { await old.disconnect() } }
        let fresh = MailService(account: account)
        services[account.id] = fresh
        return fresh
    }

    private func service(_ accountID: UUID) -> MailService? {
        accounts.account(accountID).map { service(for: $0) }
    }

    /// Kalles når en konto er endret eller slettet
    func reset(_ accountID: UUID) {
        if let old = services.removeValue(forKey: accountID) { Task { await old.disconnect() } }
        accountErrors[accountID] = nil
        folderCache[accountID] = nil
        if accounts.account(accountID) == nil {
            items.removeAll { $0.accountID == accountID }
            if scope == .account(accountID) { scope = .all }
        }
    }

    // MARK: Hente

    func refresh() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }

        var fetched: [MailItem] = []
        var failed: Set<UUID> = []
        let list = accounts.accounts.map { ($0.id, service(for: $0)) }

        await withTaskGroup(of: FetchResult.self) { group in
            for (id, svc) in list {
                group.addTask {
                    do { return (id, .success(try await svc.fetchInbox())) }
                    catch { return (id, .failure(error)) }
                }
            }
            for await (id, result) in group {
                switch result {
                case .success(let mails):
                    fetched += mails
                    accountErrors[id] = nil
                case .failure(let error):
                    failed.insert(id)
                    accountErrors[id] = Self.describe(error)
                }
            }
        }

        // Behold det vi allerede har for kontoer som feilet, og gjenbruk forhåndsvisninger
        let kept = items.filter { failed.contains($0.accountID) }
        let previews = Dictionary(items.compactMap { i in i.preview.map { (i.id, $0) } }, uniquingKeysWith: { a, _ in a })
        items = (fetched.map { var i = $0; i.preview = previews[i.id]; return i } + kept)
            .sorted { $0.date > $1.date }

        // Husk høyeste UID per konto, så bakgrunnssjekken bare varsler om e-post som kom etterpå
        for (id, list) in Dictionary(grouping: fetched, by: \.accountID) {
            if let maxUID = list.map(\.uid).max() { NotificationManager.setLastSeenUID(maxUID, for: id) }
        }
        await applyRules()
        await loadPreviews()
        await scanForEvents()
    }

    /// Henter innholdet til de øverste e-postene i bakgrunnen, for forhåndsvisning i lista.
    private func loadPreviews() async {
        let targets = items.prefix(40).filter { $0.preview == nil }
        for item in targets {
            guard let svc = service(item.accountID),
                  let message = try? await svc.fetchMessage(item) else { continue }
            bodies[item.id] = message
            update(item.id) { $0.preview = Self.preview(of: message) }
        }
    }

    func message(for item: MailItem) async throws -> Message {
        if let cached = bodies[item.id] { return cached }
        guard let svc = service(item.accountID) else { throw MailError.missingPassword }
        let message = try await svc.fetchMessage(item)
        bodies[item.id] = message
        return message
    }

    /// Teksten i en e-post som allerede er hentet (uten nettverk)
    func cachedText(for item: MailItem) -> String? {
        guard let message = bodies[item.id] else { return nil }
        return message.textBody ?? message.htmlBody.map(HTMLText.plain)
    }

    /// Innholdet som ren tekst (til titting). Merker ikke som lest.
    func plainText(for item: MailItem) async -> String? {
        guard let message = try? await message(for: item) else { return nil }
        let body = message.textBody ?? message.htmlBody.map(HTMLText.plain) ?? ""
        return String(body.prefix(1500))
    }

    // MARK: Handlinger (oppdaterer skjermen med en gang, angrer hvis serveren sier nei)

    func markSeen(_ item: MailItem) async {
        guard !item.isSeen else { return }
        await setSeen(item, true)
    }

    func toggleSeen(_ item: MailItem) async {
        await setSeen(item, !item.isSeen)
    }

    private func setSeen(_ item: MailItem, _ seen: Bool) async {
        update(item.id) { $0.isSeen = seen }
        do { try await service(item.accountID)?.setSeen(item.uid, seen) }
        catch { update(item.id) { $0.isSeen = !seen }; actionError = Self.describe(error) }
    }

    func toggleFlag(_ item: MailItem) async {
        let flagged = !item.isFlagged
        update(item.id) { $0.isFlagged = flagged }
        do { try await service(item.accountID)?.setFlagged(item.uid, flagged) }
        catch { update(item.id) { $0.isFlagged = !flagged }; actionError = Self.describe(error) }
    }

    func archive(_ item: MailItem, quiet: Bool = false) async {
        await remove(item, quiet: quiet) { try await $0.archive(item.uid) }
    }

    func trash(_ item: MailItem, quiet: Bool = false) async {
        await remove(item, quiet: quiet) { try await $0.trash(item.uid) }
    }

    func move(_ item: MailItem, to folder: String, quiet: Bool = false) async {
        await remove(item, quiet: quiet) { try await $0.move(item.uid, to: folder) }
    }

    func folders(for accountID: UUID) async -> [String] {
        if let cached = folderCache[accountID] { return cached }
        guard let svc = service(accountID) else { return [] }
        do {
            let list = try await svc.folders()
            folderCache[accountID] = list
            return list
        } catch {
            actionError = Self.describe(error)
            return []
        }
    }

    // MARK: Kalenderforslag

    func suggestion(for id: String) -> EventSuggestion? { suggestions[id] }

    func dismissSuggestion(_ id: String) {
        suggestions[id] = nil
        if !scanCache.dismissed.contains(id) { scanCache.dismissed.append(id) }
        scanCache.save()
    }

    /// Går gjennom nyere e-post (siste 3 uker) som ikke er sjekket ennå
    func scanForEvents() async {
        guard settings.suggestEvents, !scanning else { return }
        scanning = true
        defer { scanning = false }
        let cutoff = Date().addingTimeInterval(-21 * 86400)
        for item in items.prefix(40) where item.date > cutoff {
            guard !scanCache.isChecked(item.id), let message = bodies[item.id] else { continue }
            await scan(item, message)
        }
    }

    /// Sjekk én e-post (brukes også når den åpnes)
    func scanIfNeeded(_ item: MailItem, _ message: Message) async {
        guard settings.suggestEvents, !scanCache.isChecked(item.id) else { return }
        await scan(item, message)
    }

    private func scan(_ item: MailItem, _ message: Message) async {
        let text = message.textBody ?? message.htmlBody.map(HTMLText.plain) ?? ""
        let found = await EventDetector.detect(subject: item.subject, body: text,
                                               sender: item.senderName, received: item.date)
        if let found {
            scanCache.found[item.id] = found
            if !scanCache.dismissed.contains(item.id) { suggestions[item.id] = found }
        } else {
            scanCache.none.append(item.id)
        }
        scanCache.trim()
        scanCache.save()
    }

    // MARK: Regler

    /// Går gjennom innboksen og gjør det reglene sier. Kjøres etter hver oppdatering.
    private func applyRules() async {
        let rules = settings.rules.filter(\.enabled)
        guard !rules.isEmpty else { return }
        for item in items {
            guard let rule = rules.first(where: { $0.applies(to: item) }) else { continue }
            await run(rule, on: item)
        }
    }

    /// Kjører én regel på alt som passer nå (knappen «Kjør nå» i regeleditoren)
    func runNow(_ rule: MailRule) async -> Int {
        let hits = items.filter { rule.applies(to: $0) }
        for item in hits { await run(rule, on: item) }
        return hits.count
    }

    private func run(_ rule: MailRule, on item: MailItem) async {
        switch rule.action {
        case .markRead:
            if !item.isSeen { await setSeen(item, true) }
        case .flag:
            if !item.isFlagged { await toggleFlag(item) }
        case .archive:
            await archive(item, quiet: true)
        case .trash:
            await trash(item, quiet: true)
        case .move:
            await move(item, to: rule.folder, quiet: true)
        }
    }

    private func remove(_ item: MailItem, quiet: Bool = false, _ action: (MailService) async throws -> Void) async {
        guard let svc = service(item.accountID),
              let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        let removed = items.remove(at: index)
        do {
            try await action(svc)
            bodies[item.id] = nil
        } catch {
            items.insert(removed, at: min(index, items.count))
            if !quiet { actionError = Self.describe(error) }
        }
    }

    // MARK: Sende

    func send(_ email: Email, from accountID: UUID) async throws {
        guard let svc = service(accountID) else { throw MailError.missingPassword }
        try await svc.send(email)
    }

    // MARK: Hjelpere

    private func update(_ id: String, _ change: (inout MailItem) -> Void) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[i])
    }

    static func preview(of message: Message) -> String {
        let raw = message.textBody ?? message.htmlBody.map(HTMLText.plain) ?? ""
        let collapsed = raw
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return String(collapsed.prefix(160))
    }

    static func describe(_ error: Error) -> String {
        if let local = error as? LocalizedError, let text = local.errorDescription { return text }
        return String(describing: error)
    }
}

enum HTMLText {
    /// Grov HTML → tekst, nok til forhåndsvisning og sitat i svar.
    static func plain(_ html: String) -> String {
        var s = html
        s = s.replacingOccurrences(of: "(?is)<(style|script|head)[^>]*>.*?</\\1>", with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: "(?i)<br\\s*/?>|</p>|</div>|</tr>|</li>", with: "\n", options: .regularExpression)
        s = s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        let entities = ["&nbsp;": " ", "&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'",
                        "&aring;": "å", "&Aring;": "Å", "&oslash;": "ø", "&Oslash;": "Ø", "&aelig;": "æ", "&AElig;": "Æ"]
        for (k, v) in entities { s = s.replacingOccurrences(of: k, with: v) }
        s = s.replacingOccurrences(of: "\n[ \t]*\n[\\s]*", with: "\n\n", options: .regularExpression)
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}


/// Husker hvilke e-poster som er sjekket for hendelser, så de ikke skannes på nytt.
struct ScanCache: Codable {
    var found: [String: EventSuggestion] = [:]
    var none: [String] = []
    var dismissed: [String] = []

    private static let key = "brev.scanCache"

    func isChecked(_ id: String) -> Bool { found[id] != nil || none.contains(id) }

    static func load() -> ScanCache {
        guard let data = UserDefaults.standard.data(forKey: key),
              let cache = try? JSONDecoder().decode(ScanCache.self, from: data) else { return ScanCache() }
        return cache
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: Self.key) }
    }

    mutating func trim() {
        if none.count > 1500 { none.removeFirst(none.count - 1000) }
        if dismissed.count > 1500 { dismissed.removeFirst(dismissed.count - 1000) }
        if found.count > 800 {
            let old = found.filter { $0.value.end < Date() }.map(\.key)
            old.forEach { found[$0] = nil }
        }
    }
}
