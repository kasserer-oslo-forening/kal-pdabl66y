import Foundation

/// Rydder lenker i e-post som bare har ren tekst (Tor 2.12.2026).
/// Outlook skriver lenker som `tekst<https://…>`, og mange servere pakker dem inn i Proofpoint
/// («urldefense»), så en signatur blir til flere linjer med kode. Som i Spark vises bare teksten,
/// og den er en lenke til den ekte adressen.
enum RenTekst {
    /// `tekst<url>` eller `<url>`, også når lenken er brutt over flere linjer
    private static let vinkel = try! NSRegularExpression(
        pattern: #"([^\s<>]*)<((?:https?|mailto):[^<>]*?)>"#, options: [.caseInsensitive])

    private static let vanligeToppdomener: Set<String> = [
        "no", "com", "org", "net", "se", "dk", "fi", "is", "eu", "io", "app", "dev", "uk", "de", "info", "biz", "me", "ai"
    ]

    /// Den ekte adressen bak en Proofpoint-lenke (v2 og v3). Andre lenker returneres som de er.
    static func ekteAdresse(_ url: String) -> String {
        let u = url.filter { !$0.isWhitespace }
        if u.range(of: "urldefense.proofpoint.com/v2/url", options: .caseInsensitive) != nil,
           let komp = URLComponents(string: u), let kodet = komp.queryItems?.first(where: { $0.name == "u" })?.value {
            // v2: «_» er «/», og «-XX» er et heksadesimalt tegn
            var ut = ""
            var i = kodet.startIndex
            while i < kodet.endIndex {
                let c = kodet[i]
                if c == "-", let slutt = kodet.index(i, offsetBy: 3, limitedBy: kodet.endIndex),
                   let tall = UInt8(kodet[kodet.index(after: i)..<slutt], radix: 16) {
                    ut.append(Character(UnicodeScalar(tall)))
                    i = slutt
                    continue
                }
                ut.append(c == "_" ? "/" : c)
                i = kodet.index(after: i)
            }
            return ut
        }
        if u.range(of: "urldefense.com/v3/__", options: .caseInsensitive) != nil,
           let start = u.range(of: "/v3/__"), let slutt = u.range(of: "__;", range: start.upperBound..<u.endIndex) {
            return String(u[start.upperBound..<slutt.lowerBound])
        }
        return u
    }

    private struct Treff { let range: NSRange; let tekst: String; let url: URL? }

    private static func treff(i s: String) -> [Treff] {
        let ns = s as NSString
        return vinkel.matches(in: s, range: NSRange(location: 0, length: ns.length)).map { m in
            let etikett = ns.substring(with: m.range(at: 1))
            let adresse = ekteAdresse(ns.substring(with: m.range(at: 2)))
            let url = URL(string: adresse)
            if etikett.isEmpty {
                // Bare `<url>`: vis adressen uten «mailto:»
                let vist = adresse.replacingOccurrences(of: "mailto:", with: "", options: [.caseInsensitive, .anchored])
                return Treff(range: m.range, tekst: vist, url: url)
            }
            // Outlook lager lenker av alt som ligner et domene (som «Org.nr»): lenk bare ekte domener
            let vert = url?.host?.lowercased() ?? ""
            let bareDomene = vert == etikett.lowercased() || vert == "www." + etikett.lowercased()
            let tld = vert.split(separator: ".").last.map(String.init) ?? ""
            let lenk = !bareDomene || vanligeToppdomener.contains(tld)
            return Treff(range: m.range, tekst: etikett, url: lenk ? url : nil)
        }
    }

    /// Teksten med lenkene ryddet, som ren tekst (til sitat i svar og videresending)
    static func ryddet(_ s: String) -> String {
        guard s.contains("<") else { return s }
        let ut = NSMutableString(string: s)
        for t in treff(i: s).reversed() { ut.replaceCharacters(in: t.range, with: t.tekst) }
        return ut as String
    }

    /// Teksten med lenkene ryddet og klikkbare, også vanlige adresser som står alene
    static func lenket(_ s: String) -> AttributedString {
        let ns = s as NSString
        var deler: [(String, URL?)] = []
        var pos = 0
        for t in treff(i: s) {
            if t.range.location > pos { deler.append((ns.substring(with: NSRange(location: pos, length: t.range.location - pos)), nil)) }
            deler.append((t.tekst, t.url))
            pos = t.range.location + t.range.length
        }
        if pos < ns.length { deler.append((ns.substring(from: pos), nil)) }

        var ut = AttributedString()
        let detektor = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        for (tekst, url) in deler {
            var del = AttributedString(tekst)
            if let url {
                del.link = url
            } else if let detektor {
                let n = tekst as NSString
                for m in detektor.matches(in: tekst, range: NSRange(location: 0, length: n.length)) {
                    guard let lenke = m.url, let r = Range(m.range, in: tekst),
                          let a = AttributedString.Index(r.lowerBound, within: del),
                          let b = AttributedString.Index(r.upperBound, within: del) else { continue }
                    del[a..<b].link = lenke
                }
            }
            ut += del
        }
        return ut
    }
}
