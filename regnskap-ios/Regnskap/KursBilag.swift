import SwiftUI

/// Et bilag i Fiken-innboksen eller kasserer-e-posten som trolig hører til et kurs (Tor 5.12.2026:
/// «ta en titt på alle vedleggene … og finn selv ut hva som trolig tilhørte kursene»).
/// Gjettes ut fra datoer i navn, filnavn og tekst (bildets dato, kvitteringsdato), kursord og leverandør.
struct KursBilag: Identifiable, Hashable {
    let id: String
    let kilde: Kilde
    let tittel: String
    let grunn: String
    let dato: String?
    let ikon: String
}

enum KursBilagFinner {
    private static let maaneder = ["jan", "feb", "mar", "apr", "mai", "jun", "jul", "aug", "sep", "okt", "nov", "des"]

    /// (år, måned, dag) funnet i teksten. År er nil når teksten bare har dag og måned («21 okt»).
    static func datoer(i tekst: String) -> [(Int?, Int, Int)] {
        var ut: [(Int?, Int, Int)] = []
        func alle(_ moenster: String, _ h: ([String]) -> Void) {
            guard let re = try? NSRegularExpression(pattern: moenster, options: [.caseInsensitive]) else { return }
            let ns = tekst as NSString
            for m in re.matches(in: tekst, range: NSRange(location: 0, length: ns.length)) {
                h((0..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? "" : ns.substring(with: m.range(at: $0)) })
            }
        }
        // 2026-10-15, 20261013_ (PXL-bilder)
        alle(#"(?<!\d)(20\d\d)-?(\d\d)-?(\d\d)(?!\d)"#) { g in
            if let y = Int(g[1]), let mo = Int(g[2]), let d = Int(g[3]), (1...12).contains(mo), (1...31).contains(d) { ut.append((y, mo, d)) }
        }
        // 15.10.2026, 15.10.26
        alle(#"(?<!\d)(\d{1,2})\.(\d{1,2})\.(20\d\d|\d\d)(?!\d)"#) { g in
            if let d = Int(g[1]), let mo = Int(g[2]), var y = Int(g[3]), (1...12).contains(mo), (1...31).contains(d) {
                if y < 100 { y += 2000 }
                ut.append((y, mo, d))
            }
        }
        // 21 okt, 21. oktober, 5-6 mai, 14.–15. oktober
        alle(#"(?<![\d.])(\d{1,2})\.?(?:\s*[-–]\s*(\d{1,2})\.?)?\s*(jan|feb|mar|apr|mai|jun|jul|aug|sep|okt|nov|des)[a-zæøå]*"#) { g in
            guard let mo = maaneder.firstIndex(of: g[3].lowercased()).map({ $0 + 1 }) else { return }
            if let d = Int(g[1]), (1...31).contains(d) { ut.append((nil, mo, d)) }
            if let d2 = Int(g[2]), (1...31).contains(d2) { ut.append((nil, mo, d2)) }
        }
        return ut
    }

    private static func dager(_ k: Kurs) -> Set<DateComponents> {
        let kal = Calendar.current
        var s = Set<DateComponents>()
        var d = kal.startOfDay(for: k.start)
        let slutt = kal.startOfDay(for: max(k.slutt, kal.date(byAdding: .day, value: k.dager - 1, to: k.start) ?? k.slutt))
        while d <= slutt {
            s.insert(kal.dateComponents([.year, .month, .day], from: d))
            d = kal.date(byAdding: .day, value: 1, to: d) ?? slutt.addingTimeInterval(86_400)
        }
        return s
    }

    /// Poeng for at teksten hører til kurset, med en kort grunn
    private static func vurder(_ tekst: String, mottatt: Date?, kurs k: Kurs, kursdager: Set<DateComponents>) -> (Int, String)? {
        let l = tekst.lowercased()
        if l.contains("kontingentutbetaling") { return nil }
        let aar = Calendar.current.component(.year, from: k.start)
        let dagFoer = Calendar.current.dateComponents([.year, .month, .day],
            from: Calendar.current.date(byAdding: .day, value: -1, to: Calendar.current.startOfDay(for: k.start)) ?? k.start)
        var datoTreff = false, dagenFoer = false
        for (y, mo, d) in datoer(i: tekst) {
            let c = DateComponents(year: y ?? aar, month: mo, day: d)
            if kursdager.contains(c) { datoTreff = true }
            if c == dagFoer { dagenFoer = true }
        }
        let typeOrd = l.contains(k.type) || (k.type != "kurs" && l.contains(k.type.replacingOccurrences(of: "kurs", with: " kurs")))
        let kat = Kurs.kategori(tekst: tekst, leverandor: "")
        let matOgHotell = [Kurs.Kategori.hotell, .middag, .lunsj].contains(kat)
        var innenfor = false
        if let mottatt {
            let fra = Calendar.current.startOfDay(for: k.start)
            let til = Calendar.current.date(byAdding: .day, value: 30, to: k.slutt) ?? k.slutt
            innenfor = mottatt >= fra && mottatt <= til
        }

        var p = 0
        var grunn: [String] = []
        if datoTreff { p += 6; grunn.append("datert kursdagen") } else if dagenFoer { p += 3; grunn.append("datert dagen før") }
        if typeOrd { p += datoTreff ? 4 : (innenfor ? 6 : 2); grunn.append("nevner \(k.type)") }
        if matOgHotell && (datoTreff || innenfor) { p += 2; grunn.append(kat.rawValue.lowercased()) }
        if innenfor && !datoTreff && !typeOrd && matOgHotell { p += 2; grunn.append("kom rett etter kurset") }
        guard p >= 6 else { return nil }
        let samlet = grunn.joined(separator: ", ")
        return (p, samlet.prefix(1).uppercased() + String(samlet.dropFirst()))
    }

    /// Bilag per kurs-id. Hvert bilag havner bare på kurset det passer best.
    static func finn(kurs: [Kurs], data: RegnskapData) -> [String: [KursBilag]] {
        let kursdager = Dictionary(uniqueKeysWithValues: kurs.map { ($0.id, dager($0)) })
        var ut: [String: [KursBilag]] = [:]
        func plasser(_ tekst: String, mottatt: Date?, lag: (String) -> KursBilag) {
            var best: (Kurs, Int, String)?
            for k in kurs {
                guard let (p, g) = vurder(tekst, mottatt: mottatt, kurs: k, kursdager: kursdager[k.id] ?? []) else { continue }
                if best == nil || p > best!.1 { best = (k, p, g) }
            }
            if let (k, _, g) = best { ut[k.id, default: []].append(lag(g)) }
        }
        for b in data.innboks {
            let tekst = [b.navn, b.beskrivelse, b.filnavn].compactMap { $0 }.joined(separator: "\n")
            plasser(tekst, mottatt: dag(b.opprettet)) { g in
                KursBilag(id: "f\(b.document_id)", kilde: .fiken(b), tittel: b.beskrivelse?.isEmpty == false ? b.beskrivelse! : b.tittel,
                          grunn: "Fiken-innboksen · " + g, dato: b.opprettet, ikon: "doc")
            }
        }
        for e in data.epost {
            for v in e.ubehandlede {
                let tekst = [e.emne, e.utdrag, v.filnavn, v.tekst].compactMap { $0 }.joined(separator: "\n")
                plasser(tekst, mottatt: dag(e.dato)) { g in
                    KursBilag(id: "e\(v.id)", kilde: .epost(e, v), tittel: v.filnavn ?? (e.emne ?? "Vedlegg"),
                              grunn: "E-post fra \(e.avsender) · " + g, dato: e.dato, ikon: "envelope")
                }
            }
        }
        return ut
    }
}
