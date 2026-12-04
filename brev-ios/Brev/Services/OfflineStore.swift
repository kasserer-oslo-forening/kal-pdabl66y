import Foundation
import CryptoKit
import SwiftMail

/// Hele e-poster lagret på telefonen, så de kan leses og besvares uten nett.
/// Ligger i Application Support (slettes ikke av iOS), utenfor iCloud-sikkerhetskopi.
/// Vedleggene ligger som egne filer ved siden av e-posten (`<hash>-<n>.bin`), ikke inne i JSON-en,
/// så store PDF-er ikke må leses inn på nytt hver gang lista lagres (fra 0.24).
/// E-poster som ikke er åpnet på 60 dager slettes fra telefonen. E-poster der du har åpnet et vedlegg,
/// beholdes i ett år etter at du sist åpnet dem (merket med `<hash>.behold`).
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

    private static func hash(_ id: String) -> String {
        SHA256.hash(data: Data(id.utf8)).map { String(format: "%02x", $0) }.joined()
    }
    private static func url(_ id: String) -> URL { folder.appendingPathComponent(hash(id) + ".json") }
    private static func partURL(_ id: String, _ n: Int) -> URL { folder.appendingPathComponent(hash(id) + "-\(n).bin") }
    private static func keepURL(_ id: String) -> URL { folder.appendingPathComponent(hash(id) + ".behold") }

    static func has(_ id: String) -> Bool { FileManager.default.fileExists(atPath: url(id).path) }

    static func load(_ id: String) -> Message? {
        guard let data = try? Data(contentsOf: url(id)),
              let stored = try? JSONDecoder().decode(Message.self, from: data) else { return nil }
        // «Sist åpnet» = endringsdatoen, så det du leser ikke ryddes bort
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url(id).path)
        var parts = stored.parts
        for i in parts.indices where parts[i].data == nil {
            if let bin = try? Data(contentsOf: partURL(id, i), options: .mappedIfSafe) { parts[i].data = bin }
        }
        return Message(header: stored.header, parts: parts)
    }

    static func save(_ message: Message, id: String) {
        let target = url(id)
        Task.detached(priority: .utility) {
            var parts = message.parts
            for i in parts.indices {
                guard let d = parts[i].data, d.count > 32_000 else { continue }
                if (try? d.write(to: partURL(id, i), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])) != nil {
                    parts[i].data = nil
                }
            }
            if let data = try? JSONEncoder().encode(Message(header: message.header, parts: parts)) {
                try? data.write(to: target, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            }
        }
    }

    // MARK: E-posten med bildene lagret inni (Tor 1.12.2026: «den bør aldri se sånn ut»)
    private static func htmlURL(_ id: String) -> URL { folder.appendingPathComponent(hash(id) + "-bilder.html") }

    /// HTML-en med bildene lagt inn (data:), så e-posten ser riktig ut uten dekning
    static func inlinedHTML(_ id: String) -> String? {
        try? String(contentsOf: htmlURL(id), encoding: .utf8)
    }

    static func hasInlinedHTML(_ id: String) -> Bool { FileManager.default.fileExists(atPath: htmlURL(id).path) }

    static func saveInlinedHTML(_ html: String, id: String) {
        try? Data(html.utf8).write(to: htmlURL(id), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    /// Du har åpnet et vedlegg: behold e-posten (og vedleggene) på telefonen i ett år.
    static func keep(_ id: String) {
        FileManager.default.createFile(atPath: keepURL(id).path, contents: Data(),
                                       attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: keepURL(id).path)
    }

    /// Plass e-postene og vedleggene tar på telefonen (vises i Innstillinger)
    static func usedBytes() -> Int64 {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }
    }

    /// Sletter e-poster som ikke er åpnet eller hentet på 60 dager (ett år hvis du har åpnet et vedlegg i dem)
    static func prune() {
        Task.detached(priority: .background) {
            let fm = FileManager.default
            let now = Date()
            let files = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
            func modified(_ u: URL) -> Date? { (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate }
            for json in files where json.pathExtension == "json" {
                let base = json.deletingPathExtension().lastPathComponent
                let keep = folder.appendingPathComponent(base + ".behold")
                let kept = fm.fileExists(atPath: keep.path)
                let last = max(modified(json) ?? .distantPast, kept ? (modified(keep) ?? .distantPast) : .distantPast)
                let limit: TimeInterval = (kept ? 365 : 60) * 86400
                guard now.timeIntervalSince(last) > limit else { continue }
                for f in files where f.lastPathComponent.hasPrefix(base) { try? fm.removeItem(at: f) }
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
    /// Vedleggene ligger som egne filer (`brev-utboks-vedlegg/`), ikke inne i utboks-fila (fra 0.24)
    var attachmentFiles: [StoredAttachment]?
    /// Eldre utbokser hadde vedleggene her
    var attachments: [Attachment]?
    var headers: [String: String]?
    /// Fast Message-ID, satt når e-posten legges i utboksen. Brukes til å se om den allerede er sendt
    /// før et nytt forsøk, så den ikke sendes to ganger (fra 0.24).
    var messageID: String?
    /// SMTP-serveren har tatt imot e-posten. Det som eventuelt gjenstår, er kopien i Sendt.
    var delivered: Bool?
    /// Kladden som skal slettes når e-posten er sendt
    var draftUID: UInt32?
    var draftFolder: String?
    /// Gjøremål som hukes av når e-posten er levert (svar på en e-post med gjøremål)
    var completesTaskID: String?
    /// Et svar på en e-post (ikke ny e-post eller videresending): gir poeng
    var erSvar: Bool {
        guard let h = headers, h.keys.contains(where: { $0.lowercased() == "in-reply-to" }) else { return false }
        let s = subject.lowercased()
        return !(s.hasPrefix("fwd:") || s.hasPrefix("vs:") || s.hasPrefix("fw:"))
    }
    var created = Date()
    /// Angre-fasen: sendes ikke før dette tidspunktet (lagret, så den sendes også om appen drepes)
    var sendAfter: Date?
    /// «Send senere»: sendAfter er tidspunktet du valgte, ikke angrefristen (Tor 1.12.2026)
    var scheduled: Bool?
    /// Lastet opp til serveren (brev_planlagt): serveren sender, ikke telefonen (Tor 2.12.2026)
    var serverID: UUID?
    var lastError: String?
    var attempts = 0
    /// Stoppet av en feil som ikke går over av seg selv (ugyldig adresse, avvist av serveren). Prøves ikke
    /// igjen før du retter den eller trykker «Send nå» (Tor 2.12.2026).
    var holdt: Bool?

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
        var h = email.additionalHeaders ?? [:]
        let existing = h.first { $0.key.caseInsensitiveCompare("Message-ID") == .orderedSame }?.value
        let domain = email.sender.address.split(separator: "@").last.map(String.init) ?? "brev.local"
        let mid = existing ?? "<\(UUID().uuidString.lowercased())@\(domain)>"
        if existing == nil { h["Message-ID"] = mid }
        headers = h
        messageID = mid
        draftUID = draft?.uid
        draftFolder = draft?.folder
        let stored = email.attachments?.enumerated().map { n, a in StoredAttachment(a, entry: id, index: n) }
        if let stored, stored.allSatisfy({ FileManager.default.fileExists(atPath: $0.url.path) }) {
            attachmentFiles = stored
        } else {
            attachments = email.attachments   // kunne ikke skrive filene: behold vedleggene i utboks-fila
        }
    }

    var email: Email {
        let files = attachmentFiles?.compactMap(\.attachment)
        var e = Email(sender: sender, recipients: recipients, ccRecipients: cc, bccRecipients: bcc,
                      subject: subject, textBody: textBody, htmlBody: htmlBody, attachments: files ?? attachments)
        e.additionalHeaders = headers
        return e
    }

    /// Sletter vedleggsfilene (når e-posten er sendt eller slettet fra utboksen)
    func removeFiles() {
        attachmentFiles?.forEach { try? FileManager.default.removeItem(at: $0.url) }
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
    /// Angre-fristen: utføres ikke før dette (lagret, så den utføres selv om appen drepes)
    var notBefore: Date?
    /// Message-ID, så samme e-post kan arkiveres i de andre kontoene også
    var messageID: String?

    var isReady: Bool { (notBefore ?? .distantPast) <= Date() }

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


/// Et vedlegg i utboksen, lagret som egen fil.
struct StoredAttachment: Codable, Sendable {
    var filename: String
    var mimeType: String
    var contentID: String?
    var isInline: Bool
    var file: String

    static let folder: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("brev-utboks-vedlegg", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    var url: URL { Self.folder.appendingPathComponent(file) }

    init(_ a: Attachment, entry: UUID, index: Int) {
        filename = a.filename; mimeType = a.mimeType; contentID = a.contentID; isInline = a.isInline
        file = "\(entry.uuidString)-\(index)"
        try? a.data.write(to: Self.folder.appendingPathComponent(file),
                          options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    var attachment: Attachment? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        return Attachment(filename: filename, mimeType: mimeType, data: data, contentID: contentID, isInline: isInline)
    }
}


/// E-post som kom med et varsel: overskriften lagres når varselet kommer, så trykk på varselet
/// åpner e-posten med en gang, også etter at iOS har avsluttet Brev (Tor 4.12.2026).
/// Bare de siste 30 beholdes.
enum VarselDisk {
    private static let folder: URL = {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("brev-varsler", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    private static func url(_ id: String) -> URL {
        folder.appendingPathComponent(SHA256.hash(data: Data(id.utf8)).map { String(format: "%02x", $0) }.joined() + ".json")
    }

    private struct Lagret: Codable { let accountID: UUID; let info: MessageInfo }

    static func lagre(_ item: MailItem) {
        guard let data = try? JSONEncoder().encode(Lagret(accountID: item.accountID, info: item.info)) else { return }
        try? data.write(to: url(item.id), options: .atomic)
        rydd()
    }

    static func hent(_ id: String) -> MailItem? {
        guard let data = try? Data(contentsOf: url(id)),
              let lagret = try? JSONDecoder().decode(Lagret.self, from: data),
              let item = MailItem(accountID: lagret.accountID, info: lagret.info), item.id == id else { return nil }
        return item
    }

    private static func rydd() {
        let fm = FileManager.default
        guard let filer = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey]),
              filer.count > 30 else { return }
        let sortert = filer.sorted {
            let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return a > b
        }
        for gammel in sortert.dropFirst(30) { try? fm.removeItem(at: gammel) }
    }
}
