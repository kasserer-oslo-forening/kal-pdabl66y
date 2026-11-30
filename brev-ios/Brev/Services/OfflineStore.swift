import Foundation
import CryptoKit
import SwiftMail

/// Hele e-poster lagret på telefonen, så de kan leses og besvares uten nett.
/// Ligger i Application Support (slettes ikke av iOS), utenfor iCloud-sikkerhetskopi.
enum BodyDisk {
    private static let folder: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        var dir = base.appendingPathComponent("brev-eposter", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? dir.setResourceValues(values)
        return dir
    }()

    private static func url(_ id: String) -> URL {
        let hash = SHA256.hash(data: Data(id.utf8)).map { String(format: "%02x", $0) }.joined()
        return folder.appendingPathComponent(hash + ".json")
    }

    static func has(_ id: String) -> Bool { FileManager.default.fileExists(atPath: url(id).path) }

    static func load(_ id: String) -> Message? {
        guard let data = try? Data(contentsOf: url(id)) else { return nil }
        return try? JSONDecoder().decode(Message.self, from: data)
    }

    static func save(_ message: Message, id: String) {
        let target = url(id)
        Task.detached(priority: .utility) {
            if let data = try? JSONEncoder().encode(message) {
                try? data.write(to: target, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            }
        }
    }

    /// Sletter e-poster som ikke er åpnet eller hentet på 60 dager
    static func prune() {
        Task.detached(priority: .background) {
            let cutoff = Date().addingTimeInterval(-60 * 86400)
            let files = (try? FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
            for file in files {
                let date = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
                if let date, date < cutoff { try? FileManager.default.removeItem(at: file) }
            }
        }
    }
}

/// En e-post i utboksen: lagret på telefonen til den er sendt (overlever at appen lukkes).
struct OutboxEntry: Codable, Identifiable, Sendable {
    var id = UUID()
    var accountID: UUID
    var sender: EmailAddress
    var recipients: [EmailAddress]
    var cc: [EmailAddress]
    var bcc: [EmailAddress]
    var subject: String
    var textBody: String
    var htmlBody: String?
    var attachments: [Attachment]?
    var headers: [String: String]?
    /// Kladden som skal slettes når e-posten er sendt
    var draftUID: UInt32?
    var draftFolder: String?
    var created = Date()
    /// Angre-fasen: sendes ikke før dette tidspunktet (lagret, så den sendes også om appen drepes)
    var sendAfter: Date?
    var lastError: String?
    var attempts = 0

    var isReady: Bool { (sendAfter ?? .distantPast) <= Date() }

    init(_ email: Email, accountID: UUID, draft: MailItem?) {
        self.accountID = accountID
        sender = email.sender
        recipients = email.recipients
        cc = email.ccRecipients
        bcc = email.bccRecipients
        subject = email.subject
        textBody = email.textBody
        htmlBody = email.htmlBody
        attachments = email.attachments
        headers = email.additionalHeaders
        draftUID = draft?.uid
        draftFolder = draft?.folder
    }

    var email: Email {
        var e = Email(sender: sender, recipients: recipients, ccRecipients: cc, bccRecipients: bcc,
                      subject: subject, textBody: textBody, htmlBody: htmlBody, attachments: attachments)
        e.additionalHeaders = headers
        return e
    }

    private static var fileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("brev-utboks.json")
    }

    static func loadAll() -> [OutboxEntry] {
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        return (try? JSONDecoder().decode([OutboxEntry].self, from: data)) ?? []
    }

    static func saveAll(_ list: [OutboxEntry]) {
        if let data = try? JSONEncoder().encode(list) {
            try? data.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }
}


/// Arkiver/slett/flytt som ikke kom fram til serveren (uten nett). Lagret på telefonen og
/// utført når nettet er tilbake. E-posten er borte fra lista med en gang.
struct PendingAction: Codable, Identifiable, Sendable {
    enum Kind: String, Codable, Sendable { case archive, trash, move }
    var id = UUID()
    var itemID: String
    var accountID: UUID
    var uid: UInt32
    var folder: String
    var kind: Kind
    var target: String?
    var created = Date()
    var attempts = 0

    private static var fileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("brev-handlinger.json")
    }

    static func loadAll() -> [PendingAction] {
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        return (try? JSONDecoder().decode([PendingAction].self, from: data)) ?? []
    }

    static func saveAll(_ list: [PendingAction]) {
        if let data = try? JSONEncoder().encode(list) {
            try? data.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }
}
