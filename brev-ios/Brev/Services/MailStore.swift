import Foundation
import Network
#if os(iOS)
import UIKit
import AudioToolbox
#endif
import SwiftMail
import Combine

/// Felles innboks for alle kontoer. Det skjermene leser fra.
@MainActor
final class MailStore: ObservableObject {
    @Published private(set) var items: [MailItem] = []
    @Published private(set) var isLoading = false
    /// Feil per konto, vises som et banner øverst i innboksen
    @Published private(set) var accountErrors: [UUID: String] = [:]
    /// Antall henteforsøk på rad som har feilet per konto. Korte nettbrudd vises ikke (Tor 30.11).
    private var failureCounts: [UUID: Int] = [:]
    /// Siste feil fra en handling (arkiver, slett, send …)
    @Published var actionError: String?
    /// Hvilken postkasse som vises (alle innbokser, ulest, en konto, et filter …)
    @Published var scope: MailboxScope = .all
    /// Vis bare én konto (velges i menyen øverst til venstre). nil = alle innbokser
    @Published var accountFilter: UUID?
    /// E-post i spesialmappene (Kladd, Sendt, Arkiv, Søppelpost), hentet når mappen åpnes
    @Published private(set) var folderItems: [SpecialFolder: [MailItem]] = [:]
    @Published private(set) var loadingFolder: SpecialFolder?
    /// Utsatte e-poster: MailItem.id → når den skal tilbake i innboksen (lagres på telefonen)
    @Published private(set) var snoozed: [String: Date] = MailStore.loadSnoozed()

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
        // Vis lista slik den var sist med en gang; synk erstatter den når den er ferdig
        if let cached = Self.loadCache() {
            items = cached.items
            folderItems = cached.folders
        }
        // Innboks-lista har bare e-post fra innboksen (rydder bort det en feil la der 2.12.2026)
        items.removeAll { $0.folder != "INBOX" }
        // «Arkiver» på e-post som ikke ligger i innboksen (f.eks. Sendt) kan aldri lykkes – ta dem ut av køen
        if pendingActions.contains(where: { $0.kind == .archive && $0.folder != "INBOX" }) {
            pendingActions.removeAll { $0.kind == .archive && $0.folder != "INBOX" }
            PendingAction.saveAll(pendingActions)
        }
        hiddenByRule = ruleRemovals(items)   // ikke vis det en regel skal ta ut, mens lista åpnes
        BodyDisk.prune()
        if !outbox.isEmpty || !pendingActions.isEmpty || LocalDrafts.all().contains(where: { $0.saveToServer == true }) { startNetworkWatch() }
        #if os(iOS)
        // Ble appen lukket mens et skrivevindu var åpent? Åpne kladden igjen (som Apple Mail).
        if let open = LocalDrafts.all().filter({ $0.saveToServer != true && $0.updated > Date().addingTimeInterval(-14 * 86400) })
            .max(by: { $0.updated < $1.updated }) {
            reopenCompose = open.context
        }
        #endif
        cacheSaver = Publishers.CombineLatest($items, $folderItems)
            .dropFirst()
            .debounce(for: .seconds(1), scheduler: RunLoop.main)
            .sink { items, folders in Self.saveCache(items: items, folders: folders) }
    }

    // MARK: Hurtigbuffer på disk

    private var cacheSaver: AnyCancellable?

    private struct MailCache: Codable {
        var items: [MailItem]
        var folders: [SpecialFolder: [MailItem]]
    }

    nonisolated private static var cacheURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("brev-epostliste.json")
    }

    private static func loadCache() -> MailCache? {
        guard let data = try? Data(contentsOf: cacheURL) else { return nil }
        return try? JSONDecoder().decode(MailCache.self, from: data)
    }

    private static func saveCache(items: [MailItem], folders: [SpecialFolder: [MailItem]]) {
        // Kodes på hovedtråden (MailItem er hovedaktør-isolert); bare skrivingen til disk skjer i bakgrunnen.
        guard let data = try? JSONEncoder().encode(MailCache(items: items, folders: folders)) else { return }
        let url = cacheURL
        Task.detached(priority: .utility) {
            try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }

    var visibleItems: [MailItem] { items(in: scope) }

    func items(in scope: MailboxScope) -> [MailItem] {
        let active = Set(accounts.active.map(\.id))
        // Det en regel tar ut av innboksen, vises aldri – heller ikke mens serveren jobber (Tor 2.12.2026)
        let skjult = hiddenByRule
        return unfiltered(in: scope).filter { item in
            active.contains(item.accountID) && (accountFilter == nil || item.accountID == accountFilter)
                && !skjult.contains(item.id)
        }
    }

    private func unfiltered(in scope: MailboxScope) -> [MailItem] {
        let now = Date()
        let awake = items.filter { (snoozed[$0.id] ?? .distantPast) <= now }
        switch scope {
        case .all: return awake
        case .unread: return awake.filter { !$0.isSeen }
        case .flagged: return items.filter(\.isFlagged)
        case .snoozed:
            return items.filter { (snoozed[$0.id] ?? .distantPast) > now }
                .sorted { (snoozed[$0.id] ?? now) < (snoozed[$1.id] ?? now) }
        case .account(let id): return awake.filter { $0.accountID == id }
        case .filter(let id):
            guard let f = settings.filter(id) else { return [] }
            return awake.filter { f.includes($0) }
        case .folder(let folder): return folderItems[folder] ?? []
        }
    }

    /// Uleste i innboksen til én konto (for menyen øverst til venstre)
    func unreadInbox(_ accountID: UUID?) -> Int {
        let now = Date()
        let active = Set(accounts.active.map(\.id))
        return items.filter {
            !$0.isSeen && active.contains($0.accountID) && (accountID == nil || $0.accountID == accountID)
                && (snoozed[$0.id] ?? .distantPast) <= now
        }.count
    }

    func unreadCount(in scope: MailboxScope) -> Int {
        items(in: scope).filter { !$0.isSeen }.count
    }

    /// Kontoen nye e-poster skal sendes fra når man står i denne postkassen
    var defaultAccountID: UUID? {
        if case .account(let id) = scope { return id }
        if case .filter(let fid) = scope, let id = settings.filter(fid)?.accountID { return id }
        if let accountFilter { return accountFilter }
        return accounts.active.first?.id
    }

    /// E-posten som kommer etter denne i lista som vises (brukes av «gå til neste»)
    func neighbor(after item: MailItem) -> MailItem? {
        let list = visibleItems
        guard let i = list.firstIndex(where: { $0.id == item.id }) else { return nil }
        if i + 1 < list.count { return list[i + 1] }
        return i > 0 ? list[i - 1] : nil
    }

    func item(_ id: String) -> MailItem? {
        items.first { $0.id == id }
            ?? folderItems.values.lazy.flatMap { $0 }.first { $0.id == id }
            ?? searchResults.first { $0.id == id }
    }

    // MARK: Søk

    /// Treffene for søket som vises nå (lokale treff først, så serverens)
    @Published private(set) var searchResults: [MailItem] = []
    @Published private(set) var isSearching = false
    @Published private(set) var searchedText = ""
    private var searchKey = ""

    /// Søker i det som er hentet med en gang, og på serverne i bakgrunnen.
    /// `scope: .current` søker bare i mappen du står i, som i Spark.
    func search(_ text: String, scope: SearchScope, force: Bool = false) async {
        let query = MailSearchQuery(text)
        // Samme søk som sist (f.eks. tilbake fra en e-post): behold lista, ikke søk på nytt
        let key = "\(text)|\(scope.rawValue)|\(self.scope)|\(accountFilter?.uuidString ?? "alle")"
        if !force, key == searchKey, searchedText == text { return }
        searchKey = key
        searchedText = text
        guard !query.isEmpty else {
            searchResults = []
            isSearching = false
            return
        }
        // 1. Med en gang: hurtigbufferet for dette søket, det som er lastet, og søkeindeksen (siste år).
        //    Bytter du mellom «Innboks» og «Alle mapper», står lista fra sist der med en gang (Tor 2.12.2026).
        if searchIndex == nil { await loadSearchIndex() }
        let loaded: [MailItem] = scope == .current
            ? items(in: self.scope)
            : items + folderItems.values.flatMap { $0 }
        let indexFilter = indexPoolFilter(scope)
        let cached = searchCache[key]
        // Selve gjennomgangen (opptil et år med e-post) skjer utenfor hovedtråden, så tastaturet
        // aldri henger mens du skriver (Tor 3.12.2026: hang etter ett tegn)
        let local = await Task.detached(priority: .userInitiated) {
            let pool = loaded + Self.indexPool(indexFilter)
            return Self.merge(pool.filter { query.matches($0) }, cached?.results ?? [])
        }.value
        guard searchedText == text else { return }   // du har skrevet videre
        if Task.isCancelled {
            searchKey = ""   // samme søk igjen skal kjøres helt
            return
        }
        searchResults = withPreviews(Self.capped(local))
        // Forhåndsvisning for de lokale treffene som mangler den hentes med en gang, ikke først
        // når serveren har svart (Tor 3.12.2026)
        Task { await fillSearchPreviews(text) }
        // Ferskt nok: ikke spør serveren igjen
        if !force, let cached, Date().timeIntervalSince(cached.date) < 5 * 60 {
            isSearching = false
            return
        }
        isSearching = true
        defer { if searchedText == text { isSearching = false } }
        // Lokale treff vises med en gang; serveren spørres først når du har sluttet å skrive litt
        if !force && cached == nil {
            try? await Task.sleep(for: .milliseconds(350))
            if Task.isCancelled || searchedText != text {
                if searchedText == text { searchKey = "" }   // samme søk igjen skal spørre serveren
                return
            }
        }

        // 2. Serveren: hvilke mapper i hvilke kontoer
        let wanted = accounts.active.filter { accountFilter == nil || $0.id == accountFilter }
        var jobs: [(UUID, MailService, [String])] = []
        for acc in wanted {
            let svc = service(for: acc)
            var boxes: [String] = []
            if scope == .all {
                boxes = await svc.allSearchMailboxes()
            } else if case .folder(let f) = self.scope {
                if let name = try? await svc.folderName(f) { boxes = [name] }
            } else {
                // Innboks søker også i arkivet (Gmail: «Alle e-poster»)
                boxes.append("INBOX")
                if let archive = try? await svc.folderName(.archive), !boxes.contains(archive) {
                    boxes.append(archive)
                }
            }
            if !boxes.isEmpty { jobs.append((acc.id, svc, boxes)) }
        }
        var remote: [MailItem] = []
        await withTaskGroup(of: [MailItem].self) { group in
            for (_, svc, boxes) in jobs {
                for box in boxes {
                    group.addTask { (try? await svc.search(query, in: box)) ?? [] }
                }
            }
            for await found in group {
                remote += found
                // Vis treffene fra hver konto så snart de kommer, uten å ta bort noe som står der
                guard searchedText == text else { continue }
                searchResults = withPreviews(Self.capped(Self.merge(searchResults, found)))
            }
        }
        guard searchedText == text else { return }   // nytt søk har startet
        // Det som står i Utsatt/Ulest/Festet filtreres også lokalt
        let filtered: [MailItem]
        switch self.scope {
        case .unread where scope == .current: filtered = remote.filter { !$0.isSeen }
        case .flagged where scope == .current: filtered = remote.filter(\.isFlagged)
        default: filtered = remote
        }
        let merged = await Task.detached(priority: .userInitiated) { Self.merge(local, filtered) }.value
        guard searchedText == text else { return }
        searchResults = withPreviews(Self.capped(merged))
        searchCache[key] = (Date(), searchResults)
        trimSearchCache()
        await fillSearchPreviews(text)
        if searchedText == text { searchCache[key] = (Date(), searchResults) }
    }

    /// Forhåndsvisning for de øverste treffene som mangler den: fra telefonen hvis e-posten er lagret,
    /// ellers hentes noen få samtidig (ikke én og én). Lagres på telefonen, så neste søk har dem med en gang.
    private var previewLoading = Set<String>()
    private func fillSearchPreviews(_ text: String) async {
        let missing = searchResults.prefix(12).filter { $0.preview == nil && !previewLoading.contains($0.id) }
        guard !missing.isEmpty else { return }
        previewLoading.formUnion(missing.map(\.id))
        defer { previewLoading.subtract(missing.map(\.id)) }
        await withTaskGroup(of: (MailItem, String?).self) { group in
            for item in missing.prefix(8) {
                group.addTask { @MainActor in
                    guard let message = try? await self.message(for: item) else { return (item, nil) }
                    return (item, Self.preview(of: message))
                }
            }
            for await (item, preview) in group {
                guard let preview else { continue }
                previewCache[item.id] = preview
                PreviewDisk.set(preview, for: item)
                guard searchedText == text else { continue }
                if let i = searchResults.firstIndex(where: { $0.id == item.id }) { searchResults[i].preview = preview }
            }
        }
    }

    /// Søkeresultat for de siste søkene (tekst + mappe + konto), så det er der med en gang du bytter tilbake
    private var searchCache: [String: (date: Date, results: [MailItem])] = [:]
    /// Forhåndsvisninger som er laget i søket (også for e-post som ikke ligger i innboksen)
    private var previewCache: [String: String] = [:]

    private func trimSearchCache() {
        guard searchCache.count > 30 else { return }
        for (k, _) in searchCache.sorted(by: { $0.value.date < $1.value.date }).prefix(searchCache.count - 30) {
            searchCache[k] = nil
        }
    }

    /// Fyller inn forhåndsvisning fra minnet eller fra e-post som er lagret på telefonen
    private func withPreviews(_ list: [MailItem]) -> [MailItem] {
        list.enumerated().map { n, item in
            guard item.preview == nil else { return item }
            var i = item
            if let p = previewCache[item.id] ?? PreviewDisk.get(item) {
                i.preview = p
            } else if n < 40, let message = bodies[item.id] {   // de øverste; resten fylles inn under
                let p = Self.preview(of: message)
                i.preview = p
                PreviewDisk.set(p, for: item)
            }
            return i
        }
    }

    // MARK: Søkeindeks (siste måned, på telefonen)

    private var searchIndex: SearchIndexFile?
    private var indexBuilding = false

    private func loadSearchIndex() async {
        guard searchIndex == nil else { return }
        searchIndex = await SearchIndexDisk.load() ?? SearchIndexFile(built: .distantPast, entries: [])
    }

    /// Hva som skal hentes fra indeksen for søket (regnes ut på hovedtråden, brukes utenfor)
    struct IndexPoolFilter: Sendable {
        var entries: [SearchIndexEntry]
        var active: Set<UUID>
        var roles: Set<String>?
        var account: UUID?
        var unreadOnly = false
        var flaggedOnly = false
    }

    /// Indekstreffene som hører til søket: mappen du står i, eller alt
    private func indexPoolFilter(_ searchScope: SearchScope) -> IndexPoolFilter? {
        guard let entries = searchIndex?.entries, !entries.isEmpty else { return nil }
        var filter = IndexPoolFilter(entries: entries, active: Set(accounts.active.map(\.id)),
                                     roles: nil, account: accountFilter)
        if searchScope == .current {
            switch self.scope {
            case .folder(let f): filter.roles = [f.rawValue]
            case .filter, .snoozed: return nil
            case .account(let id): filter.roles = ["inbox", "archive"]; filter.account = id
            default: filter.roles = ["inbox", "archive"]
            }
            if case .unread = self.scope { filter.unreadOnly = true }
            if case .flagged = self.scope { filter.flaggedOnly = true }
        }
        return filter
    }

    private nonisolated static func indexPool(_ filter: IndexPoolFilter?) -> [MailItem] {
        guard let f = filter else { return [] }
        var pool = f.entries.filter { e in
            f.active.contains(e.item.accountID)
                && (f.account == nil || e.item.accountID == f.account)
                && (f.roles == nil || f.roles!.contains(e.role))
        }.map(\.item)
        if f.unreadOnly { pool = pool.filter { !$0.isSeen } }
        if f.flaggedOnly { pool = pool.filter(\.isFlagged) }
        return pool
    }

    /// Høyst så mange treff vises (de nyeste). Ett eller to tegn kan treffe nesten all e-post,
    /// og tusenvis av rader får lista og tastaturet til å henge.
    nonisolated static let searchLimit = 250

    private nonisolated static func capped(_ list: [MailItem]) -> [MailItem] {
        list.count > searchLimit ? Array(list.prefix(searchLimit)) : list
    }

    /// Søkeindeksen: overskriftene for det siste året. Hele året hentes én gang i døgnet; ellers bare
    /// de siste dagene (høyst hvert 10. minutt), så den alltid er fersk uten å laste mye (Tor 2.12.2026).
    func updateSearchIndex(force: Bool = false) async {
        await loadSearchIndex()
        guard !indexBuilding else { return }
        let built = searchIndex?.built ?? .distantPast
        let fullBuilt = searchIndex?.fullBuilt ?? .distantPast
        let full = force || Date().timeIntervalSince(fullBuilt) > 24 * 3600 || (searchIndex?.entries.isEmpty ?? true)
        if !full, Date().timeIntervalSince(built) < 10 * 60 { return }
        indexBuilding = true
        defer { indexBuilding = false }
        let days = full ? SearchIndexDisk.days : 3
        let since = Calendar.current.date(byAdding: .day, value: -days, to: Date()) ?? Date()
        let jobs = accounts.active.map { ($0, service(for: $0)) }
        var entries: [SearchIndexEntry] = []
        var done = Set<String>()   // "konto|mappe" som ble hentet
        await withTaskGroup(of: ([SearchIndexEntry], [String]).self) { group in
            for (acc, svc) in jobs {
                group.addTask {
                    var boxes: [(String, String)] = []
                    if acc.kind == .gmail {
                        // «Alle e-poster» har både innboks, arkiv og sendt
                        if let all = try? await svc.folderName(.archive) { boxes = [(all, "archive")] }
                    } else {
                        boxes = [("INBOX", "inbox")]
                        for f in [SpecialFolder.archive, .sent, .drafts] {
                            if let name = try? await svc.folderName(f), !boxes.contains(where: { $0.0 == name }) {
                                boxes.append((name, f.rawValue))
                            }
                        }
                    }
                    var out: [SearchIndexEntry] = []
                    var ok: [String] = []
                    for (box, role) in boxes {
                        if let found = try? await svc.recent(in: box, since: since) {
                            out += found.map { SearchIndexEntry(item: $0, role: role) }
                            ok.append("\(acc.id.uuidString)|\(box)")
                        }
                    }
                    return (out, ok)
                }
            }
            for await (found, ok) in group { entries += found; done.formUnion(ok) }
        }
        // Behold det gamle for mapper som ikke ble hentet nå, og (ved påfyll) alt eldre enn perioden.
        // Utenfor hovedtråden: indeksen kan ha titusenvis av poster, og dette skjer når du begynner å søke.
        let old = searchIndex?.entries ?? []
        let fetched = entries
        let doneKeys = done
        let merged = await Task.detached(priority: .utility) { () -> [SearchIndexEntry] in
            let kept = old.filter { e in
                let key = "\(e.item.accountID.uuidString)|\(e.item.folder)"
                return !doneKeys.contains(key) || (!full && e.item.date < since)
            }
            let cutoff = Calendar.current.date(byAdding: .day, value: -SearchIndexDisk.days, to: Date()) ?? Date()
            var seen = Set<String>()
            return (fetched + kept).filter { $0.item.date >= cutoff && seen.insert($0.item.id).inserted }
        }.value
        let allOK = done.count > 0
        let file = SearchIndexFile(built: allOK ? Date() : built, entries: merged,
                                   fullBuilt: full && allOK ? Date() : fullBuilt)
        searchIndex = file
        SearchIndexDisk.save(file)
    }

    /// Slettet e-post skal ikke dukke opp i søket fra indeksen
    private func dropFromIndex(_ item: MailItem) {
        guard let mid = item.info.messageId?.description else { return }
        searchIndex?.entries.removeAll { $0.item.info.messageId?.description == mid }
        for (k, v) in searchCache {
            searchCache[k] = (v.date, v.results.filter { $0.info.messageId?.description != mid })
        }
    }

    // MARK: Nylige søk

    @Published private(set) var recentSearches: [String] =
        UserDefaults.standard.stringArray(forKey: "brev.recentSearches") ?? []

    func rememberSearch(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard t.count >= 2 else { return }
        recentSearches.removeAll { $0.caseInsensitiveCompare(t) == .orderedSame }
        recentSearches.insert(t, at: 0)
        recentSearches = Array(recentSearches.prefix(12))
        UserDefaults.standard.set(recentSearches, forKey: "brev.recentSearches")
    }

    func forgetSearch(_ text: String) {
        recentSearches.removeAll { $0 == text }
        UserDefaults.standard.set(recentSearches, forKey: "brev.recentSearches")
    }

    func clearRecentSearches() {
        recentSearches = []
        UserDefaults.standard.removeObject(forKey: "brev.recentSearches")
    }

    func clearSearch() {
        searchKey = ""
        searchedText = ""
        searchResults = []
        isSearching = false
    }

    /// Slår sammen og fjerner doble (samme e-post i innboks og «Alle e-poster», eller videresendt kopi)
    private nonisolated static func merge(_ a: [MailItem], _ b: [MailItem]) -> [MailItem] {
        var seenIDs = Set<String>()
        var seenMessageIDs = Set<String>()
        var out: [MailItem] = []
        for item in a + b {
            if seenIDs.contains(item.id) { continue }
            if let mid = item.info.messageId?.description {
                if seenMessageIDs.contains(mid) { continue }
                seenMessageIDs.insert(mid)
            }
            seenIDs.insert(item.id)
            out.append(item)
        }
        return out.sorted { $0.date > $1.date }
    }

    /// Kjente personer (avsendere og mottakere) som passer med det som er skrevet, til forslag i søket
    func contactSuggestions(for text: String, limit: Int = 5) -> [(name: String, address: String)] {
        let needle = text.split(separator: " ").last.map(String.init)?.lowercased() ?? ""
        guard needle.count >= 2, !needle.contains(":") else { return [] }
        // Regnes ut én gang per bokstav, ikke hver gang lista tegnes på nytt
        let cacheKey = "\(needle)|\(limit)|\(items.count)|\(folderItems.values.reduce(0) { $0 + $1.count })"
        if let hit = contactSuggestionCache, hit.key == cacheKey { return hit.value }
        let value = computeContactSuggestions(needle: needle, limit: limit)
        contactSuggestionCache = (cacheKey, value)
        return value
    }

    private var contactSuggestionCache: (key: String, value: [(name: String, address: String)])?

    private func computeContactSuggestions(needle: String, limit: Int) -> [(name: String, address: String)] {
        var found: [String: String] = [:]
        for item in items + folderItems.values.flatMap({ $0 }) {
            let people = [(item.senderName, item.senderAddress)]
                + MailItem.all(item.info.toAddresses).map { ($0.name ?? $0.address, $0.address) }
            for (name, address) in people where !address.isEmpty {
                if name.lowercased().contains(needle) || address.lowercased().contains(needle) {
                    found[address.lowercased()] = name
                }
                if found.count >= limit * 3 { break }
            }
        }
        return found.map { (name: $0.value, address: $0.key) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            .prefix(limit).map { $0 }
    }

    /// Alle avsendere og mottakere i e-posten som er lastet (én oppføring per gang, så de du ofte
    /// har e-post med teller mest). Brukes til adresseforslag i skrivevinduet.
    func peopleHistory() -> [(name: String, address: String)] {
        var list: [(name: String, address: String)] = []
        for item in items + folderItems.values.flatMap({ $0 }) {
            list.append((item.senderName, item.senderAddress))
            for a in MailItem.all(item.info.toAddresses) + MailItem.all(item.info.ccAddresses) {
                list.append((a.name ?? "", a.address))
            }
        }
        let own = Set(accounts.accounts.map { $0.email.lowercased() })
        // Husk alle til neste gang; folk du selv har skrevet til, teller mest
        var husk: [(name: String, address: String, points: Int)] = list.map { ($0.name, $0.address, 1) }
        for item in items + folderItems.values.flatMap({ $0 }) where own.contains(item.senderAddress.lowercased()) {
            for a in MailItem.all(item.info.toAddresses) + MailItem.all(item.info.ccAddresses) { husk.append((a.name ?? "", a.address, 5)) }
        }
        ContactDirectory.shared.husk(husk.filter { !own.contains($0.address.lowercased()) })
        list += ContactDirectory.shared.kjenteListe
        return list.filter { !$0.address.isEmpty && !own.contains($0.address.lowercased()) }
    }

    /// Søketeksten for «e-post fra denne personen»: navnet i hermetegn, som Spark viser det
    static func fromToken(name: String, address: String) -> String {
        let clean = name.trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
        if clean.isEmpty || clean.lowercased() == address.lowercased() { return "fra:\(address)" }
        return "fra:\"\(clean)\""
    }

    // MARK: Spesialmapper

    /// Henter Kladd/Sendt/Arkiv/Søppelpost fra alle kontoer
    func loadFolder(_ folder: SpecialFolder) async {
        loadingFolder = folder
        defer { if loadingFolder == folder { loadingFolder = nil } }
        var fetched: [MailItem] = []
        let list = accounts.active.map { ($0.id, service(for: $0)) }
        await withTaskGroup(of: FetchResult.self) { group in
            for (id, svc) in list {
                group.addTask {
                    do { return (id, .success(try await svc.fetchFolder(folder))) }
                    catch { return (id, .failure(error)) }
                }
            }
            for await (_, result) in group {
                if case .success(let mails) = result { fetched += mails }
            }
        }
        let previews = Dictionary((folderItems[folder] ?? []).compactMap { i in i.preview.flatMap { $0.isEmpty ? nil : (i.id, $0) } },
                                  uniquingKeysWith: { a, _ in a })
        folderItems[folder] = fetched.map { var i = $0; i.preview = previews[i.id] ?? PreviewDisk.get(i); return i }
            .sorted { $0.date > $1.date }
        // Forhåndsvisning for de øverste
        for item in (folderItems[folder] ?? []).prefix(25) where item.preview == nil {
            guard let svc = service(item.accountID), let message = try? await svc.fetchMessage(item) else { continue }
            bodies[item.id] = message
            setPreview(item, message)
        }
    }

    // MARK: Samtaler (som Spark)

    /// Alle e-poster i samme samtale som denne, eldste først: koblet via Message-ID/References/In-Reply-To,
    /// eller samme emne når minst én av dem er et svar (Sv:/Re:). Samme e-post i flere mapper vises én gang.
    func thread(for item: MailItem) -> [MailItem] {
        let pool = items + folderItems.values.flatMap { $0 } + searchResults
        let key = Self.threadSubject(item.subject)
        var ids = Self.threadIDs(item)
        var found: [String: MailItem] = [item.id: item]
        var changed = true
        while changed {
            changed = false
            for c in pool where found[c.id] == nil && c.accountID == item.accountID {
                let cids = Self.threadIDs(c)
                let linked = !cids.isDisjoint(with: ids)
                let sameSubject = key.count > 3 && Self.threadSubject(c.subject) == key
                    && (Self.isReply(c.subject) || Self.isReply(item.subject))
                if linked || sameSubject {
                    found[c.id] = c
                    ids.formUnion(cids)
                    changed = true
                }
            }
        }
        var seen = Set<String>()
        return found.values
            .sorted { ($0.folder == "INBOX" ? 0 : 1, $0.date) < ($1.folder == "INBOX" ? 0 : 1, $1.date) }
            .filter { seen.insert($0.info.messageId?.description ?? $0.id).inserted }
            .sorted { $0.date < $1.date }
    }

    /// Henter Sendt i bakgrunnen (uten lastevisning), så egne svar kommer med i samtalen
    /// Hentes på nytt når den er over halvannet minutt gammel, så svar du har sendt fra andre
    /// programmer (Spark, Gmail) også kommer med i samtalen (Tor 2.12.2026)
    func preloadSentIfNeeded() async {
        if folderItems[.sent] != nil, Date().timeIntervalSince(sendtHentet) < 90 { return }
        guard !henterSendt else { return }
        henterSendt = true
        defer { henterSendt = false }
        if folderItems[.sent] == nil { folderItems[.sent] = [] }
        var fetched: [MailItem] = []
        for account in accounts.active {
            if let svc = service(account.id), let mails = try? await svc.fetchFolder(.sent, limit: 60) { fetched += mails }
        }
        sendtHentet = Date()
        folderItems[.sent] = fetched.sorted { $0.date > $1.date }
    }
    private var sendtHentet = Date.distantPast
    private var henterSendt = false

    /// Lista med én rad per samtale (Tor 2.12.2026): nyeste e-post vises, med alle i samtalen bak.
    /// Samme regler som `thread(for:)`: Message-ID/References/In-Reply-To, eller samme emne når én av dem er et svar.
    static func collapseThreads(_ list: [MailItem]) -> (rows: [MailItem], members: [String: [MailItem]]) {
        guard list.count > 1 else { return (list, [:]) }
        var parent = Array(0..<list.count)
        func find(_ i: Int) -> Int {
            var i = i
            while parent[i] != i { parent[i] = parent[parent[i]]; i = parent[i] }
            return i
        }
        func union(_ a: Int, _ b: Int) { let ra = find(a), rb = find(b); if ra != rb { parent[rb] = ra } }
        var owner: [String: Int] = [:]
        var bySubject: [String: [Int]] = [:]
        for (i, item) in list.enumerated() {
            let acct = item.accountID.uuidString
            for id in threadIDs(item) {
                let key = acct + "|" + id
                if let j = owner[key] { union(i, j) } else { owner[key] = i }
            }
            let subject = threadSubject(item.subject)
            if subject.count > 3 { bySubject[acct + "|" + subject, default: []].append(i) }
        }
        for (_, idx) in bySubject where idx.count > 1 && idx.contains(where: { isReply(list[$0].subject) }) {
            for i in idx.dropFirst() { union(idx[0], i) }
        }
        var groups: [Int: [MailItem]] = [:]
        var order: [Int] = []
        for (i, item) in list.enumerated() {
            let r = find(i)
            if groups[r] == nil { order.append(r) }
            groups[r, default: []].append(item)
        }
        var rows: [MailItem] = []
        var members: [String: [MailItem]] = [:]
        for r in order {
            var group = groups[r]!.sorted { $0.date > $1.date }
            // Samme e-post i flere mapper (Gmail) teller én gang
            var seen = Set<String>()
            group = group.filter { seen.insert($0.info.messageId?.description ?? $0.id).inserted }
            var top = group[0]
            // Ulest hvis noe i samtalen er ulest, festet hvis noe er festet
            top.isSeen = group.allSatisfy(\.isSeen)
            top.isFlagged = group.contains(where: \.isFlagged)
            rows.append(top)
            if group.count > 1 { members[top.id] = group }
        }
        return (rows.sorted { $0.date > $1.date }, members)
    }

    private static func threadIDs(_ item: MailItem) -> Set<String> {
        var ids = Set((item.info.references ?? []).map(\.description))
        if let id = item.info.messageId?.description { ids.insert(id) }
        if let id = item.info.inReplyTo?.description { ids.insert(id) }
        return ids
    }

    private static let replyPrefix = try! NSRegularExpression(pattern: "^\\s*((re|sv|svar|aw|vs|fw|fwd|wg)\\s*(\\[\\d+\\])?\\s*:\\s*)+", options: .caseInsensitive)

    static func isForward(_ subject: String) -> Bool {
        let s = subject.trimmingCharacters(in: .whitespaces).lowercased()
        return ["vs:", "fw:", "fwd:", "wg:", "videresend:"].contains { s.hasPrefix($0) }
    }

    static func isReply(_ subject: String) -> Bool {
        replyPrefix.firstMatch(in: subject, range: NSRange(subject.startIndex..., in: subject)) != nil
    }

    static func threadSubject(_ subject: String) -> String {
        let range = NSRange(subject.startIndex..., in: subject)
        return replyPrefix.stringByReplacingMatches(in: subject, range: range, withTemplate: "")
            .trimmingCharacters(in: .whitespaces).lowercased()
    }

    // MARK: Utsett

    func snooze(_ item: MailItem, until date: Date) {
        snoozed[item.id] = date
        saveSnoozed()
        NotificationManager.shared.scheduleSnoozeReturn(item, at: date)
    }

    func unsnooze(_ item: MailItem) {
        snoozed[item.id] = nil
        saveSnoozed()
        NotificationManager.shared.cancelSnoozeReturn(item)
    }

    func snoozeDate(for item: MailItem) -> Date? {
        guard let d = snoozed[item.id], d > Date() else { return nil }
        return d
    }

    /// Fjerner utløpte utsettelser (kalles ved oppdatering)
    private func wakeSnoozed() {
        let now = Date()
        let before = snoozed.count
        snoozed = snoozed.filter { $0.value > now }
        if snoozed.count != before { saveSnoozed() }
    }

    private static let snoozeKey = "brev.snoozed"

    private static func loadSnoozed() -> [String: Date] {
        guard let data = UserDefaults.standard.data(forKey: snoozeKey),
              let map = try? JSONDecoder().decode([String: Date].self, from: data) else { return [:] }
        return map
    }

    private func saveSnoozed() {
        if let data = try? JSONEncoder().encode(snoozed) { UserDefaults.standard.set(data, forKey: Self.snoozeKey) }
    }

    // MARK: Tjenester

    /// Gmail-tråd per e-post i innboksen (nøkkel: MailItem.id), til koblingen mot gjøremål
    private(set) var gmailThreads: [String: String] = [:]

    func loadGmailThreads(for items: [MailItem]) async -> [String: String] {
        let byAccount = Dictionary(grouping: items.filter { $0.folder == "INBOX" && gmailThreads[$0.id] == nil },
                                   by: \.accountID)
        for (accountID, list) in byAccount {
            guard let account = accounts.account(accountID) else { continue }
            if let found = try? await service(for: account).gmailThreadIDs(uids: list.prefix(80).map(\.uid)) {
                for item in list { if let thr = found[item.uid] { gmailThreads[item.id] = thr } }
            }
        }
        return gmailThreads
    }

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

    /// Pauser en konto: kobler fra og fjerner e-posten fra appen (ingenting slettes på serveren)
    func pause(_ accountID: UUID) {
        items.removeAll { $0.accountID == accountID }
        for folder in folderItems.keys { folderItems[folder]?.removeAll { $0.accountID == accountID } }
        bodies = bodies.filter { !$0.key.hasPrefix(accountID.uuidString) }
        accountErrors[accountID] = nil
        if accountFilter == accountID { accountFilter = nil }
        if let old = services.removeValue(forKey: accountID) { Task { await old.disconnect() } }
    }

    /// Skjuler innboksen til en konto (e-posten fjernes fra lista, Sendt/Kladd beholdes)
    /// (Fra 2.12.2026 skjules bare dubletter, så lista hentes på nytt i stedet for å tømmes)
    func hideInbox(_ accountID: UUID) {
        Task { await refresh() }
    }

    // MARK: Sende med angre

    struct PendingSend: Identifiable {
        let id = UUID()
        let entryID: UUID
        let context: ComposeContext
        let deadline: Date
    }

    /// E-post som venter på å bli sendt (angre-boblen nederst)
    @Published private(set) var pendingSend: PendingSend?
    /// Skrivevindu som skal åpnes igjen (etter «Angre» eller feil ved sending)
    @Published var reopenCompose: ComposeContext?

    /// Legger e-posten i utboksen på telefonen med en gang (med «send etter» = angrefristen), så den
    /// sendes selv om appen legges ned eller drepes i angre-fasen. Angre tar den ut igjen.
    func queueSend(_ email: Email, from accountID: UUID, context: ComposeContext, at sendAt: Date? = nil) {
        if let earlier = pendingSend {
            pendingSend = nil
            sendNow(earlier.entryID)
        }
        let delay = settings.undoSendSeconds
        var entry = OutboxEntry(email, accountID: accountID, draft: context.draft)
        if let ref = context.serverDraft {
            entry.draftUID = ref.uid
            entry.draftFolder = ref.folder
        }
        entry.completesTaskID = context.completeTaskID
        // Påminn meg hvis ingen svarer (Tor 2.12.2026)
        if let due = context.followUp, let mid = entry.messageID {
            let first = entry.recipients.first
            OppfolgingStore.shared.add(Oppfolging(messageID: mid, accountID: accountID, subject: entry.subject,
                                                  to: first.map { NameBook.display($0) } ?? "mottakeren",
                                                  toAddress: first?.address ?? "", due: due))
        }
        // Send og arkiver: samtalen du svarte på, går ut av innboksen (Tor 2.12.2026)
        if context.archiveAfterSend, let original = context.replyItem {
            let samtale = Self.collapseThreads(items).members.values.first { $0.contains { $0.id == original.id } } ?? [original]
            Task { for i in samtale where i.folder == "INBOX" { await archive(i) } }
        }
        // Send senere: ligger i Utboks til tidspunktet, uten angreboble
        if let sendAt, sendAt > Date() {
            entry.sendAfter = sendAt
            entry.scheduled = true
            outbox.append(entry)
            OutboxEntry.saveAll(outbox)
            Task { await NotificationManager.shared.scheduleOutboxReminder(entry) }
            // Serveren sender på tidspunktet, også når telefonen sover. Går ikke opplastingen
            // (uten nett eller uten innlogging), sender telefonen selv som før.
            Task { await uploadScheduled(entry.id) }
            scheduledSendWakeup(entry)
            return
        }
        entry.sendAfter = delay > 0 ? Date().addingTimeInterval(Double(delay)) : nil
        outbox.append(entry)
        OutboxEntry.saveAll(outbox)
        Task { await NotificationManager.shared.scheduleOutboxReminder(entry) }
        guard delay > 0 else {
            Task { await send(entry.id) }
            return
        }
        let pending = PendingSend(entryID: entry.id, context: context, deadline: entry.sendAfter!)
        pendingSend = pending
        Task {
            try? await Task.sleep(for: .seconds(delay))
            guard pendingSend?.id == pending.id else { return }   // angret eller allerede sendt
            pendingSend = nil
            await send(entry.id)
        }
    }

    /// Mens Brev er åpent: send i det øyeblikket tidspunktet kommer
    private func scheduledSendWakeup(_ entry: OutboxEntry) {
        guard let at = entry.sendAfter else { return }
        Task {
            try? await Task.sleep(for: .seconds(max(0, at.timeIntervalSinceNow) + 0.5))
            if outbox.contains(where: { $0.id == entry.id }) { await flushOutbox() }
        }
    }

    /// Når appen starter: vekk de planlagte som ligger i utboksen
    func wakeScheduledSends() {
        for entry in outbox where entry.scheduled == true { scheduledSendWakeup(entry) }
    }

    func undoSend() {
        guard let pending = pendingSend else { return }
        pendingSend = nil
        removeFromOutbox(pending.entryID)
        reopenCompose = pending.context
    }

    /// Hopp over resten av angrefristen
    private func sendNow(_ id: UUID) {
        if let index = outbox.firstIndex(where: { $0.id == id }) {
            outbox[index].sendAfter = nil
            OutboxEntry.saveAll(outbox)
        }
        Task { await send(id) }
    }

    #if os(iOS)
    /// Når appen legges ned: be iOS om litt tid, vent ut angrefristen og send (og utfør køen)
    func finishBeforeSuspend() {
        guard !outbox.isEmpty || !pendingActions.isEmpty else { return }
        var task: UIBackgroundTaskIdentifier = .invalid
        task = UIApplication.shared.beginBackgroundTask(withName: "Send e-post") {
            UIApplication.shared.endBackgroundTask(task)
        }
        Task {
            let last = (outbox.compactMap(\.sendAfter) + pendingActions.compactMap(\.notBefore)).max() ?? Date()
            let wait = min(25, max(0, last.timeIntervalSinceNow + 0.3))
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            if let pending = pendingSend, pending.deadline <= Date() { pendingSend = nil }
            await flushOutbox()
            UIApplication.shared.endBackgroundTask(task)
        }
    }
    #endif

    // MARK: Utboks

    /// E-post som venter på å bli sendt (uten nett eller etter feil)
    @Published private(set) var outbox: [OutboxEntry] = OutboxEntry.loadAll()
    private var sending: Set<UUID> = []
    private var retryScheduled = false
    private var pathMonitor: NWPathMonitor?

    /// Sender alt som er klart i utboksen og utfører ventende arkiver/slett/flytt
    /// (når nettet kommer tilbake, appen åpnes, hvert minutt, eller i bakgrunnen)
    func flushOutbox() async {
        await flushActions()
        await flushLocalDrafts()
        // Planlagte: last opp dem som ikke kom opp, og hent status for dem serveren har
        for entry in outbox where entry.scheduled == true && entry.serverID == nil && !entry.isReady {
            await uploadScheduled(entry.id)
        }
        await syncScheduled()
        for entry in outbox where entry.isReady && entry.id != pendingSend?.entryID && entry.serverID == nil && entry.holdt != true {
            await send(entry.id)
        }
    }

    // MARK: Send senere fra serveren (Tor 2.12.2026)

    /// Legger e-posten i brev_planlagt; brev-push sender den når tidspunktet kommer
    private func uploadScheduled(_ id: UUID) async {
        guard let entry = outbox.first(where: { $0.id == id }), entry.serverID == nil,
              let at = entry.sendAfter, let account = accounts.account(entry.accountID) else { return }
        let email = entry.email
        let envelope = (entry.recipients + entry.cc + entry.bcc).map(\.address)
        do {
            let serverID = try await PlanlagtAPI.lastOpp(
                konto: account.id, sendAt: at, smtpHost: account.smtpHost, smtpPort: account.smtpPort,
                fra: entry.sender.address, mottakere: envelope, raw: email.constructContent(),
                messageID: entry.messageID, emne: entry.subject, lagreSendt: !account.serverSavesSent)
            if let i = outbox.firstIndex(where: { $0.id == id }) {
                outbox[i].serverID = serverID
                outbox[i].lastError = nil
                OutboxEntry.saveAll(outbox)
            }
            // Serveren sender og varsler selv («Sendt»): ingen «ikke sendt»-påminnelse fra telefonen
            NotificationManager.shared.cancelOutboxReminder(id)
        } catch {
            // Telefonen sender selv når tidspunktet kommer
        }
    }

    /// Henter status for planlagte på serveren: sendt → ut av Utboks, feil → vises i rødt
    func syncScheduled() async {
        let ids = outbox.compactMap(\.serverID)
        guard !ids.isEmpty, let statuses = try? await PlanlagtAPI.status(ids) else { return }
        for s in statuses {
            guard let entry = outbox.first(where: { $0.serverID == s.id }) else { continue }
            switch s.status {
            case "sendt":
                markDelivered(entry.id)
                removeFromOutbox(entry.id, cancelServer: false)
                if let uid = entry.draftUID, let folder = entry.draftFolder, let svc = service(entry.accountID) {
                    try? await svc.deleteDraft(uid, in: folder)
                }
                folderItems[.sent] = nil
            case "feil":
                if let i = outbox.firstIndex(where: { $0.id == entry.id }) {
                    outbox[i].lastError = s.feil ?? "Serveren fikk ikke sendt e-posten"
                    OutboxEntry.saveAll(outbox)
                }
            default:
                if let i = outbox.firstIndex(where: { $0.id == entry.id }), outbox[i].lastError != nil, s.status == "venter" {
                    outbox[i].lastError = s.feil   // prøver igjen; vis siste feil
                    OutboxEntry.saveAll(outbox)
                }
            }
        }
    }

    /// Tar e-posten tilbake fra serveren før telefonen gjør noe med den. false = allerede sendt (eller sendes nå)
    private func reclaimFromServer(_ id: UUID) async -> Bool {
        guard let serverID = outbox.first(where: { $0.id == id })?.serverID else { return true }
        guard let ok = try? await PlanlagtAPI.avbryt(serverID) else {
            actionError = "Fikk ikke kontakt med serveren. Prøv igjen når du har nett."
            return false
        }
        if !ok {
            await syncScheduled()
            actionError = "E-posten er allerede sendt (eller sendes akkurat nå)."
            return false
        }
        if let i = outbox.firstIndex(where: { $0.id == id }) {
            outbox[i].serverID = nil
            OutboxEntry.saveAll(outbox)
        }
        return true
    }

    /// «Send nå» i Utboks: hopp over angrefristen og ventetiden og prøv med en gang
    func retryOutbox(_ id: UUID) {
        if pendingSend?.entryID == id { pendingSend = nil }
        Task {
            guard await reclaimFromServer(id) else { return }
            if let index = outbox.firstIndex(where: { $0.id == id }) {
                outbox[index].lastError = nil
                outbox[index].holdt = nil
                outbox[index].scheduled = nil
                OutboxEntry.saveAll(outbox)
            }
            sendNow(id)
        }
    }

    /// «Rediger» i Utboks: ta e-posten ut av utboksen og åpne den i skrivevinduet igjen
    func editOutbox(_ id: UUID) {
        Task {
            guard await reclaimFromServer(id) else { return }
            openOutboxForEditing(id)
        }
    }

    private func openOutboxForEditing(_ id: UUID) {
        guard let entry = outbox.first(where: { $0.id == id }), entry.delivered != true else { return }
        if pendingSend?.entryID == id { pendingSend = nil }
        var c = ComposeContext(accountID: entry.accountID)
        c.to = entry.recipients.map(\.address).joined(separator: ", ")
        c.cc = entry.cc.map(\.address).joined(separator: ", ")
        c.bcc = entry.bcc.map(\.address).joined(separator: ", ")
        c.subject = entry.subject
        c.body = entry.textBody
        c.attachments = entry.email.attachments ?? []
        c.insertedSignature = ""
        c.accountResolved = true
        if let reply = entry.headers?["In-Reply-To"] { c.inReplyTo = MessageID(reply) }
        c.references = (entry.headers?["References"] ?? "").split(separator: " ").compactMap { MessageID(String($0)) }
        c.completeTaskID = entry.completesTaskID
        // Kladden på serveren følger med: slettes når du sender eller sletter, byttes når du lagrer
        if let uid = entry.draftUID, let folder = entry.draftFolder {
            c.draftRef = DraftRef(accountID: entry.accountID, uid: uid, folder: folder)
        }
        removeFromOutbox(id)
        reopenCompose = c
    }

    /// Det som er sendt i denne økten (til samtalevisningen)
    @Published private(set) var recentlySent: [OutboxEntry] = []

    /// Dine svar i en samtale som er på vei ut eller nettopp sendt, og som ikke ligger i samtalen ennå
    func outgoing(inThreadWith ids: Set<String>, except present: Set<String>) -> [OutboxEntry] {
        guard !ids.isEmpty else { return [] }
        return (outbox + recentlySent).filter { e in
            if let mid = e.messageID, present.contains(mid) { return false }
            let refs = ((e.headers?["References"] ?? "") + " " + (e.headers?["In-Reply-To"] ?? ""))
                .split(separator: " ").map(String.init)
            return refs.contains { ids.contains($0) }
        }
        .sorted { $0.created < $1.created }
    }

    func removeFromOutbox(_ id: UUID, cancelServer: Bool = true) {
        // Planlagt på serveren: ta den bort der også (den sendes ikke)
        if cancelServer, let serverID = outbox.first(where: { $0.id == id })?.serverID {
            Task { _ = try? await PlanlagtAPI.avbryt(serverID) }
        }
        outbox.first(where: { $0.id == id })?.removeFiles()
        outbox.removeAll { $0.id == id }
        OutboxEntry.saveAll(outbox)
        NotificationManager.shared.cancelOutboxReminder(id)
    }

    private func send(_ id: UUID) async {
        guard !sending.contains(id), let entry = outbox.first(where: { $0.id == id }),
              let account = accounts.account(entry.accountID) else { return }
        sending.insert(entry.id)
        defer { sending.remove(entry.id) }
        let svc = service(for: account)
        let email = entry.email
        // Ugyldig adresse: ikke prøv i det hele tatt, si fra med en gang hva som er galt (Tor 2.12.2026)
        if entry.delivered != true,
           let feil = AdresseSjekk.ugyldige((entry.recipients + entry.cc + entry.bcc).map(\.address)).first {
            stoppSending(entry.id, grunn: AdresseSjekk.forklaring(feil))
            return
        }
        do {
            if entry.delivered != true {
                // Har et tidligere forsøk kommet fram selv om svaret fra serveren forsvant (dårlig dekning)?
                // Gmail legger alt som sendes i Sendt, så der kan vi sjekke Message-ID-en og unngå å sende to ganger.
                // Andre servere (sparhell) får en usynlig kopi til deg selv: finnes den i en innboks, kom e-posten fram.
                let kopi = EgenKopi.skalHa(email, account: account, egne: accounts.accounts)
                var already = false
                if entry.attempts > 0, let mid = entry.messageID {
                    if account.serverSavesSent {
                        already = (try? await svc.sentContains(messageID: mid)) == true
                    } else if kopi {
                        already = await finnesIInnboks(mid)
                    }
                }
                if !already {
                    if kopi, let mid = entry.messageID {
                        EgenKopi.legg(mid)   // før sendingen, så kopien ryddes bort selv om svaret fra serveren forsvinner
                        try await svc.deliver(EgenKopi.medKopi(email, account: account))
                    } else {
                        try await svc.deliver(email)
                    }
                }
                markDelivered(entry.id)
                playSentSound(entry)
            }
            if !account.serverSavesSent {
                // Kopien i Sendt prøves på nytt fra utboksen til den er lagret (e-posten er allerede sendt)
                try await svc.saveSentCopy(email)
            }
            // Svaret står i samtalen med en gang, også før Sendt er hentet på nytt (som Spark, Tor 2.12.2026)
            var done = entry
            done.delivered = true
            recentlySent.append(done)
            if recentlySent.count > 30 { recentlySent.removeFirst(recentlySent.count - 30) }
            removeFromOutbox(entry.id)
            if let uid = entry.draftUID, let folder = entry.draftFolder, let svc = service(entry.accountID) {
                try? await svc.deleteDraft(uid, in: folder)
            }
            folderItems[.sent] = nil   // hentes på nytt neste gang Sendt åpnes
        } catch {
            let grunn = SendeFeil.forklar(Self.describe(error))
            // Avvist av serveren (f.eks. ukjent mottaker): å prøve igjen hjelper ikke – stopp og si fra nå
            if entry.delivered != true, SendeFeil.varig(Self.describe(error)) {
                stoppSending(entry.id, grunn: grunn + ".")
                return
            }
            if let index = outbox.firstIndex(where: { $0.id == entry.id }) {
                outbox[index].attempts += 1
                outbox[index].lastError = grunn
                OutboxEntry.saveAll(outbox)
                // Påminnelsen om 15 minutter forteller hvorfor
                let oppdatert = outbox[index]
                Task { await NotificationManager.shared.scheduleOutboxReminder(oppdatert, reason: grunn) }
            }
            if Self.needsUser(error) {
                actionError = "E-posten ligger i utboksen og blir ikke sendt før dette er fikset: " + grunn
            }
            scheduleRetry()
        }
    }

    /// Retter en feil adresse i en e-post i utboksen og sender den (knappen «Bruk … og send», Tor 2.12.2026)
    func rettAdresse(_ id: UUID, feil: String, riktig: String) {
        guard let i = outbox.firstIndex(where: { $0.id == id }) else { return }
        let bytt = { (liste: [EmailAddress]) in
            liste.map { $0.address == feil ? EmailAddress(name: $0.name, address: riktig) : $0 }
        }
        outbox[i].recipients = bytt(outbox[i].recipients)
        outbox[i].cc = bytt(outbox[i].cc)
        outbox[i].bcc = bytt(outbox[i].bcc)
        OutboxEntry.saveAll(outbox)
        retryOutbox(id)
    }

    /// E-posten kan ikke sendes slik den er: stopp nye forsøk, vis grunnen i Utboks og varsle med en gang
    private func stoppSending(_ id: UUID, grunn: String) {
        guard let index = outbox.firstIndex(where: { $0.id == id }) else { return }
        outbox[index].attempts += 1
        outbox[index].lastError = grunn
        outbox[index].holdt = true
        OutboxEntry.saveAll(outbox)
        let entry = outbox[index]
        actionError = "«\(entry.subject.isEmpty ? "(uten emne)" : entry.subject)» ble ikke sendt: \(grunn) Rett den i Utboks."
        Task { await NotificationManager.shared.notifyOutboxStopped(entry, reason: grunn) }
    }

    /// «Sendt»-lyden fra Mail når e-posten faktisk er levert (systemlyder følger lydbryteren).
    /// Ikke for e-post en regel videresender i bakgrunnen.
    private func playSentSound(_ entry: OutboxEntry) {
        #if os(iOS)
        guard entry.headers?["X-Brev-Regel"] == nil else { return }
        AudioServicesPlaySystemSound(1001)
        #endif
    }

    // MARK: Gmails spamfilter for skjult innboks (Tor 3.12.2026)

    /// Message-ID-er Google har lagt i Søppelpost (spam). Huskes resten av økten.
    private var kjentGmailSpam: Set<String> = []

    /// Hvilke av disse e-postene ligger i Søppelpost hos en Gmail-konto som vises i Brev?
    /// Sjekker bare Message-ID mot Gmails spam-mappe – aldri avsender, emne eller innhold.
    private func gmailSpam(blant kandidater: [MailItem]) async -> Set<String> {
        let mids = Array(Set(kandidater.compactMap { $0.info.messageId?.description }.filter { !$0.isEmpty }))
        guard !mids.isEmpty else { return [] }
        var spam = kjentGmailSpam.intersection(mids)
        let ukjente = mids.filter { !spam.contains($0) }
        guard !ukjente.isEmpty else { return spam }
        let gmailKontoer = accounts.active.filter { Self.isGmail($0) && !$0.inboxHidden }
        for konto in gmailKontoer {
            let svc = service(for: konto)
            guard let mappe = try? await svc.folderName(.junk),
                  let funnet = try? await svc.messageIDs(present: ukjente, in: mappe) else { continue }
            spam.formUnion(funnet)
        }
        kjentGmailSpam.formUnion(spam)
        return spam
    }

    // MARK: Samme e-post i flere kontoer (Tor 1.12.2026)
    // tor@sparhell.no videresender til Gmail, så samme e-post ligger i begge innboksene. Arkiverer eller
    // sletter du den i Brev, arkiveres kopien i de andre kontoene også, så innboksen hos sparhell ikke
    // flommer over når du bruker andre e-postprogrammer.

    private func mirrorRemoval(_ messageID: String?, from accountID: UUID) {
        guard settings.mirrorArchive, let mid = messageID, !mid.isEmpty else { return }
        let others = accounts.active.filter { $0.id != accountID }
        guard !others.isEmpty else { return }
        Task {
            for account in others {
                let svc = service(for: account)
                guard let uids = try? await svc.inboxUIDs(messageIDs: [mid]), !uids.isEmpty else { continue }
                try? await svc.archive(uids: uids)
                items.removeAll { $0.accountID == account.id && $0.folder == "INBOX" && uids.contains($0.uid) }
            }
        }
    }

    static func isGmail(_ account: Account) -> Bool {
        account.kind == .gmail || account.imapHost.lowercased().contains("gmail")
    }

    @Published private(set) var mirrorStatus: String?
    @Published private(set) var mirrorRunning = false
    private static let mirrorDoneKey = "brev.speilarkiv.ferdig"

    /// Én gang: rydd innboksen hos kontoene som videresender (sparhell) for e-post du allerede har
    /// arkivert eller slettet i Gmail. E-post som ikke finnes i Gmail i det hele tatt, røres ikke.
    func catchUpMirrorArchive(force: Bool = false) async {
        guard settings.mirrorArchive, !mirrorRunning else { return }
        guard force || !UserDefaults.standard.bool(forKey: Self.mirrorDoneKey) else { return }
        let gmails = accounts.active.filter(Self.isGmail)
        let sources = accounts.active.filter { !Self.isGmail($0) }
        guard !gmails.isEmpty, !sources.isEmpty else {
            mirrorStatus = "Fant ingen konto som videresender til Gmail."
            return
        }
        mirrorRunning = true
        defer { mirrorRunning = false }
        var total = 0
        do {
            for source in sources {
                mirrorStatus = "Leser innboksen til \(source.email) …"
                let srcItems = try await service(for: source).fetchInbox(limit: 3000)
                var remaining = srcItems
                for gmail in gmails {
                    let gs = service(for: gmail)
                    let mids = remaining.compactMap { $0.info.messageId?.description }
                    guard !mids.isEmpty else { break }
                    mirrorStatus = "Sjekker \(mids.count) e-poster mot innboksen i \(gmail.email) …"
                    let inInbox = try await gs.messageIDs(present: mids, in: "INBOX")
                    let candidates = mids.filter { !inInbox.contains($0) }
                    mirrorStatus = "Sjekker \(candidates.count) e-poster mot arkivet i \(gmail.email) …"
                    let archiveName = (try? await gs.folderName(.archive)) ?? "[Gmail]/All Mail"
                    var handled = try await gs.messageIDs(present: candidates, in: archiveName)
                    if let trashName = try? await gs.folderName(.trash) {
                        let left = candidates.filter { !handled.contains($0) }
                        handled.formUnion((try? await gs.messageIDs(present: left, in: trashName)) ?? [])
                    }
                    let done = remaining.filter { handled.contains($0.info.messageId?.description ?? "") }
                    if !done.isEmpty {
                        mirrorStatus = "Arkiverer \(done.count) e-poster hos \(source.email) …"
                        let uids = done.map(\.uid)
                        var start = 0
                        while start < uids.count {
                            try await service(for: source).archive(uids: Array(uids[start..<min(start + 200, uids.count)]))
                            start += 200
                        }
                        total += done.count
                        let ids = Set(done.map(\.id))
                        items.removeAll { ids.contains($0.id) }
                        remaining.removeAll { ids.contains($0.id) }
                    }
                }
            }
            UserDefaults.standard.set(true, forKey: Self.mirrorDoneKey)
            mirrorStatus = total == 0 ? "Ferdig. Ingenting å rydde." : "Ferdig: \(total) e-poster arkivert."
        } catch {
            mirrorStatus = "Stoppet: " + Self.describe(error) + ". Prøv igjen i Innstillinger."
        }
    }

    /// Ligger kopien til deg selv i en av innboksene (sparhell eller Gmail, som sparhell videresender til)?
    private func finnesIInnboks(_ mid: String) async -> Bool {
        for account in accounts.active {
            if let uids = try? await service(for: account).inboxUIDs(messageIDs: [mid]), !uids.isEmpty { return true }
        }
        return false
    }

    /// Flytter kopiene til deg selv til papirkurven i alle innboksene. Brev leter i tre dager etter sendingen.
    private var rydderKopier = false
    func ryddEgenKopi() async {
        let mids = Array(EgenKopi.ids)
        guard !mids.isEmpty, !rydderKopier else { return }
        rydderKopier = true
        defer { rydderKopier = false }
        for account in accounts.active {
            let svc = service(for: account)
            guard let uids = try? await svc.inboxUIDs(messageIDs: mids) else { continue }
            for uid in uids { try? await svc.trash(uid) }
        }
    }

    /// SMTP har tatt imot e-posten: aldri send den igjen, fjern «ikke sendt»-varselet og gi haptikk
    private func markDelivered(_ id: UUID) {
        guard let index = outbox.firstIndex(where: { $0.id == id }) else { return }
        outbox[index].delivered = true
        OutboxEntry.saveAll(outbox)
        NotificationManager.shared.cancelOutboxReminder(id)
        // Svaret er levert: huk av gjøremålet det svarte på (Tor 1.12.2026)
        if let taskID = outbox[index].completesTaskID {
            Task { @MainActor in
                if let done = try? await GjorelisteAPI.complete(taskID: taskID, done: true) {
                    NotificationCenter.default.post(name: .brevGjoremalFullfort, object: nil,
                                                    userInfo: ["id": done.id, "t": done.t])
                }
                await PoengStore.shared.oppdater(tving: true)
            }
        } else if outbox[index].erSvar {
            // Svar uten gjøremål: 10 poeng og én «ut» i dagsmålet (Tor 3.12.2026)
            let e = outbox[index]
            let til = e.recipients.first.map { $0.name ?? $0.address } ?? ""
            Task { await PoengStore.shared.svar(messageID: e.messageID, tekst: "Svarte \(til): \(e.subject)") }
        }
        #if os(iOS)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        #endif
    }

    /// Nytt forsøk om ett minutt, og med en gang nettet kommer tilbake
    private func scheduleRetry() {
        startNetworkWatch()
        guard !retryScheduled else { return }
        retryScheduled = true
        Task {
            try? await Task.sleep(for: .seconds(60))
            retryScheduled = false
            if !outbox.isEmpty || !pendingActions.isEmpty { await flushOutbox() }
        }
    }

    func startNetworkWatch() {
        guard pathMonitor == nil else { return }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            guard path.status == .satisfied else { return }
            Task { @MainActor in
                guard let self, !self.outbox.isEmpty || !self.pendingActions.isEmpty else { return }
                await self.flushOutbox()
            }
        }
        monitor.start(queue: DispatchQueue(label: "brev.nett"))
        pathMonitor = monitor
    }

    // MARK: Kladd

    func saveDraft(_ email: Email, from accountID: UUID, replacing old: DraftRef?, localKey: UUID? = nil) async {
        guard let account = accounts.account(accountID) else { return }
        do {
            try await service(for: account).saveDraft(email)
            if let localKey { LocalDrafts.remove(localKey) }
            if let old { await deleteDraft(old) }
            folderItems[.drafts] = nil
            if scope == .folder(.drafts) { await loadFolder(.drafts) }
        } catch {
            if let localKey, !Self.needsUser(error) {
                // Uten nett: kladden ligger trygt på telefonen og lagres i Kladd når nettet er tilbake
                LocalDrafts.markForServer(localKey)
                scheduleRetry()
            } else {
                actionError = "Kladden ble ikke lagret: " + Self.describe(error)
            }
        }
    }

    /// Kladder som ble lagret uten nett, lagres i Kladd på serveren
    private func flushLocalDrafts() async {
        for d in LocalDrafts.all() where d.saveToServer == true {
            guard let accountID = d.accountID ?? accounts.active.first?.id, let account = accounts.account(accountID) else { continue }
            do {
                try await service(for: account).saveDraft(d.email(from: account))
                LocalDrafts.remove(d.id)
                if let old = d.draft { await deleteDraft(old) }
                folderItems[.drafts] = nil
            } catch { break }
        }
    }

    func deleteDraft(_ item: MailItem) async {
        await deleteDraft(DraftRef(accountID: item.accountID, uid: item.uid, folder: item.folder))
    }

    func deleteDraft(_ ref: DraftRef) async {
        guard let svc = service(ref.accountID) else { return }
        try? await svc.deleteDraft(ref.uid, in: ref.folder)
        folderItems[.drafts]?.removeAll { $0.accountID == ref.accountID && $0.uid == ref.uid && $0.folder == ref.folder }
    }

    // MARK: Hente

    func refresh() async {
        if case .folder(let folder) = scope {
            await loadFolder(folder)
            return
        }
        wakeSnoozed()
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        // Søkeindeksen for siste måned holdes fersk i bakgrunnen
        Task { await updateSearchIndex() }

        var fetched: [MailItem] = []
        var failed: Set<UUID> = []
        // Alle kontoer hentes, også de med «skjult» innboks (Tor 2.12.2026: fakturaer i tor@sparhell.no
        // ble aldri vist fordi innboksen var skjult og videresendingen til Gmail ikke kom fram).
        // Fra en skjult innboks vises det som ikke allerede ligger i en annen innboks.
        let list = accounts.active.map { ($0.id, service(for: $0)) }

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
                    failureCounts[id] = 0
                case .failure(let error):
                    failed.insert(id)
                    noteFailure(id, error)
                }
            }
        }

        // Skjult innboks = bare dubletter skjules: det som ikke finnes i en annen innboks, vises alltid
        let skjulte = Set(accounts.active.filter(\.inboxHidden).map(\.id))
        if !skjulte.isEmpty {
            let kjente = Set(fetched.filter { !skjulte.contains($0.accountID) }.compactMap { $0.info.messageId?.description })
            fetched = fetched.filter { m in
                guard skjulte.contains(m.accountID) else { return true }
                guard let mid = m.info.messageId?.description else { return true }
                return !kjente.contains(mid)
            }
            // Det som bare ligger i den skjulte innboksen: har Google lagt nøyaktig samme e-post i
            // Søppelpost i Gmail, er den spam i Brev også (Tor 3.12.2026). Den skjules da fra innboksen,
            // og Gmail-kopien ligger i Søppelpost i Brev. Bare treff på samme Message-ID i Gmails
            // spam-mappe teller; uten Message-ID, uten treff eller hvis sjekken feiler, vises den som før.
            let spam = await gmailSpam(blant: fetched.filter { skjulte.contains($0.accountID) })
            if !spam.isEmpty {
                fetched.removeAll { m in
                    skjulte.contains(m.accountID) && spam.contains(m.info.messageId?.description ?? "")
                }
            }
        }
        // Behold det vi allerede har for kontoer som feilet, og gjenbruk forhåndsvisninger
        let shown = Set(accounts.active.map(\.id))
        let kept = items.filter { failed.contains($0.accountID) && shown.contains($0.accountID) }
        let previews = Dictionary(items.compactMap { i in i.preview.flatMap { $0.isEmpty ? nil : (i.id, $0) } }, uniquingKeysWith: { a, _ in a })
        let queued = queuedItemIDs
        let kopier = EgenKopi.ids
        // Det en regel skal arkivere, slette eller flytte, vises aldri i innboksen – heller ikke et øyeblikk
        // før regelen er kjørt (Tor 1.12.2026)
        let ruleTaken = ruleRemovals(fetched)
        hiddenByRule.formUnion(ruleTaken)
        items = (fetched.map { var i = $0; i.preview = previews[i.id] ?? PreviewDisk.get(i); return i } + kept.filter { $0.folder == "INBOX" })
            .filter { !queued.contains($0.id) && !kopier.contains($0.info.messageId?.description ?? "") }
            .sorted { $0.date > $1.date }
        // Har noen svart på det du ba om påminnelse for? Da tas påminnelsen bort (Tor 2.12.2026)
        OppfolgingStore.shared.check(against: fetched)

        // Husk høyeste UID per konto, så bakgrunnssjekken bare varsler om e-post som kom etterpå
        for (id, list) in Dictionary(grouping: fetched, by: \.accountID) {
            if let maxUID = list.map(\.uid).max() { NotificationManager.setLastSeenUID(maxUID, for: id) }
        }
        await ryddEgenKopi()
        await applyRules()
        // Fikk regelen det ikke til (feil fra serveren, ikke bare uten nett), vises e-posten igjen
        let stuck = ruleTaken.filter { id in items.contains { $0.id == id } && !pendingActions.contains { $0.itemID == id } }
        hiddenByRule.subtract(stuck)
        hiddenByRule.subtract(ruleTaken.filter { id in !items.contains { $0.id == id } })   // ute av lista: rydd
        if failed.isEmpty { sjekkTomInnboks() }
        Task { await PoengStore.shared.oppdater() }
        await loadPreviews()
        await scanForEvents()
    }

    /// Tom innboks (alle kontoene, utsatt e-post teller ikke) gir +25 første gang hver dag (Tor 3.12.2026)
    func sjekkTomInnboks() {
        guard !accounts.active.isEmpty, !isLoading else { return }
        if items(in: .all).isEmpty {
            Task { await PoengStore.shared.tomInnboks() }
        } else {
            PoengStore.shared.ikkeTom()
        }
    }

    /// Henter innholdet til de øverste e-postene i bakgrunnen, for forhåndsvisning i lista.
    private func loadPreviews() async {
        PreviewDisk.remember(items)
        let targets = items.prefix(40).filter { $0.preview == nil }
        for item in targets {
            guard let message = try? await message(for: item) else { continue }
            setPreview(item, message)
        }
        await downloadForOffline()
    }

    /// Laster ned hele e-posten (med vedlegg) for alt i innboksen som ikke er lagret ennå,
    /// så alt kan leses og besvares uten nett senere.
    private var downloading = false
    private func downloadForOffline() async {
        guard !downloading else { return }
        downloading = true
        defer { downloading = false }
        let targets = items.prefix(150).filter { bodies[$0.id] == nil && !BodyDisk.has($0.id) }
        for item in targets {
            guard let svc = service(item.accountID),
                  let message = try? await svc.fetchMessage(item) else { continue }
            BodyDisk.save(message, id: item.id)
            await Self.storeImages(message, id: item.id)
            if item.preview == nil { setPreview(item, message) }
        }
        // Lagrede e-poster fra før 0.36 mangler bildene: hent dem for de nyeste
        for item in items.prefix(40) where BodyDisk.has(item.id) && !BodyDisk.hasInlinedHTML(item.id) {
            if let message = BodyDisk.load(item.id) { await Self.storeImages(message, id: item.id) }
        }
    }

    /// Bildene i HTML-en lastes ned og legges inn, så e-posten aldri vises uten bilder
    nonisolated static func storeImages(_ message: Message, id: String) async {
        guard let html = message.htmlBody, !BodyDisk.hasInlinedHTML(id) else { return }
        if let inlined = await ImageInliner.inline(html) {
            BodyDisk.saveInlinedHTML(inlined, id: id)
        } else {
            BodyDisk.saveInlinedHTML(html, id: id)   // ingen bilder fra nettet: lagre som den er
        }
    }

    /// Trykk på et varsel om en e-post som ikke er i lista ennå: hent bare den ene e-posten, så den åpnes
    /// med en gang, i stedet for å vente på at alle innboksene er hentet på nytt (Tor 3.12.2026: tok ~30 s).
    @discardableResult
    func hentEnkelt(itemID: String) async -> MailItem? {
        if let funnet = item(itemID) { return funnet }
        guard let skille = itemID.lastIndex(of: "-"),
              let uid = UInt32(itemID[itemID.index(after: skille)...]),
              let kontoID = UUID(uuidString: String(itemID[..<skille])),
              let account = accounts.account(kontoID),
              let hentet = try? await service(for: account).fetchInboxItem(uid: uid) else { return nil }
        if let funnet = item(itemID) { return funnet }   // kom inn med en vanlig oppdatering i mellomtiden
        items.insert(hentet, at: items.firstIndex(where: { $0.date < hentet.date }) ?? items.endIndex)
        return hentet
    }

    /// Trykk på et varsel: finn akkurat den e-posten, også når appen nettopp våknet og forbindelsene er nede
    /// (Tor 4.12.2026: en tidligere e-post ble vist i stedet). Prøver noen ganger, så vanlig oppdatering,
    /// og til slutt samme Message-ID. Gir aldri en annen e-post enn den i varselet.
    func finnFraVarsel(itemID: String, messageID: String?) async -> MailItem? {
        func lokal() -> MailItem? {
            if let funnet = item(itemID) { return funnet }
            guard let mid = messageID?.trimmingCharacters(in: CharacterSet(charactersIn: "<> ")), !mid.isEmpty else { return nil }
            return items.first { ($0.info.messageId?.description ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "<> ")) == mid }
        }
        // Hentet da varselet kom (Brev kan ha vært avsluttet siden): åpnes uten å vente på nettet
        if lokal() == nil, let lagret = VarselDisk.hent(itemID) {
            items.insert(lagret, at: items.firstIndex(where: { $0.date < lagret.date }) ?? items.endIndex)
        }
        for forsøk in 0..<3 {
            if let funnet = lokal() { return funnet }
            if let hentet = await hentEnkelt(itemID: itemID) { return hentet }
            if forsøk < 2 { try? await Task.sleep(for: .milliseconds(700)) }
        }
        // Vent på en oppdatering som alt er i gang, og ta så én ny
        var venter = 0
        while isLoading, lokal() == nil, venter < 60 {
            try? await Task.sleep(for: .milliseconds(500))
            venter += 1
        }
        if let funnet = lokal() { return funnet }
        await refresh()
        return lokal()
    }

    /// Varsel om ny e-post: hent hele e-posten med bildene i bakgrunnen med en gang (Tor 1.12.2026)
    func prefetchFromPush(accountID: UUID, uid: UInt32) async {
        guard let account = accounts.account(accountID) else { return }
        let svc = service(for: account)
        guard let item = try? await svc.fetchInboxItem(uid: uid) else { return }
        // Klar til å åpnes med en gang du trykker på varselet: i lista nå, og på disk hvis iOS
        // avslutter Brev før du trykker (Tor 4.12.2026)
        VarselDisk.lagre(item)
        if self.item(item.id) == nil {
            items.insert(item, at: items.firstIndex(where: { $0.date < item.date }) ?? items.endIndex)
        }
        guard !BodyDisk.hasInlinedHTML(item.id) else { return }
        let message: Message
        if let stored = BodyDisk.load(item.id) {
            message = stored
        } else {
            guard let fetched = try? await svc.fetchMessage(item) else { return }
            BodyDisk.save(fetched, id: item.id)
            message = fetched
        }
        await Self.storeImages(message, id: item.id)
    }

    func message(for item: MailItem) async throws -> Message {
        if let cached = bodies[item.id] { return cached }
        // Lagret på telefonen – virker uten nett
        if let stored = BodyDisk.load(item.id) {
            bodies[item.id] = stored
            return stored
        }
        guard let svc = service(item.accountID) else { throw MailError.missingPassword }
        let message = try await svc.fetchMessage(item)
        bodies[item.id] = message
        BodyDisk.save(message, id: item.id)
        Task { await Self.storeImages(message, id: item.id) }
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
        do { try await service(item.accountID)?.setSeen(item.uid, seen, in: item.folder) }
        catch { update(item.id) { $0.isSeen = !seen }; actionError = Self.describe(error) }
    }

    func toggleFlag(_ item: MailItem) async {
        let flagged = !item.isFlagged
        update(item.id) { $0.isFlagged = flagged }
        do { try await service(item.accountID)?.setFlagged(item.uid, flagged, in: item.folder) }
        catch { update(item.id) { $0.isFlagged = !flagged }; actionError = Self.describe(error) }
    }

    func archive(_ item: MailItem, quiet: Bool = false) async {
        await remove(item, quiet: quiet, kind: .archive) { try await $0.archive(item.uid, in: item.folder) }
    }

    func trash(_ item: MailItem, quiet: Bool = false) async {
        dropFromIndex(item)
        await remove(item, quiet: quiet, kind: .trash) { try await $0.trash(item.uid, in: item.folder) }
    }

    func move(_ item: MailItem, to folder: String, quiet: Bool = false) async {
        await remove(item, quiet: quiet, kind: .move, target: folder) { try await $0.move(item.uid, to: folder, in: item.folder) }
    }

    /// Arkivert e-post tilbake til innboksen
    func moveToInbox(_ item: MailItem) async {
        await remove(item, quiet: false, undoable: false, kind: .move, target: "INBOX") {
            try await $0.unarchive(item.uid, in: item.folder)
        }
        await refresh()
    }

    /// Er e-posten i arkivet (ikke innboks, sendt, kladd eller papirkurv)?
    static func isArchived(_ item: MailItem) -> Bool {
        let f = item.folder.lowercased()
        guard f != "inbox" else { return false }
        return f.contains("archive") || f.contains("arkiv") || f.contains("all mail")
            || f.contains("alle e-poster") || f.contains("all e-post")
    }

    // MARK: Minimerte kladder

    /// Skrivevinduer som er lagt til side mens du finner noe i en annen e-post.
    /// Vises som egne knapper i søylen og åpnes igjen med ett trykk.
    @Published private(set) var minimizedDrafts: [ComposeContext] = []

    func minimize(_ context: ComposeContext) {
        minimizedDrafts.removeAll { $0.draftKey == context.draftKey }
        minimizedDrafts.append(context)
    }

    func restoreMinimized(_ id: UUID) -> ComposeContext? {
        guard let index = minimizedDrafts.firstIndex(where: { $0.id == id }) else { return nil }
        return minimizedDrafts.remove(at: index)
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
        // Invitasjoner har sitt eget kort med riktig dato – ikke gjett et forslag i tillegg (Tor 4.12.2026)
        if Invitation.finnes(i: message) {
            suggestions[item.id] = nil
            scanCache.found[item.id] = nil
            scanCache.none.append(item.id)
            scanCache.trim()
            scanCache.save()
            return
        }
        let text = message.textBody ?? message.htmlBody.map(HTMLText.plain) ?? ""
        let vedlegg = HendelseAI.vedleggTekst(message)
        var found = await EventDetector.detect(subject: item.subject, body: text,
                                               sender: item.senderName, received: item.date, vedlegg: vedlegg)
        // Står møtet alt i kalenderen? Da vises bare «Står i kalenderen: …» med OK, ikke «Legg til» (Tor 3.12.2026)
        if var f = found, f.iKalenderen == nil, let sjekk = EventDetector.finnesIKalender, let tittel = await sjekk(f) {
            f.iKalenderen = tittel
            found = f
        }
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
        await runRules(items.compactMap { item in rules.first { $0.applies(to: item) }.map { ($0, item) } })
    }

    /// ID-ene til e-post som første regel som passer, tar ut av innboksen
    private func ruleRemovals(_ list: [MailItem]) -> Set<String> {
        let rules = settings.rules.filter(\.enabled)
        guard !rules.isEmpty else { return [] }
        var out = Set<String>()
        for item in list {
            if let rule = rules.first(where: { $0.applies(to: item) }),
               rule.effectiveActions.contains(where: { $0.removesFromInbox }) {
                out.insert(item.id)
            }
        }
        return out
    }

    /// Kjører én regel på alt som passer nå (knappen «Kjør nå» i regeleditoren)
    func runNow(_ rule: MailRule) async -> Int {
        let hits = items.filter { rule.applies(to: $0) }
        if rule.effectiveActions.contains(where: \.removesFromInbox) { hiddenByRule.formUnion(hits.map(\.id)) }
        await runRules(hits.map { (rule, $0) })
        return hits.count
    }

    /// Kjører reglene på ny e-post som er hentet i bakgrunnen. Gir tilbake ID-ene til e-post som ikke skal varsles
    /// (alt en regel arkiverer, sletter, flytter eller merker som lest).
    func applyRulesInBackground(_ fresh: [MailItem]) async -> Set<String> {
        let rules = settings.rules.filter(\.enabled)
        var quiet = Set<String>()
        var hits: [(MailRule, MailItem)] = []
        for item in fresh {
            guard let rule = rules.first(where: { $0.applies(to: item) }) else { continue }
            if rule.silences { quiet.insert(item.id) }
            hits.append((rule, item))
        }
        await runRules(hits)
        return quiet
    }

    /// Kjører én regel på én e-post (fra «Lag regel» → «Bruk også på disse nå»)
    func runRule(_ rule: MailRule, on item: MailItem) async { await run(rule, on: item) }

    /// E-post en ny regel skal ta ut av innboksen: skjult med en gang mens serveren jobber (Tor 1.12.2026)
    @Published private(set) var hiddenByRule: Set<String> = []
    /// E-post regelen ikke fikk flyttet: vises igjen med rødt emne og denne teksten
    @Published private(set) var ruleFailures: [String: String] = [:]
    /// Feil fra serveren for e-post som en regel jobber med
    private var ruleErrors: [String: String] = [:]

    /// Ny regel brukt på e-post som ligger der nå. Det som skal ut av innboksen skjules med en gang
    /// og tas én og én i bakgrunnen. Feiler noe, kommer det tilbake etter et minutt med rødt emne.
    func applyNewRule(_ rule: MailRule, to hits: [MailItem]) {
        guard !hits.isEmpty else { return }
        let removes = rule.effectiveActions.contains { $0.removesFromInbox }
        let ids = hits.map(\.id)
        if removes {
            hiddenByRule.formUnion(ids)
            for id in ids { ruleFailures[id] = nil }
        }
        Task {
            let started = Date()
            await runRules(hits.map { (rule, $0) })
            guard removes else { return }
            // Gi serveren (og køen uten nett) inntil et minutt før vi sier fra
            let wait = 60 - Date().timeIntervalSince(started)
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            var failed: [String: String] = [:]
            for hit in hits {
                let stillHere = items.contains { $0.id == hit.id }
                    || folderItems.values.contains { $0.contains { $0.id == hit.id } }
                let queued = pendingActions.contains { $0.itemID == hit.id }
                guard stillHere || queued else { continue }
                if queued && !stillHere && hit.folder == "INBOX" {
                    // Ligger fortsatt i køen: vis den i lista igjen til køen får det til
                    items.append(hit)
                    items.sort { $0.date > $1.date }
                }
                let what = rule.effectiveActions.contains(.trash) ? "slettet"
                    : rule.effectiveActions.contains(.move) ? "flyttet" : "arkivert"
                failed[hit.id] = "Ble ikke \(what) av regelen «\(rule.name)»"
                    + (ruleErrors[hit.id].map { ": \($0)" } ?? (queued ? " – venter på nett, prøver igjen." : "."))
                ruleErrors[hit.id] = nil
            }
            hiddenByRule.subtract(ids)
            ruleFailures.merge(failed) { $1 }
        }
    }

    private func run(_ rule: MailRule, on item: MailItem) async { await runRules([(rule, item)]) }

    /// Kjører regler på mange e-poster samtidig (Tor 2.12.2026: én og én tok over et minutt for 30 e-poster).
    /// Alt som skal ut av innboksen tas ut av lista med en gang, og serveren får én kommando per konto,
    /// mappe og handling i stedet for én per e-post.
    private func runRules(_ hits: [(MailRule, MailItem)]) async {
        guard !hits.isEmpty else { return }
        // Det som skal ut, forsvinner fra lista før noe annet skjer
        var ut: [(kind: PendingAction.Kind, target: String?, item: MailItem)] = []
        for (rule, item) in hits {
            let a = rule.effectiveActions
            if a.contains(.trash) { ut.append((.trash, nil, item)) }
            else if a.contains(.move), !rule.folder.isEmpty { ut.append((.move, rule.folder, item)) }
            else if a.contains(.archive) { ut.append((.archive, nil, item)) }
        }
        hiddenByRule.formUnion(ut.map(\.item.id))

        // Lest, stjerne og videresending først (lest samlet per konto og mappe)
        var lest: [MailItem] = []
        for (rule, item) in hits {
            for action in rule.effectiveActions where !action.removesFromInbox {
                switch action {
                case .markRead: if !item.isSeen { lest.append(item) }
                case .flag: if !item.isFlagged { await toggleFlag(item) }
                case .forward: await forwardByRule(item, to: rule.forwardTo ?? "")
                default: break   // .silence: bare ingen varsel
                }
            }
        }
        for gruppe in Dictionary(grouping: lest, by: { "\($0.accountID)|\($0.folder)" }).values {
            guard let first = gruppe.first, let svc = service(first.accountID) else { continue }
            for i in gruppe { update(i.id) { $0.isSeen = true } }
            try? await svc.setSeen(uids: gruppe.map(\.uid), true, in: first.folder)
        }

        // Så alt som skal ut av innboksen: én kommando per konto, mappe og handling
        let grupper = Dictionary(grouping: ut) { "\($0.item.accountID)|\($0.item.folder)|\($0.kind)|\($0.target ?? "")" }
        for gruppe in grupper.values {
            guard let first = gruppe.first, let svc = service(first.item.accountID) else { continue }
            let liste = gruppe.map(\.item)
            let ider = Set(liste.map(\.id))
            let fjernet = items.filter { ider.contains($0.id) }
            items.removeAll { ider.contains($0.id) }
            for f in folderItems.keys { folderItems[f]?.removeAll { ider.contains($0.id) } }
            searchResults.removeAll { ider.contains($0.id) }
            let uids = liste.map(\.uid), mappe = first.item.folder
            do {
                switch first.kind {
                case .trash: try await svc.trash(uids: uids, in: mappe)
                case .move: try await svc.move(uids: uids, to: first.target ?? "INBOX", in: mappe)
                case .archive: try await svc.archive(uids: uids, in: mappe)
                }
                for item in liste {
                    if first.kind == .trash { dropFromIndex(item) }
                    mirrorRemoval(item.info.messageId?.description, from: item.accountID)
                    bodies[item.id] = nil
                    if snoozed[item.id] != nil { unsnooze(item) }
                }
            } catch where !Self.needsUser(error) {
                // Uten nett: borte fra lista nå, flyttes på serveren når nettet er tilbake
                for item in liste { enqueue(item, first.kind, target: first.target) }
            } catch {
                // Serveren sa nei: tilbake i lista (refresh viser dem igjen og sier fra)
                items.append(contentsOf: fjernet)
                items.sort { $0.date > $1.date }
                for item in liste { ruleErrors[item.id] = Self.describe(error) }
                hiddenByRule.subtract(ider)
            }
        }
    }

    /// Videresender én gang per e-post (husker hva som er sendt, så det ikke sendes på nytt)
    /// Fakturaer sendt til Fiken i denne økten (for å oppdatere visningen med en gang)
    @Published private(set) var fikenSent: Set<String> = []

    /// «Send til Fiken»: videresender e-posten med vedleggene til Fiken-adressen (Tor 1.12.2026)
    /// «Send til Fiken» uten Fiken-adresse: spør om adressen først, så sendes e-posten (Tor 2.12.2026)
    @Published var fikenAddressPrompt: MailItem?

    func sendToFiken(_ item: MailItem) async {
        let target = settings.fikenAddress.trimmingCharacters(in: .whitespaces)
        guard target.contains("@") else {
            fikenAddressPrompt = item
            return
        }
        guard let account = accounts.account(item.accountID) else {
            actionError = "Fant ikke kontoen e-posten ligger i."
            return
        }
        let sending = accounts.sendingAccount(for: account.id) ?? account
        do {
            let message = try await message(for: item)
            let context = ComposeContext.forward(item, message)
            let files = ComposeContext.forwardAttachments(message)
            guard !files.isEmpty else {
                actionError = "Fant ingen vedlegg å sende til Fiken."
                return
            }
            var email = Email(
                sender: EmailAddress(name: sending.displayName.isEmpty ? nil : sending.displayName, address: sending.email),
                recipients: [EmailAddress(address: target)],
                subject: context.subject,
                textBody: context.body,
                attachments: files
            )
            email.additionalHeaders = ["X-Brev-Fiken": "faktura"]
            var entry = OutboxEntry(email, accountID: sending.id, draft: nil)
            entry.sendAfter = nil
            outbox.append(entry)
            OutboxEntry.saveAll(outbox)
            await send(entry.id)
            // Merkes som sendt bare når serveren har tatt imot den (Tor 4.12.2026: ingen respons på knappen)
            if let left = outbox.first(where: { $0.id == entry.id }), left.delivered != true {
                actionError = "Fakturaen ligger i utboksen og er ikke sendt ennå"
                    + (left.lastError.map { ": \($0)" } ?? ". Den sendes når nettet er tilbake.")
                return
            }
            Fiken.markSent(item)
            fikenSent.insert(Fiken.key(item))
        } catch {
            actionError = "Fikk ikke hentet fakturaen: " + Self.describe(error)
        }
    }

    func dismissFiken(_ item: MailItem) {
        Fiken.dismiss(item)
        fikenSent.insert("ikke:" + Fiken.key(item))   // tegner visningen på nytt
    }

    private func forwardByRule(_ item: MailItem, to address: String) async {
        let target = address.trimmingCharacters(in: .whitespaces)
        guard target.contains("@") else { return }
        let key = "brev.regel.videresendt"
        var done = Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
        guard !done.contains(item.id), let account = accounts.account(item.accountID) else { return }
        let sending = accounts.sendingAccount(for: account.id) ?? account
        let message = try? await message(for: item)
        let context = ComposeContext.forward(item, message)
        var email = Email(
            sender: EmailAddress(name: sending.displayName.isEmpty ? nil : sending.displayName, address: sending.email),
            recipients: [EmailAddress(address: target)],
            subject: context.subject,
            textBody: context.body,
            attachments: context.attachments.isEmpty ? nil : context.attachments
        )
        email.additionalHeaders = ["X-Brev-Regel": "videresend"]
        var entry = OutboxEntry(email, accountID: sending.id, draft: nil)
        entry.sendAfter = nil
        outbox.append(entry)
        OutboxEntry.saveAll(outbox)
        done.insert(item.id)
        UserDefaults.standard.set(Array(done.suffix(2000)), forKey: key)
        await flushOutbox()
    }

    // MARK: Angre-boble etter arkiver/slett/flytt

    struct UndoBubble: Identifiable, Equatable {
        enum Place: Equatable { case inbox(Int), folder(SpecialFolder, Int), search }
        struct Entry: Equatable { let actionID: UUID; let item: MailItem; let place: Place }
        let id = UUID()
        var text: String
        var entries: [Entry]
        /// Poengene arkiveringen gir (vises i boblen)
        var poeng = 0
        let created = Date()
        static func == (a: UndoBubble, b: UndoBubble) -> Bool { a.id == b.id && a.entries.count == b.entries.count }
    }

    /// «Arkivert · Angre» nederst i ca. 5 sekunder
    @Published private(set) var undoBubble: UndoBubble?
    static let undoSeconds: Double = 5.5

    /// E-post som arkiveres/slettes fra leseren: raden glir synlig ut når du er tilbake i lista (Tor 1.12.2026)
    @Published var leaving: [String: SwipeAction] = [:]
    /// Tid til lista er fremme igjen etter «tilbake»
    static let leaveDelay: Double = 0.4
    /// Tid raden bruker på å gli ut
    static let leaveDuration: Double = 0.45

    /// Invitasjonen i e-posten som er åpen, til kalenderknappen i leseren
    @Published var shownInvitation: (itemID: String, invitation: Invitation)?

    private func removeWithUndo(_ item: MailItem, kind: PendingAction.Kind, target: String?) {
        var place: UndoBubble.Place?
        if let i = items.firstIndex(where: { $0.id == item.id }) {
            items.remove(at: i); place = .inbox(i)
        } else if let (folder, i) = folderItems.lazy.compactMap({ f, list in
            list.firstIndex(where: { $0.id == item.id }).map { (f, $0) } }).first {
            folderItems[folder]!.remove(at: i); place = .folder(folder, i)
        }
        if searchResults.contains(where: { $0.id == item.id }) {
            searchResults.removeAll { $0.id == item.id }
            if place == nil { place = .search }
        }
        guard let place, !pendingActions.contains(where: { $0.itemID == item.id }) else { return }
        var action = PendingAction(itemID: item.id, accountID: item.accountID, uid: item.uid,
                                   folder: item.folder, kind: kind, target: target)
        action.messageID = item.info.messageId?.description
        action.notBefore = Date().addingTimeInterval(Self.undoSeconds)
        pendingActions.append(action)
        PendingAction.saveAll(pendingActions)
        if snoozed[item.id] != nil { unsnooze(item) }

        // Arkivert fra innboksen: poengene vises med en gang, og lagres når angre-tiden er over (Tor 3.12.2026)
        let girPoeng = kind == .archive && item.folder == "INBOX"
        let poeng = girPoeng ? PoengStore.shared.forArkiv(item) : 0
        if girPoeng { PoengStore.shared.vis(poeng, lukket: PoengStore.shared.gjoremal(for: item) == nil ? 0 : 1) }
        let text: String
        switch kind {
        case .archive: text = "Arkivert"
        case .trash: text = "Slettet"
        case .move: text = "Flyttet til \((target ?? "").split(separator: "/").last.map(String.init) ?? "mappe")"
        }
        let entry = UndoBubble.Entry(actionID: action.id, item: item, place: place)
        // Flere på rad (f.eks. en hel samtale) samles i én boble
        if var bubble = undoBubble, Date().timeIntervalSince(bubble.created) < 1 {
            bubble.entries.append(entry)
            bubble.poeng += poeng
            bubble.text = (bubble.entries.count > 1 ? "\(text) (\(bubble.entries.count))" : text)
                + (bubble.poeng > 0 ? " · +\(bubble.poeng)" : "")
            undoBubble = bubble
        } else {
            var ny = UndoBubble(text: text + (poeng > 0 ? " · +\(poeng)" : ""), entries: [entry])
            ny.poeng = poeng
            undoBubble = ny
        }
        let bubbleID = undoBubble?.id
        let actionID = action.id
        Task {
            try? await Task.sleep(for: .seconds(Self.undoSeconds + 0.1))
            if undoBubble?.id == bubbleID { undoBubble = nil }
            // Ikke angret: gjøremålet hukes av eller poengene lagres
            let angret = !pendingActions.contains { $0.id == actionID }
            if girPoeng && !angret { Task { await PoengStore.shared.arkivert(item) } }
            await flushActions()
            sjekkTomInnboks()
        }
    }

    /// Angre: ta handlingene ut av køen og legg e-postene tilbake der de var
    func undoRemoval() {
        guard let bubble = undoBubble else { return }
        undoBubble = nil
        let ids = Set(bubble.entries.map(\.actionID))
        // Poengene som ble vist, tas bort igjen
        for e in bubble.entries where e.item.folder == "INBOX"
            && pendingActions.contains(where: { $0.id == e.actionID && $0.kind == .archive }) {
            PoengStore.shared.angreVist(e.item)
        }
        pendingActions.removeAll { ids.contains($0.id) }
        PendingAction.saveAll(pendingActions)
        for entry in bubble.entries.reversed() {
            switch entry.place {
            case .inbox(let i):
                items.insert(entry.item, at: min(i, items.count))
            case .folder(let f, let i):
                folderItems[f, default: []].insert(entry.item, at: min(i, folderItems[f]?.count ?? 0))
            case .search:
                searchResults.append(entry.item)
                searchResults.sort { $0.date > $1.date }
            }
        }
    }

    // MARK: Kø for arkiver/slett/flytt uten nett

    @Published private(set) var pendingActions: [PendingAction] = PendingAction.loadAll()

    private func enqueue(_ item: MailItem, _ kind: PendingAction.Kind, target: String?) {
        guard !pendingActions.contains(where: { $0.itemID == item.id }) else { return }
        var action = PendingAction(itemID: item.id, accountID: item.accountID, uid: item.uid,
                                   folder: item.folder, kind: kind, target: target)
        action.messageID = item.info.messageId?.description
        pendingActions.append(action)
        PendingAction.saveAll(pendingActions)
        scheduleRetry()
    }

    private func flushActions() async {
        for action in pendingActions where action.isReady {
            guard pendingActions.contains(where: { $0.id == action.id }),   // kan være angret i mellomtiden
                  let svc = service(action.accountID) else { continue }
            do {
                switch action.kind {
                case .archive: try await svc.archive(action.uid, in: action.folder)
                case .trash: try await svc.trash(action.uid, in: action.folder)
                case .move: try await svc.move(action.uid, to: action.target ?? "INBOX", in: action.folder)
                }
                pendingActions.removeAll { $0.id == action.id }
                mirrorRemoval(action.messageID, from: action.accountID)
                // En regel som var sen (uten nett): ta den ut av lista igjen når den er ferdig
                if ruleFailures[action.itemID] != nil {
                    ruleFailures[action.itemID] = nil
                    items.removeAll { $0.id == action.itemID }
                }
            } catch {
                guard let index = pendingActions.firstIndex(where: { $0.id == action.id }) else { continue }
                pendingActions[index].attempts += 1
                // Gi opp etter mange forsøk med nett (f.eks. e-posten er allerede flyttet på en annen enhet)
                if pendingActions[index].attempts >= 30 { pendingActions.remove(at: index) }
                scheduleRetry()
            }
        }
        PendingAction.saveAll(pendingActions)
    }

    /// Kopier av samme automatiske varsel i en annen konto: samme avsender, høyst 15 minutter fra hverandre,
    /// og det ene emnet begynner med det andre («Sikkerhetsvarsel» / «Sikkerhetsvarsel for kasserer@…»).
    /// Bare fra innboksen og bare fra avsendere som ikke er personer (no-reply o.l.), så vanlige e-poster aldri tas med.
    func sammeVarselIAndreInnbokser(_ item: MailItem) -> [MailItem] {
        guard settings.mirrorArchive, item.folder == "INBOX" else { return [] }
        let fra = item.senderAddress.lowercased()
        let lokal = fra.split(separator: "@").first.map(String.init) ?? ""
        guard ["no-reply", "noreply", "do-not-reply", "donotreply", "no_reply", "notifications", "notification", "alerts", "security"]
            .contains(where: { lokal.contains($0) }) else { return [] }
        let emne = item.subject.trimmingCharacters(in: .whitespaces).lowercased()
        guard emne.count >= 6 else { return [] }
        return items.filter { m in
            m.id != item.id && m.accountID != item.accountID && m.folder == "INBOX"
                && m.senderAddress.lowercased() == fra
                && abs(m.date.timeIntervalSince(item.date)) < 15 * 60
                && {
                    let annet = m.subject.trimmingCharacters(in: .whitespaces).lowercased()
                    return annet.hasPrefix(emne) || emne.hasPrefix(annet)
                }()
        }
    }

    /// E-post som venter på å bli arkivert/slettet/flyttet skal ikke dukke opp igjen ved oppdatering
    private var queuedItemIDs: Set<String> { Set(pendingActions.map(\.itemID)) }

    private func remove(_ item: MailItem, quiet: Bool = false, undoable: Bool? = nil,
                        kind: PendingAction.Kind, target: String? = nil,
                        _ action: (MailService) async throws -> Void) async {
        // Det du gjør selv kan angres i 5 sekunder (boble nederst, som Mail/Gmail). Handlingen legges i
        // køen med «ikke før»-tid, så den utføres selv om appen legges ned eller drepes. Regler: med en gang.
        if undoable ?? !quiet {
            removeWithUndo(item, kind: kind, target: target)
            // Samme varsel i en annen innboks (f.eks. Googles sikkerhetsvarsel til kasserer-kontoen og kopien
            // til tor@sparhell.no) har egen Message-ID, så speilingen finner den ikke. Den følger med her,
            // i samme angre-boble (Tor 4.12.2026).
            if kind != .move {
                for kopi in sammeVarselIAndreInnbokser(item) { removeWithUndo(kopi, kind: kind, target: target) }
            }
            return
        }
        guard let svc = service(item.accountID) else { return }
        let wasSearchHit = searchResults.contains { $0.id == item.id }
        searchResults.removeAll { $0.id == item.id }
        if let index = items.firstIndex(where: { $0.id == item.id }) {
            let removed = items.remove(at: index)
            do {
                try await action(svc)
                mirrorRemoval(item.info.messageId?.description, from: item.accountID)
                bodies[item.id] = nil
                if snoozed[item.id] != nil { unsnooze(removed) }
            } catch where !Self.needsUser(error) {
                // Uten nett: e-posten blir borte fra lista nå og flyttes på serveren når nettet er tilbake
                enqueue(removed, kind, target: target)
            } catch {
                items.insert(removed, at: min(index, items.count))
                if !quiet { actionError = Self.describe(error) } else { ruleErrors[item.id] = Self.describe(error) }
            }
            return
        }
        // E-post i en spesialmappe
        for (folder, list) in folderItems {
            guard let index = list.firstIndex(where: { $0.id == item.id }) else { continue }
            let removed = folderItems[folder]!.remove(at: index)
            do {
                try await action(svc)
                mirrorRemoval(item.info.messageId?.description, from: item.accountID)
                bodies[item.id] = nil
            } catch where !Self.needsUser(error) {
                enqueue(removed, kind, target: target)
            } catch {
                folderItems[folder]!.insert(removed, at: min(index, folderItems[folder]!.count))
                if !quiet { actionError = Self.describe(error) } else { ruleErrors[item.id] = Self.describe(error) }
            }
            return
        }
        // Bare funnet i søket (eldre e-post som ikke er lastet i lista)
        if wasSearchHit {
            do {
                try await action(svc)
            } catch where !Self.needsUser(error) {
                enqueue(item, kind, target: target)
            } catch {
                searchResults.append(item)
                searchResults.sort { $0.date > $1.date }
                if !quiet { actionError = Self.describe(error) } else { ruleErrors[item.id] = Self.describe(error) }
            }
        }
    }

    // MARK: Sende

    func send(_ email: Email, from accountID: UUID) async throws {
        guard let svc = service(accountID) else { throw MailError.missingPassword }
        try await svc.send(email)
    }

    // MARK: Hjelpere

    private func update(_ id: String, _ change: (inout MailItem) -> Void) {
        if let i = searchResults.firstIndex(where: { $0.id == id }) { change(&searchResults[i]) }
        if let i = items.firstIndex(where: { $0.id == id }) {
            change(&items[i])
            return
        }
        for folder in folderItems.keys {
            if let i = folderItems[folder]?.firstIndex(where: { $0.id == id }) {
                change(&folderItems[folder]![i])
                return
            }
        }
    }

    /// Henter forhåndsvisningen for en rad når den vises på skjermen (Tor 5.12.2026: grå strek i
    /// stedet for første linje, i søk og mapper lenger ned enn de første treffene). Før ble bare de
    /// øverste 8–25 hentet, og en e-post som ikke kunne hentes sto med grå strek for alltid.
    /// Nå hentes alle rader du ser, med høyst tre samtidig, og feiler det blir raden tom i stedet for grå.
    private var previewQueue: [MailItem] = []
    private var previewWorkers = 0
    func ensurePreview(_ item: MailItem) {
        guard item.preview == nil, !previewLoading.contains(item.id) else { return }
        if let p = previewCache[item.id] ?? PreviewDisk.get(item) {
            update(item.id) { $0.preview = p }
            return
        }
        if let message = bodies[item.id] {
            setPreview(item, message)
            return
        }
        previewLoading.insert(item.id)
        // Nyeste rad du ser først: lista ruller ofte forbi mange rader på vei ned
        previewQueue.insert(item, at: 0)
        while previewWorkers < 3, !previewQueue.isEmpty {
            previewWorkers += 1
            Task { await runPreviewQueue() }
        }
    }

    private func runPreviewQueue() async {
        defer { previewWorkers -= 1 }
        while !previewQueue.isEmpty {
            let item = previewQueue.removeFirst()
            defer { previewLoading.remove(item.id) }
            if let message = try? await message(for: item) {
                let p = Self.preview(of: message)
                previewCache[item.id] = p
                setPreview(item, message)
            } else {
                // Kunne ikke hentes nå: ingen grå strek. Prøves igjen neste gang lista lastes.
                update(item.id) { $0.preview = "" }
            }
        }
    }

    /// Setter forhåndsvisningen på e-posten og lagrer den på telefonen
    private func setPreview(_ item: MailItem, _ message: Message) {
        let p = Self.preview(of: message)
        update(item.id) { $0.preview = p }
        PreviewDisk.set(p, for: item)
    }

    static func preview(of message: Message) -> String {
        let raw = message.textBody ?? message.htmlBody.map(HTMLText.plain) ?? ""
        let collapsed = raw
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return String(collapsed.prefix(160))
    }

    /// Innlogging må du gjøre noe med, så den vises med en gang. Nettfeil (tidsavbrudd o.l.) vises
    /// først når tre hentinger på rad har feilet, og da som en rolig linje – Brev prøver igjen selv.
    private func noteFailure(_ id: UUID, _ error: Error) {
        let count = (failureCounts[id] ?? 0) + 1
        failureCounts[id] = count
        if Self.needsUser(error) {
            accountErrors[id] = Self.describe(error)
        } else if count >= 3 {
            accountErrors[id] = "Får ikke kontakt akkurat nå – prøver igjen"
        }
    }

    static func needsUser(_ error: Error) -> Bool {
        if error is GoogleAuthError { return true }
        if case MailError.missingPassword = error { return true }
        let text = describe(error).lowercased()
        return text.contains("authenticationfailed") || text.contains("invalid credentials")
            || text.contains("logg inn") || text.contains("passord")
    }

    /// Lukker alle tilkoblinger når appen går i bakgrunnen; iOS kutter dem uansett, og en død
    /// tilkobling gir tidsavbrudd neste gang appen åpnes.
    func dropConnections() async {
        for service in services.values { await service.disconnect() }
    }

    static func describe(_ error: Error) -> String {
        // Nettfeil på norsk, ikke hele NSError-dumpen (Tor 4.12.2026)
        if let url = error as? URLError {
            switch url.code {
            case .networkConnectionLost: return "Forbindelsen brøt underveis. Prøv igjen."
            case .notConnectedToInternet, .dataNotAllowed: return "Ingen nettforbindelse."
            case .timedOut: return "Det tok for lang tid. Prøv igjen."
            case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed: return "Fikk ikke kontakt med serveren."
            default: return "Nettfeil (\(url.code.rawValue)). Prøv igjen."
            }
        }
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
    /// Øk når gjenkjenningen blir bedre, så e-post uten treff sjekkes på nytt
    var versjon: Int?
    static let gjeldende = 4   // 4 (3.12.2026): møter som alt står i kalenderen vises med «Står i kalenderen»

    private static let key = "brev.scanCache"

    func isChecked(_ id: String) -> Bool { found[id] != nil || none.contains(id) }

    static func load() -> ScanCache {
        guard let data = UserDefaults.standard.data(forKey: key),
              var cache = try? JSONDecoder().decode(ScanCache.self, from: data) else { return ScanCache(versjon: gjeldende) }
        // 0.45: konferanser og arrangementer (f.eks. «Jernbaneforum 3. mars 2027») ble ikke foreslått før (Tor 2.12.2026)
        // 4 (3.12.2026): møter som alt står i kalenderen vises med «Står i kalenderen». 3: PDF-vedlegg leses og kalenderen sjekkes – sjekk alt på nytt, også gamle forslag (f.eks. gjettet kl. 09:00)
        if cache.versjon != gjeldende { cache.none = []; cache.found = [:]; cache.versjon = gjeldende }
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


extension Notification.Name {
    /// Et gjøremål ble huket av fordi svaret på e-posten ble sendt (userInfo: id, t)
    static let brevGjoremalFullfort = Notification.Name("brevGjoremalFullfort")
}
