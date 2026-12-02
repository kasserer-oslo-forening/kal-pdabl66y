import Foundation
import SwiftMail

/// Det som skal stå i skrivevinduet når det åpnes (ny, svar eller videresend).
struct ComposeContext: Identifiable {
    let id = UUID()
    /// Nøkkelen kladden lagres under på telefonen (LocalDrafts)
    var draftKey = UUID()
    var accountID: UUID?
    var to = ""
    var cc = ""
    /// Blindkopi (Tor 1.12.2026)
    var bcc = ""
    var subject = ""
    var body = ""
    var inReplyTo: MessageID?
    var references: [MessageID] = []
    /// Kladden dette skrivevinduet er åpnet fra (slettes når e-posten sendes eller lagres på nytt)
    var draft: MailItem?
    /// Kladden på serveren når vi bare vet hvor den ligger (åpnet fra Utboks → Rediger)
    var draftRef: DraftRef?
    /// Kladden som skal slettes når e-posten sendes eller lagres på nytt
    var serverDraft: DraftRef? { draftRef ?? draft.map { DraftRef(accountID: $0.accountID, uid: $0.uid, folder: $0.folder) } }
    /// Signaturen som står i teksten nå (nil = ikke satt inn ennå)
    var insertedSignature: String?
    /// «Fra» er allerede valgt (ikke bytt til «send fra»-kontoen igjen)
    var accountResolved = false
    /// Vedlegg lagt ved i skrivevinduet
    var attachments: [Attachment] = []
    /// Videresendt e-post: vedleggene hentes med (Tor 01.12.2026). Lastes i skrivevinduet hvis
    /// e-posten ikke var hentet ennå da du trykket Videresend.
    var forwardSource: MailItem?
    var forwardAttachmentsLoaded = false
    /// Svar: e-posten det svares på, og gjøremålet som hukes av når svaret er sendt (Tor 1.12.2026)
    var replyItem: MailItem?
    var completeTaskID: String?
    /// «Påminn meg hvis ingen svarer» innen dette tidspunktet (Tor 2.12.2026)
    var followUp: Date?
    /// «Send og arkiver»: samtalen det svares på, arkiveres når svaret er sendt
    var archiveAfterSend = false
    /// Formatert tekst (fet, kursiv …). Av som standard: ren tekst (Tor 2.12.2026)
    var richText = false
    /// HTML-utgaven av teksten når formatering er på
    var richHTML: String?
    /// Sitatet i et svar ligger utenfor teksten du skriver, og vises med en grønn strek under (som Spark),
    /// ikke som «>»-linjer (Tor 2.12.2026). Mottakeren får det som et vanlig sitat.
    var sitatHode: String?
    var sitat: String?
    var sitatHTML: String?

    /// Teksten som sendes som ren tekst: det du skrev + sitatet med «> » (standard for ren tekst)
    var fulltekst: String {
        guard let sitat, let sitatHode else { return body }
        let sitert = sitat.components(separatedBy: .newlines).map { "> " + $0 }.joined(separator: "\n")
        return body + "\n\n" + sitatHode + "\n" + sitert
    }

    /// HTML-utgaven som sendes: det du skrev, og sitatet i en blockquote med grønn strek. nil = bare ren tekst.
    var epostHTML: String? {
        let egen: String? = richText ? richHTML : nil
        guard let sitat, let sitatHode else { return egen }
        let tekst = egen ?? RikTekst.escape(body).replacingOccurrences(of: "\n", with: "<br>")
        // HTML fra originalen brukes når den ikke peker på bilder vi ikke sender med
        let innhold = sitatHTML.flatMap { $0.contains("cid:") ? nil : $0 }
            ?? "<div style=\"white-space: pre-wrap\">" + RikTekst.escape(sitat) + "</div>"
        return "<div style=\"font-family: -apple-system, Helvetica, Arial, sans-serif\">" + tekst + "</div><br>"
            + "<div style=\"color: #6b7280\">" + RikTekst.escape(sitatHode) + "</div>"
            + "<blockquote type=\"cite\" style=\"margin: 6px 0 0 0; padding-left: 12px; border-left: 3px solid #34c759\">"
            + innhold + "</blockquote>"
    }

    /// Åpner en lagret kladd for videre redigering
    static func fromDraft(_ item: MailItem, _ message: Message?) -> ComposeContext {
        var c = ComposeContext(accountID: item.accountID)
        c.to = MailItem.all(item.info.toAddresses).map(\.address).joined(separator: ", ")
        c.cc = MailItem.all(item.info.ccAddresses).map(\.address).joined(separator: ", ")
        c.subject = item.info.subject ?? ""
        c.body = bodyText(message)
        c.draft = item
        c.insertedSignature = ""
        c.accountResolved = true
        return c
    }

    static func new(accountID: UUID?) -> ComposeContext {
        ComposeContext(accountID: accountID)
    }

    static func reply(_ item: MailItem, _ message: Message?, all: Bool) -> ComposeContext {
        var c = ComposeContext(accountID: item.accountID)
        c.to = item.replyAddress?.address ?? item.senderAddress
        if all {
            // Uten deg selv og uten avsenderen (Tor 2.12.2026)
            c.cc = item.andreMottakere.map(\.address).joined(separator: ", ")
        }
        c.subject = prefixed("Sv: ", item.subject, skip: ["sv:", "re:", "svar:"])
        c.body = ""
        c.sitatHode = "\(DateText.long.string(from: item.date)) skrev \(item.senderName):"
        c.sitat = bodyText(message)
        c.sitatHTML = message?.htmlBody.flatMap { $0.isEmpty ? nil : $0 }
        c.inReplyTo = item.info.messageId
        c.references = (item.info.references ?? []) + [item.info.messageId].compactMap { $0 }
        c.replyItem = item
        return c
    }

    static func forward(_ item: MailItem, _ message: Message?) -> ComposeContext {
        var c = ComposeContext(accountID: item.accountID)
        c.subject = prefixed("Vs: ", item.subject, skip: ["vs:", "fw:", "fwd:"])
        c.body = """


        ---------- Videresendt e-post ----------
        Fra: \(item.senderName) <\(item.senderAddress)>
        Dato: \(DateText.long.string(from: item.date))
        Emne: \(item.subject)

        \(bodyText(message))
        """
        c.forwardSource = item
        if let message {
            c.attachments = forwardAttachments(message)
            c.forwardAttachmentsLoaded = true
        }
        return c
    }

    /// Vedleggene i e-posten som videresendes (ikke bilder som bare ligger inne i teksten)
    static func forwardAttachments(_ message: Message) -> [Attachment] {
        message.attachments.compactMap { part in
            if part.disposition?.lowercased() == "inline", part.contentId != nil, part.filename == nil { return nil }
            guard let data = part.decodedData() else { return nil }
            let type = part.contentType.split(separator: ";").first.map {
                String($0).trimmingCharacters(in: .whitespaces)
            } ?? "application/octet-stream"
            return Attachment(filename: part.suggestedFilename, mimeType: type, data: data)
        }
    }

    private static func prefixed(_ prefix: String, _ subject: String, skip: [String]) -> String {
        let lower = subject.lowercased()
        return skip.contains(where: { lower.hasPrefix($0) }) ? subject : prefix + subject
    }

    private static func bodyText(_ message: Message?) -> String {
        guard let message else { return "" }
        return message.textBody.map(RenTekst.ryddet) ?? message.htmlBody.map(HTMLText.plain) ?? ""
    }

}

/// Hvor en kladd ligger på serveren
struct DraftRef: Codable, Hashable, Sendable {
    var accountID: UUID
    var uid: UInt32
    var folder: String
}

/// «Legg ved»-ord i teksten du har skrevet selv (ikke i sitatet) – til advarselen om manglende vedlegg (Tor 1.12.2026)
enum AttachmentHint {
    private static let words = ["vedlagt", "vedlegg", "vedlegger", "legger ved", "lagt ved", "ligger ved", "følger ved",
                                "se ved", "attached", "attachment", "attaching", "enclosed", "bifogad", "bilaga"]

    static func mentions(subject: String, body: String, signature: String?) -> Bool {
        var own = body
        if let sig = signature, !sig.isEmpty { own = own.replacingOccurrences(of: sig, with: "") }
        // Bare det du har skrevet: kutt ved sitatet eller den videresendte e-posten
        for marker in ["---------- Videresendt e-post ----------", "\n> "] {
            if let r = own.range(of: marker) { own = String(own[..<r.lowerBound]) }
        }
        if let r = own.range(of: #"\n[^\n]* skrev [^\n]*:\n"#, options: .regularExpression) {
            own = String(own[..<r.lowerBound])
        }
        let text = (subject + " " + own).lowercased()
        return words.contains { text.contains($0) }
    }
}

/// Forslagene i «Send senere» (Tor 1.12.2026), som i Spark og Apple Mail
enum SendLater {
    struct Choice { let title: String; let icon: String; let date: Date }

    static func choices(now: Date = Date()) -> [Choice] {
        let cal = Calendar.current
        func at(_ day: Date, _ hour: Int) -> Date { cal.date(bySettingHour: hour, minute: 0, second: 0, of: day) ?? day }
        let f = DateFormatter()
        f.locale = Locale(identifier: "nb_NO")
        f.dateFormat = "EEEE HH:mm"
        var list: [Choice] = [Choice(title: "Om 1 time", icon: "clock", date: now.addingTimeInterval(3600))]
        let evening = at(now, 18)
        if evening.timeIntervalSince(now) > 3600 { list.append(Choice(title: "I kveld kl. 18", icon: "moon", date: evening)) }
        if let tomorrow = cal.date(byAdding: .day, value: 1, to: now) {
            list.append(Choice(title: "I morgen kl. 08", icon: "sunrise", date: at(tomorrow, 8)))
        }
        // Mandag morgen (neste mandag, ikke i morgen)
        if let monday = cal.nextDate(after: cal.date(byAdding: .day, value: 1, to: now) ?? now,
                                     matching: DateComponents(weekday: 2), matchingPolicy: .nextTime) {
            let d = at(monday, 8)
            list.append(Choice(title: f.string(from: d).capitalized, icon: "calendar", date: d))
        }
        return list
    }

    static func defaultCustom() -> Date {
        let cal = Calendar.current
        let tomorrow = cal.date(byAdding: .day, value: 1, to: Date()) ?? Date()
        return cal.date(bySettingHour: 8, minute: 0, second: 0, of: tomorrow) ?? tomorrow
    }
}
