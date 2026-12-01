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
            let others = (MailItem.all(item.info.toAddresses) + MailItem.all(item.info.ccAddresses))
                .map(\.address)
                .filter { $0.caseInsensitiveCompare(c.to) != .orderedSame }
            c.cc = others.joined(separator: ", ")
        }
        c.subject = prefixed("Sv: ", item.subject, skip: ["sv:", "re:", "svar:"])
        c.body = "\n\n" + quote(item, message)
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
        return message.textBody ?? message.htmlBody.map(HTMLText.plain) ?? ""
    }

    private static func quote(_ item: MailItem, _ message: Message?) -> String {
        let intro = "\(DateText.long.string(from: item.date)) skrev \(item.senderName):"
        let quoted = bodyText(message)
            .components(separatedBy: .newlines)
            .map { "> " + $0 }
            .joined(separator: "\n")
        return intro + "\n" + quoted
    }
}
