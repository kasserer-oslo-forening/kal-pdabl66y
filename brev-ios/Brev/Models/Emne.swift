import Foundation

/// Rydder emnefelt med lange kjeder av «Svar: Svar: SV: Re: Fwd: …» (Tor 3.12.2026).
/// Visning: høyst ett forstavelse («Sv: » eller «Vs: »). Svar og videresending: alltid nøyaktig ett.
enum Emne {
    private static let svarOrd = ["re", "sv", "svar", "aw", "antw"]
    private static let videresendOrd = ["vs", "fw", "fwd", "wg", "videresend", "videresendt"]

    /// Én forstavelse: ord, valgfritt teller ([2] eller (2)), kolon. Også fullbreddekolon.
    private static let forstavelse = try! NSRegularExpression(
        pattern: "^\\s*(" + (svarOrd + videresendOrd).joined(separator: "|") + ")\\s*(\\[\\d+\\]|\\(\\d+\\))?\\s*[:：]\\s*",
        options: .caseInsensitive)

    /// Emnet uten noen Sv:/Re:/Vs:-forstavelser
    static func rent(_ emne: String) -> String {
        splitt(emne).rest
    }

    /// Til visning: «Sv: » eller «Vs: » én gang foran, avhengig av den ytterste forstavelsen
    static func ryddet(_ emne: String) -> String {
        let (første, rest) = splitt(emne)
        guard let første else { return emne.trimmingCharacters(in: .whitespacesAndNewlines) }
        if rest.isEmpty { return emne.trimmingCharacters(in: .whitespacesAndNewlines) }
        return (videresendOrd.contains(første) ? "Vs: " : "Sv: ") + rest
    }

    static func svar(_ emne: String) -> String {
        let r = rent(emne)
        return r.isEmpty ? "Sv:" : "Sv: " + r
    }

    static func videresend(_ emne: String) -> String {
        let r = rent(emne)
        return r.isEmpty ? "Vs:" : "Vs: " + r
    }

    /// (første forstavelse i små bokstaver, resten av emnet)
    private static func splitt(_ emne: String) -> (første: String?, rest: String) {
        var s = emne.trimmingCharacters(in: .whitespacesAndNewlines)
        var første: String?
        while let m = forstavelse.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
              let hele = Range(m.range, in: s), let ord = Range(m.range(at: 1), in: s) {
            if første == nil { første = s[ord].lowercased() }
            s = String(s[hele.upperBound...])
        }
        return (første, s.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
