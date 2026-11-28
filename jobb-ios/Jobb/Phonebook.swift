import Foundation

/// Telefonlisten for lokførere ligger bare på telefonen (importert fil),
/// aldri i koden eller på GitHub. Format per linje: etternavn;fornavn;telefon;depot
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
        return lines.count
    }

    static func clear() { try? FileManager.default.removeItem(at: file) }
}
