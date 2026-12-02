import Foundation

/// Søkeindeks på telefonen (Tor 1.12.2026: «cache siste måneden av mail emner osv og søke i det med en gang»).
/// Overskriftene (emne, fra, til, dato) for all e-post det siste året i innboks, arkiv, sendt og kladd
/// i alle kontoene. Søket viser treff herfra med en gang, og serveren fyller på etterpå.
struct SearchIndexEntry: Codable, Sendable {
    var item: MailItem
    /// Hvilken mappe e-posten ligger i: "inbox", "archive", "sent", "drafts"
    var role: String
}

struct SearchIndexFile: Codable, Sendable {
    var built: Date
    var entries: [SearchIndexEntry]
    /// Sist hele året ble hentet (ellers bare påfyll for de siste dagene)
    var fullBuilt: Date?
}

enum SearchIndexDisk {
    /// Hvor langt tilbake indeksen går (Tor 2.12.2026: et år, ikke bare en måned)
    static let days = 365

    private static var url: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("brev-sokeindeks.json")
    }

    static func load() async -> SearchIndexFile? {
        // Indeksen kan ha poster hentet fra feil mappe (før låsen i MailService, 2.12.2026): bygg den på nytt én gang
        if !UserDefaults.standard.bool(forKey: "brev.indeksV2") {
            UserDefaults.standard.set(true, forKey: "brev.indeksV2")
            try? FileManager.default.removeItem(at: url)
            return nil
        }
        return await Task.detached(priority: .userInitiated) {
            guard let data = try? Data(contentsOf: url) else { return nil }
            return try? JSONDecoder().decode(SearchIndexFile.self, from: data)
        }.value
    }

    static func save(_ file: SearchIndexFile) {
        Task.detached(priority: .utility) {
            if let data = try? JSONEncoder().encode(file) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }
}
