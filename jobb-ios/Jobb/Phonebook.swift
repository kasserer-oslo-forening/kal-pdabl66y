import Foundation

/// Telefonlisten for lokførere hentes automatisk fra SharePoint (PDF-en «Telefonliste
/// lokpersonale») og lagres bare på telefonen, aldri i koden eller på GitHub.
/// Format per linje: etternavn;fornavn;telefon;depot
enum Phonebook {
    private static var file: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("telefonliste.txt")
    }

    static func load() -> [String] {
        guard let s = try? String(contentsOf: file, encoding: .utf8) else { return [] }
        return parse(s)
    }

    static func parse(_ s: String) -> [String] {
        s.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { line in
                let f = line.split(separator: ";", omittingEmptySubsequences: false)
                return f.count >= 3 && !f[0].isEmpty && f[2].contains(where: \.isNumber)
            }
    }

    /// Lagrer en ny liste. Gir antall linjer som ble godtatt.
    @discardableResult
    static func importText(_ s: String) throws -> Int {
        let lines = parse(s)
        guard !lines.isEmpty else { throw NSError(domain: "Jobb", code: 1, userInfo: [NSLocalizedDescriptionKey: "Fant ingen linjer på formen etternavn;fornavn;telefon;depot."]) }
        try lines.joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
        Personvern.beskytt(file)
        return lines.count
    }

    /// Lagrer linjene fra SharePoint. Gir true hvis lista faktisk endret seg.
    @discardableResult
    static func save(_ lines: [String], source: String) -> Bool {
        let clean = parse(lines.joined(separator: "\n"))
        guard !clean.isEmpty else { return false }
        let changed = clean != load()
        if changed { try? clean.joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8); Personvern.beskytt(file) }
        UserDefaults.standard.set(Date(), forKey: "telefonliste.hentet")
        UserDefaults.standard.set(source, forKey: "telefonliste.kilde")
        return changed
    }

    static var lastFetched: Date? { UserDefaults.standard.object(forKey: "telefonliste.hentet") as? Date }

    /// Hent på nytt én gang i døgnet (eller når lista mangler).
    static var isStale: Bool {
        guard let d = lastFetched, !load().isEmpty else { return true }
        return Date().timeIntervalSince(d) > 24 * 3600
    }

    /// Skriptet som leser PDF-en i SharePoint-fanen.
    static var extractorJS: String? {
        let url = Bundle.main.url(forResource: "telefonliste", withExtension: "js")
            ?? Bundle.main.url(forResource: "telefonliste", withExtension: "js", subdirectory: "Scripts")
        return url.flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    }

    static func clear() { try? FileManager.default.removeItem(at: file) }
}
