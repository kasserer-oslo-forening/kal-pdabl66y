import Foundation
import SwiftMail

/// Kladder som lagres på telefonen mens du skriver (hvert par sekunder), så ingenting går tapt
/// om appen lukkes, telefonen går tom for strøm eller du er uten nett (fra 0.24).
/// - Drepes appen mens skrivevinduet er åpent, åpnes kladden igjen neste gang Brev starter.
/// - «Lagre kladd» uten nett: kladden blir liggende her og lagres i Kladd på serveren når nettet er tilbake.
struct LocalDraft: Codable, Identifiable, Sendable {
    var id: UUID
    var accountID: UUID?
    var to: String
    var cc: String
    var bcc: String?
    var subject: String
    var body: String
    var inReplyTo: String?
    var references: [String]
    var draft: MailItem?
    var draftRef: DraftRef?
    var insertedSignature: String?
    var updated: Date
    /// Skal lagres i Kladd på serveren når nettet er tilbake
    var saveToServer: Bool?
    var sitatHode: String?
    var sitat: String?
    var sitatHTML: String?

    init(_ c: ComposeContext) {
        id = c.draftKey
        accountID = c.accountID
        to = c.to; cc = c.cc; bcc = c.bcc; subject = c.subject; body = c.body
        inReplyTo = c.inReplyTo?.description
        references = c.references.map(\.description)
        draft = c.draft
        draftRef = c.draftRef
        insertedSignature = c.insertedSignature
        sitatHode = c.sitatHode; sitat = c.sitat; sitatHTML = c.sitatHTML
        updated = Date()
    }

    var context: ComposeContext {
        var c = ComposeContext(accountID: accountID)
        c.draftKey = id
        c.to = to; c.cc = cc; c.bcc = bcc ?? ""; c.subject = subject; c.body = body
        c.inReplyTo = inReplyTo.flatMap { MessageID($0) }
        c.references = references.compactMap { MessageID($0) }
        c.draft = draft
        c.draftRef = draftRef
        c.insertedSignature = insertedSignature
        c.sitatHode = sitatHode; c.sitat = sitat; c.sitatHTML = sitatHTML
        c.accountResolved = true
        return c
    }

    /// Samme oppbygging som skrivevinduet
    func email(from account: Account) -> Email {
        let split: (String) -> [String] = { text in
            text.split(whereSeparator: { $0 == "," || $0 == ";" || $0.isWhitespace }).map(String.init).filter { $0.contains("@") }
        }
        var email = Email(
            sender: EmailAddress(name: account.displayName.isEmpty ? nil : account.displayName, address: account.email),
            recipients: split(to).map { EmailAddress(address: $0) },
            ccRecipients: split(cc).map { EmailAddress(address: $0) },
            bccRecipients: split(bcc ?? "").map { EmailAddress(address: $0) },
            subject: subject,
            textBody: context.fulltekst,
            htmlBody: context.epostHTML
        )
        var headers: [String: String] = [:]
        if let inReplyTo { headers["In-Reply-To"] = inReplyTo }
        if !references.isEmpty { headers["References"] = references.joined(separator: " ") }
        if !headers.isEmpty { email.additionalHeaders = headers }
        return email
    }
}

enum LocalDrafts {
    private static var fileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("brev-kladder-lokal.json")
    }

    static func all() -> [LocalDraft] {
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        return (try? JSONDecoder().decode([LocalDraft].self, from: data)) ?? []
    }

    private static func write(_ list: [LocalDraft]) {
        if let data = try? JSONEncoder().encode(list) {
            try? data.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }

    static func save(_ d: LocalDraft) {
        var list = all().filter { $0.id != d.id }
        list.append(d)
        write(list)
    }

    static func remove(_ id: UUID) {
        let list = all()
        guard list.contains(where: { $0.id == id }) else { return }
        write(list.filter { $0.id != id })
    }

    static func markForServer(_ id: UUID) {
        var list = all()
        guard let i = list.firstIndex(where: { $0.id == id }) else { return }
        list[i].saveToServer = true
        write(list)
    }
}
