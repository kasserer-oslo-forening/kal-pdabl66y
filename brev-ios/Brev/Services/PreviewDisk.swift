import Foundation

/// Forhåndsvisningene (første linje av teksten) lagret på enheten, så søk og lister viser dem med en
/// gang – også etter omstart, og også når samme e-post ligger i en annen mappe (Tor 3.12.2026:
/// «i hvert fall første setning burde vært cachet»). Nøkkelen er Message-ID når den finnes, så
/// forhåndsvisningen fra innboksen også brukes for treffet i «Alle e-poster».
@MainActor
enum PreviewDisk {
    private struct Entry: Codable { var p: String; var t: Double }

    /// Holder rikelig for et år med e-post (ca. 200 byte per post)
    private static let limit = 25_000
    private static var map: [String: Entry] = load()
    private static var saveTask: Task<Void, Never>?

    private static var url: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("brev-forhandsvisning.json")
    }

    private static func key(_ item: MailItem) -> String {
        if let mid = item.info.messageId?.description, !mid.isEmpty { return "m:" + mid }
        return "i:" + item.id
    }

    static func get(_ item: MailItem) -> String? { map[key(item)]?.p }

    static func set(_ preview: String, for item: MailItem) {
        let k = key(item)
        if map[k]?.p == preview { return }
        map[k] = Entry(p: preview, t: item.date.timeIntervalSince1970)
        scheduleSave()
    }

    /// Lagrer forhåndsvisningene som allerede står på e-postene (f.eks. innboksen)
    static func remember(_ items: [MailItem]) {
        for item in items { if let p = item.preview { set(p, for: item) } }
    }

    private static func load() -> [String: Entry] {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([String: Entry].self, from: data) else { return [:] }
        return decoded
    }

    /// Skriver til disk et par sekunder etter siste endring, utenfor hovedtråden
    private static func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            if map.count > limit {
                // De eldste e-postene går ut først
                let drop = map.sorted { $0.value.t < $1.value.t }.prefix(map.count - limit * 9 / 10)
                for (k, _) in drop { map[k] = nil }
            }
            let snapshot = map
            let target = url
            await Task.detached(priority: .utility) {
                if let data = try? JSONEncoder().encode(snapshot) {
                    try? data.write(to: target, options: .atomic)
                }
            }.value
        }
    }
}
