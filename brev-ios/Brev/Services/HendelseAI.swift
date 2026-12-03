import Foundation
import PDFKit
import SwiftMail

/// Møter i e-post med vedlegg (Tor 3.12.2026). Innkallinger og sakslister har ofte tid og sted bare i
/// PDF-en, og Apples språkmodell på enheten leser ikke vedlegg. Da leser Claude (Edge-funksjonen
/// brev-hendelse) e-posten og vedleggene, og sjekker mot kalenderen om møtet alt står der.
/// Uten vedlegg brukes fortsatt bare modellen på enheten (gratis).
enum HendelseAI {
    /// Teksten i PDF-vedleggene (høyst 4 filer, ca. 12 000 tegn)
    static func vedleggTekst(_ message: Message) -> String {
        var ut = ""
        let pdfer = message.attachments.filter {
            $0.contentType.lowercased().contains("pdf") || ($0.filename ?? "").lowercased().hasSuffix(".pdf")
        }
        for part in pdfer.prefix(4) {
            guard let data = part.decodedData(), let doc = PDFDocument(data: data) else { continue }
            var tekst = ""
            for i in 0..<min(doc.pageCount, 6) { tekst += (doc.page(at: i)?.string ?? "") + "\n" }
            tekst = tekst.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !tekst.isEmpty else { continue }
            ut += "--- \(part.filename ?? "vedlegg.pdf") ---\n\(tekst)\n\n"
            if ut.count > 12000 { break }
        }
        return String(ut.prefix(12000))
    }

    /// Kalenderen de neste månedene som korte linjer («2026-12-10 17:30 SV FSmøte»). Settes av appen.
    @MainActor static var kalender: (() -> [String])?

    private struct Svar: Decodable {
        let found: Bool
        let title: String
        let date: String
        let time: String
        let duration_minutes: Int?
        let location: String?
        let finnes_i_kalender: Bool?
        let kalender_tittel: String?
    }

    /// nil = ikke noe møte, eller Claude var ikke tilgjengelig (`tilgjengelig` = false)
    @MainActor
    static func finn(subject: String, body: String, vedlegg: String, sender: String, received: Date) async -> (EventSuggestion?, tilgjengelig: Bool) {
        guard let tilgang = await GjorelisteInnlogging.tilgang(),
              let url = URL(string: Secrets.supabaseURL + "/functions/v1/brev-hendelse") else { return (nil, false) }
        let df = DateFormatter()
        df.locale = Locale(identifier: "nb_NO")
        df.dateFormat = "EEEE d. MMMM yyyy 'kl.' HH:mm (yyyy-MM-dd)"
        let kropp: [String: Any] = [
            "sendt": df.string(from: received),
            "fra": sender,
            "emne": subject,
            "tekst": String(body.prefix(4000)),
            "vedlegg": vedlegg,
            "kalender": kalender?() ?? [],
        ]
        var req = URLRequest(url: url, timeoutInterval: 30)
        req.httpMethod = "POST"
        req.setValue(Secrets.supabaseAnonKey, forHTTPHeaderField: "apikey")
        req.setValue("Bearer " + tilgang, forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: kropp)
        guard let res = try? await URLSession.shared.data(for: req),
              (200..<300).contains((res.1 as? HTTPURLResponse)?.statusCode ?? 0),
              let s = try? JSONDecoder().decode(Svar.self, from: res.0) else { return (nil, false) }
        guard s.found else { return (nil, true) }

        let dag = DateFormatter()
        dag.locale = Locale(identifier: "en_US_POSIX")
        dag.timeZone = .current
        dag.dateFormat = "yyyy-MM-dd"
        guard let d = dag.date(from: s.date.trimmingCharacters(in: .whitespaces)) else { return (nil, true) }
        var start = d
        var heleDagen = true
        let deler = s.time.replacingOccurrences(of: ".", with: ":").split(separator: ":").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        if let t = deler.first, (0..<24).contains(t) {
            start = CalendarMath.cal.date(bySettingHour: t, minute: deler.count > 1 ? min(max(deler[1], 0), 59) : 0, second: 0, of: d) ?? d
            heleDagen = false
        }
        let varighet = (15...(12 * 60)).contains(s.duration_minutes ?? 0) ? s.duration_minutes! : 60
        let slutt = heleDagen ? start : start.addingTimeInterval(Double(varighet) * 60)
        guard (heleDagen ? CalendarMath.add(.day, 1, to: start) : slutt) > Date() else { return (nil, true) }
        let finnes = s.finnes_i_kalender == true ? (s.kalender_tittel?.isEmpty == false ? s.kalender_tittel : s.title) : nil
        return (EventSuggestion(title: s.title.isEmpty ? subject : s.title, start: start, end: slutt, allDay: heleDagen,
                                location: s.location ?? "", iKalenderen: finnes), true)
    }
}
