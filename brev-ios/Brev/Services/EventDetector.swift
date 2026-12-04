import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Finner møter, avtaler og datoer i e-post – helt på telefonen.
/// Bruker Apples innebygde språkmodell når den finnes, ellers vanlig datogjenkjenning.
enum EventDetector {
    /// Sjekker om et forslag alt står i kalenderen (samme dag og omtrent samme tid, eller samme navn). Settes av appen.
    @MainActor static var finnesIKalender: ((EventSuggestion) async -> String?)?

    static func detect(subject: String, body: String, sender: String, received: Date, vedlegg: String = "") async -> EventSuggestion? {
        // Med PDF-vedlegg: Claude leser vedleggene og sjekker kalenderen (Tor 3.12.2026). Ellers gratis på enheten.
        if !vedlegg.isEmpty {
            let (funnet, tilgjengelig) = await HendelseAI.finn(subject: subject, body: body, vedlegg: vedlegg,
                                                             sender: sender, received: received)
            if tilgjengelig { return funnet }
        }
        let text = String((body + (vedlegg.isEmpty ? "" : "\n\nVedlegg:\n" + vedlegg)).prefix(3500))
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            if case .available = SystemLanguageModel.default.availability {
                return await detectWithModel(subject: subject, body: text, sender: sender, received: received)
            }
        }
        #endif
        return detectWithDataDetector(subject: subject, body: text)
    }

    // MARK: Apple Intelligence

    #if canImport(FoundationModels)
    @available(iOS 26.0, *)
    private static func detectWithModel(subject: String, body: String, sender: String, received: Date) async -> EventSuggestion? {
        let day = DateFormatter()
        day.locale = Locale(identifier: "nb_NO")
        day.dateFormat = "EEEE d. MMMM yyyy (yyyy-MM-dd)"

        let instructions = """
        Du leser e-poster for en person og finner ut om e-posten foreslår, avtaler eller inviterer til \
        et konkret møte, en avtale eller en hendelse på en bestemt dag. Det gjelder også konferanser, \
        forum, seminarer, kurs, samlinger og arrangementer som e-posten inviterer til eller kunngjør med \
        dato, selv om e-posten ser ut som en invitasjon fra en arrangør eller en e-postliste \
        (f.eks. «Jernbaneforum arrangeres på Oslo Kongressenter 3. mars 2027» → found = true, hele dagen). \
        Svar found = false for ren reklame for varer, salg og tilbud, kvitteringer, fakturaer, \
        forfallsdatoer, påmeldingsfrister alene og datoer som allerede har vært. \
        Sendedatoen er aldri møtedatoen i seg selv – bruk bare en dato som står i teksten. Regn ut riktig dato ut fra når e-posten ble sendt (f.eks. «tirsdag» = førstkommende tirsdag etter sendedatoen). \
        Gjett aldri et klokkeslett: står det ikke i teksten, la time være tom.
        """
        let prompt = """
        E-posten ble sendt \(day.string(from: received)).
        Fra: \(sender)
        Emne: \(subject)

        \(body)
        """
        do {
            let session = LanguageModelSession(instructions: instructions)
            let response = try await session.respond(to: prompt, generating: DetectedEvent.self)
            return convert(response.content, subject: subject)
        } catch {
            return detectWithDataDetector(subject: subject, body: body)
        }
    }

    @available(iOS 26.0, *)
    private static func convert(_ e: DetectedEvent, subject: String) -> EventSuggestion? {
        guard e.found else { return nil }
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = .current
        df.dateFormat = "yyyy-MM-dd"
        guard let day = df.date(from: e.date.trimmingCharacters(in: .whitespaces)) else { return nil }

        var start = day
        var allDay = true
        let parts = e.time.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: ".", with: ":")
            .split(separator: ":").compactMap { Int($0) }
        if let hour = parts.first, (0..<24).contains(hour) {
            let minute = parts.count > 1 ? min(max(parts[1], 0), 59) : 0
            start = CalendarMath.cal.date(bySettingHour: hour, minute: minute, second: 0, of: day) ?? day
            allDay = false
        }
        let minutes = (15...(12 * 60)).contains(e.durationMinutes) ? e.durationMinutes : 60
        let end = allDay ? start : start.addingTimeInterval(Double(minutes) * 60)

        // Ikke foreslå ting som allerede har vært
        let finished = allDay ? CalendarMath.add(.day, 1, to: start) : end
        guard finished > Date() else { return nil }

        let title = e.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return EventSuggestion(title: title.isEmpty ? subject : title,
                               start: start, end: end, allDay: allDay,
                               location: e.location.trimmingCharacters(in: .whitespacesAndNewlines))
    }
    #endif

    // MARK: Reserve: vanlig datogjenkjenning

    private static func detectWithDataDetector(subject: String, body: String) -> EventSuggestion? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue) else { return nil }
        let text = subject + "\n" + body
        let ns = text as NSString
        let now = Date()
        for match in detector.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            guard let date = match.date, date > now, date < now.addingTimeInterval(365 * 86400) else { continue }
            // Bare treff som har et klokkeslett – ellers blir det for mange falske forslag (forfallsdatoer o.l.)
            let found = ns.substring(with: match.range).lowercased()
            if found.contains(":") || found.contains("kl") {
                let duration = match.duration > 0 ? match.duration : 3600
                return EventSuggestion(title: subject, start: date, end: date.addingTimeInterval(duration),
                                       allDay: false, location: "")
            }
            // Uten klokkeslett: bare når teksten rundt handler om et arrangement (konferanse, forum, seminar …)
            let rundt = ns.substring(with: NSRange(location: max(0, match.range.location - 200),
                                                   length: min(ns.length - max(0, match.range.location - 200), match.range.length + 400))).lowercased()
            let arrangement = ["konferanse", "forum", "seminar", "arrangeres", "samling", "landsmøte", "årsmøte", "kurs ", "festival", "jubileum"]
            if arrangement.contains(where: rundt.contains) {
                let dag = CalendarMath.cal.startOfDay(for: date)
                return EventSuggestion(title: subject, start: dag, end: dag, allDay: true, location: "")
            }
        }
        return nil
    }
}

#if canImport(FoundationModels)
@available(iOS 26.0, *)
@Generable
struct DetectedEvent {
    @Guide(description: "true hvis e-posten foreslår, avtaler, inviterer til eller kunngjør et konkret møte, en avtale, en konferanse eller et arrangement på en bestemt dag")
    var found: Bool
    @Guide(description: "Kort tittel til kalenderen på norsk, f.eks. «Møte med Kari Hansen»")
    var title: String
    @Guide(description: "Datoen i formatet yyyy-MM-dd")
    var date: String
    @Guide(description: "Starttid i formatet HH:mm, eller tom tekst hvis det gjelder hele dagen eller klokkeslett ikke er nevnt")
    var time: String
    @Guide(description: "Varighet i minutter, 60 hvis ukjent")
    var durationMinutes: Int
    @Guide(description: "Sted eller møterom, eller tom tekst")
    var location: String
}
#endif
