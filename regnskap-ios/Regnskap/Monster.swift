import Foundation
import PDFKit
import Vision
import UIKit

/// Forslag til hvordan et bilag skal bokføres, laget på telefonen (gratis, ingen KI-kreditter):
/// tekst fra PDF (PDFKit), bilde (Apples tekstgjenkjenning) eller EHF (XML), sammenlignet med
/// hva foreningen har bokført fra hver leverandør før.
struct Forslag: Equatable {
    var leverandor: Leverandormonster?
    var kontakt: Kontakt?
    var hvorfor: String = ""
    var sikkerhet: Double = 0
    var belop: Double?
    var dato: Date?
    var forfall: Date?
    var kid: String?
    var fakturanr: String?
    var konto: String?
    var mva: String?
    var tekst: String?
    /// Beløpet er uvanlig for leverandøren
    var avvik: String?

    var leverandornavn: String? { kontakt?.navn ?? leverandor?.leverandor }
    var kontaktId: Int? { kontakt?.id ?? leverandor?.kontakt_id }
}

enum Tolker {
    // MARK: Tekst fra filen

    static func tekst(fra data: Data, type: String) async -> String {
        let t = type.lowercased()
        if t.contains("pdf") || data.starts(with: [0x25, 0x50, 0x44, 0x46]) {
            if let pdf = PDFDocument(data: data) {
                let s = pdf.string ?? ""
                if s.trimmingCharacters(in: .whitespacesAndNewlines).count > 40 { return s }
                // Skannet PDF uten tekst: les første side som bilde
                if let side = pdf.page(at: 0) {
                    let bilde = side.thumbnail(of: CGSize(width: 1700, height: 2200), for: .mediaBox)
                    return await gjenkjenn(bilde)
                }
            }
            return ""
        }
        if t.contains("xml") || data.starts(with: [0x3C, 0x3F, 0x78, 0x6D]) {
            return String(data: data, encoding: .utf8) ?? ""
        }
        if let bilde = UIImage(data: data) { return await gjenkjenn(bilde) }
        return String(data: data, encoding: .utf8) ?? ""
    }

    private static func gjenkjenn(_ bilde: UIImage) async -> String {
        guard let cg = bilde.cgImage else { return "" }
        return await withCheckedContinuation { fortsett in
            let ferdig = Engang()
            let req = VNRecognizeTextRequest { req, _ in
                let linjer = (req.results as? [VNRecognizedTextObservation] ?? [])
                    .compactMap { $0.topCandidates(1).first?.string }
                if ferdig.forste() { fortsett.resume(returning: linjer.joined(separator: "\n")) }
            }
            req.recognitionLevel = .accurate
            req.recognitionLanguages = ["nb-NO", "en-US"]
            req.usesLanguageCorrection = true
            DispatchQueue.global(qos: .userInitiated).async {
                do { try VNImageRequestHandler(cgImage: cg).perform([req]) }
                catch { if ferdig.forste() { fortsett.resume(returning: "") } }
            }
        }
    }

    // MARK: Forslag

    /// `tekst` er alt vi vet om bilaget: navn, filnavn, avsender, emne og innholdet i filen.
    static func forslag(tekst: String, data: RegnskapData) -> Forslag {
        var f = Forslag()
        let ehf = tekst.contains("<cbc:") || tekst.contains("Invoice xmlns")
        let liten = tekst.lowercased()

        // 1. Leverandør: organisasjonsnummer først (sikrest), så navn
        let orgnumre = Set(finnAlle(#"(?<!\d)(\d{3}\s?\d{3}\s?\d{3})(?!\d)"#, i: tekst).map { $0.filter(\.isNumber) })
        var best: (Double, Leverandormonster?, Kontakt?, String) = (0, nil, nil, "")
        for m in data.monstre {
            if let o = m.orgnr, orgnumre.contains(o) { best = beste(best, (1.0, m, nil, "org.nr. \(o)")); continue }
            let s = navnetreff(m.leverandor, liten)
            if s > best.0 { best = (s, m, nil, "navnet «\(m.leverandor)»") }
        }
        if best.0 < 1 {
            for k in data.kontakter where k.leverandor {
                if let o = k.orgnr?.filter(\.isNumber), o.count == 9, orgnumre.contains(o) {
                    best = (1.0, data.monstre.first { $0.kontakt_id == k.id }, k, "org.nr. \(o)"); break
                }
                let s = navnetreff(k.navn, liten) * 0.95
                if s > best.0 { best = (s, data.monstre.first { $0.kontakt_id == k.id }, k, "navnet «\(k.navn)»") }
            }
        }
        if best.0 >= 0.45 {
            f.sikkerhet = best.0
            f.leverandor = best.1
            f.kontakt = best.2 ?? data.kontakter.first { $0.id == best.1?.kontakt_id }
            f.hvorfor = "Kjente igjen \(best.3)"
            f.konto = best.1?.konto
            f.mva = best.1?.mva
            f.tekst = best.1?.siste_tekst
        }

        // 2. Beløp, datoer, KID og fakturanummer
        if ehf {
            f.belop = tall(forste(#"<cbc:PayableAmount[^>]*>([0-9.]+)<"#, i: tekst), ehf: true)
            f.forfall = dato(forste(#"<cbc:DueDate>([0-9-]+)<"#, i: tekst))
            f.dato = dato(forste(#"<cbc:IssueDate>([0-9-]+)<"#, i: tekst))
            f.kid = forste(#"<cbc:PaymentID>([0-9 ]+)<"#, i: tekst)?.filter(\.isNumber)
            f.fakturanr = forste(#"<cbc:ID>([^<]+)<"#, i: tekst)
        } else {
            f.belop = finnBelop(tekst, typisk: f.leverandor)
            f.forfall = dato(forste(#"(?i)(?:forfall\w*|betalingsfrist|due date)[^0-9]{0,25}(\d{1,2}[./]\d{1,2}[./]\d{2,4}|\d{4}-\d{2}-\d{2})"#, i: tekst))
            f.dato = dato(forste(#"(?i)(?:fakturadato|faktura dato|dato|invoice date)[^0-9]{0,20}(\d{1,2}[./]\d{1,2}[./]\d{2,4}|\d{4}-\d{2}-\d{2})"#, i: tekst))
            if let k = forste(#"(?i)\bkid(?:[- ]?(?:nr|nummer))?[^0-9]{0,15}(\d[\d ]{0,28}\d)"#, i: tekst)?.filter(\.isNumber),
               (2...25).contains(k.count) { f.kid = k }
            f.fakturanr = forste(#"(?i)faktura\s?(?:nr|nummer)\.?\s*:?\s*([A-Za-z0-9-]{2,20})"#, i: tekst)
        }

        // 3. Er beløpet vanlig for denne leverandøren?
        if let b = f.belop, let m = f.leverandor, m.antall >= 2, let lo = m.min_belop, let hi = m.max_belop {
            if b > hi * 1.5 || b < lo * 0.5 {
                f.avvik = "Uvanlig beløp for \(m.leverandor) (pleier å være \(kr(lo))–\(kr(hi)))"
            }
        }
        return f
    }

    /// 0–1: hvor godt et leverandørnavn finnes i teksten
    static func navnetreff(_ navn: String, _ liten: String) -> Double {
        let n = navn.lowercased()
        guard n.count >= 3 else { return 0 }
        if liten.contains(n) { return 0.95 }
        let stopp: Set<String> = ["as", "asa", "sa", "ba", "ans", "da", "norge", "norway", "avd", "og", "the", "for", "i", "av", "drift", "service", "services"]
        let ord = n.split { !$0.isLetter && !$0.isNumber }.map { String($0) }.filter { $0.count >= 3 && !stopp.contains($0) }
        guard !ord.isEmpty else { return 0 }
        let treff = ord.filter { o in liten.range(of: #"(?<![\p{L}\d])"# + NSRegularExpression.escapedPattern(for: o) + #"(?![\p{L}\d])"#, options: .regularExpression) != nil }
        guard !treff.isEmpty, treff.contains(where: { $0.count >= 4 }) else { return 0 }
        return 0.85 * Double(treff.count) / Double(ord.count)
    }

    /// Beløpet å betale: etter ord som «Å betale» og «Totalt», ellers det største beløpet med øre.
    static func finnBelop(_ tekst: String, typisk: Leverandormonster?) -> Double? {
        let belop = #"(-?\d{1,3}(?:[ . ]\d{3})*(?:,\d{2})|-?\d+(?:[.,]\d{2}))"#
        let nokkel = #"(?i)(?:å betale|beløp å betale|til betaling|totalt å betale|sum å betale|totalbeløp|total|totalt|sum inkl\.? mva|amount due|beløp)[^0-9\n]{0,30}"#
        let kandidater = finnAlle(nokkel + belop, i: tekst).compactMap { tall($0) }.filter { $0 > 0 }
        if let k = kandidater.last { return k }
        let alle = finnAlle(belop, i: tekst).compactMap { tall($0) }.filter { $0 > 0 && $0 < 10_000_000 }
        if let t = typisk, let lo = t.min_belop, let hi = t.max_belop,
           let naer = alle.filter({ $0 >= lo * 0.8 && $0 <= hi * 1.2 }).max() { return naer }
        return alle.max()
    }

    // MARK: Hjelpere

    static func tall(_ s: String?, ehf: Bool = false) -> Double? {
        guard var s else { return nil }
        s = s.replacingOccurrences(of: "\u{00a0}", with: "").replacingOccurrences(of: " ", with: "")
        if ehf { return Double(s) }
        if s.contains(",") { s = s.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".") }
        else if s.filter({ $0 == "." }).count > 1 { s = s.replacingOccurrences(of: ".", with: "") }
        return Double(s)
    }

    static func dato(_ s: String?) -> Date? {
        guard let s else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "nb_NO")
        f.timeZone = TimeZone(identifier: "Europe/Oslo")
        for format in ["yyyy-MM-dd", "dd.MM.yyyy", "d.M.yyyy", "dd.MM.yy", "d.M.yy", "dd/MM/yyyy", "d/M/yyyy"] {
            f.dateFormat = format
            if let d = f.date(from: s), (2000...2100).contains(Calendar.current.component(.year, from: d)) { return d }
        }
        return nil
    }

    static func forste(_ monster: String, i tekst: String) -> String? { finnAlle(monster, i: tekst).first }

    /// Første fangegruppe for hvert treff
    static func finnAlle(_ monster: String, i tekst: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: monster) else { return [] }
        let ns = tekst as NSString
        return re.matches(in: tekst, range: NSRange(location: 0, length: ns.length)).compactMap { m in
            let r = m.numberOfRanges > 1 ? m.range(at: 1) : m.range
            return r.location == NSNotFound ? nil : ns.substring(with: r).trimmingCharacters(in: .whitespaces)
        }
    }
}

private func beste(_ a: (Double, Leverandormonster?, Kontakt?, String), _ b: (Double, Leverandormonster?, Kontakt?, String))
    -> (Double, Leverandormonster?, Kontakt?, String) { a.0 >= b.0 ? a : b }

/// Sørger for at noe bare skjer én gang, selv om to tråder kommer samtidig
private final class Engang: @unchecked Sendable {
    private var brukt = false
    private let laas = NSLock()
    func forste() -> Bool {
        laas.lock(); defer { laas.unlock() }
        if brukt { return false }
        brukt = true
        return true
    }
}
