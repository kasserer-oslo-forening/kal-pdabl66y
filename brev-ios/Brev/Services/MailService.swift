import Foundation
import SwiftMail

enum MailError: LocalizedError {
    case missingPassword
    var errorDescription: String? {
        switch self {
        case .missingPassword: return "Passord mangler. Legg det inn under Innstillinger."
        }
    }
}

/// Snakker med én konto (IMAP for innboks, SMTP for sending).
/// Holder én IMAP-tilkobling åpen og kobler til på nytt hvis den har falt ut.
actor MailService {
    let account: Account
    private var imap: IMAPServer?

    init(account: Account) {
        self.account = account
    }

    // MARK: Tilkobling

    private func password() throws -> String {
        guard let p = Keychain.password(for: account.id), !p.isEmpty else { throw MailError.missingPassword }
        return p
    }

    private func connectedServer() async throws -> IMAPServer {
        if let imap { return imap }
        // Mobilnett og oppvåkning fra bakgrunnen gir ofte et tidsavbrudd første gang – prøv opptil tre ganger
        var server = IMAPServer(host: account.imapHost, port: account.imapPort)
        for attempt in 0..<3 {
            do {
                try await server.connect()
                break
            } catch {
                if attempt == 2 { throw error }
                try? await server.disconnect()
                try await Task.sleep(for: .seconds(attempt == 0 ? 1 : 3))
                server = IMAPServer(host: account.imapHost, port: account.imapPort)
            }
        }
        if account.usesGoogleLogin {
            let id = account.id
            let email = account.email
            let token = try await GoogleAuth.shared.accessToken(for: id)
            try await server.authenticateXOAUTH2(email: email, accessToken: token)
            await server.setXOAUTH2AccessTokenProvider(email: email) {
                try await GoogleAuth.shared.accessToken(for: id)
            }
        } else {
            try await server.login(username: account.username, password: try password())
        }
        _ = try? await server.listSpecialUseMailboxes()
        imap = server
        return server
    }

    /// Kjører en operasjon med INBOX valgt.
    private func inInbox<T>(_ operation: (IMAPServer, Mailbox.Selection) async throws -> T) async throws -> T {
        try await inMailbox("INBOX", operation)
    }

    // Én mappe-operasjon om gangen på tilkoblingen (Tor 2.12.2026). Uten dette kunne søkeindeksen velge
    // «Alle e-poster» midt i en innhenting av innboksen; «de 60 nyeste» ble da hentet fra feil mappe, og
    // innboksen viste gamle e-poster fra 2012/2023 som ikke kunne åpnes («No body structure received»).
    private var opptatt = false
    private var venter: [CheckedContinuation<Void, Never>] = []

    private func lås() async {
        if !opptatt { opptatt = true; return }
        await withCheckedContinuation { venter.append($0) }
    }

    private func låsOpp() {
        if venter.isEmpty { opptatt = false } else { venter.removeFirst().resume() }
    }

    /// Kjører en operasjon med en mappe valgt. Prøver én gang til med ny tilkobling hvis den feiler.
    private func inMailbox<T>(_ name: String, _ operation: (IMAPServer, Mailbox.Selection) async throws -> T) async throws -> T {
        await lås()
        defer { låsOpp() }
        do {
            let server = try await connectedServer()
            let selection = try await server.selectMailbox(name)
            return try await operation(server, selection)
        } catch MailError.missingPassword {
            throw MailError.missingPassword
        } catch GoogleAuthError.needsSignIn {
            throw GoogleAuthError.needsSignIn
        } catch {
            try? await imap?.disconnect()
            imap = nil
            let server = try await connectedServer()
            let selection = try await server.selectMailbox(name)
            return try await operation(server, selection)
        }
    }

    func disconnect() async {
        try? await imap?.disconnect()
        imap = nil
    }

    /// Brukes av «Test tilkobling» i innstillingene.
    func testConnection() async throws -> Int {
        await disconnect()
        let count = try await inInbox { _, selection in selection.messageCount }
        let smtp = SMTPServer(host: account.smtpHost, port: account.smtpPort)
        try await smtp.connect()
        try await loginSMTP(smtp)
        try? await smtp.disconnect()
        await disconnect()
        return count
    }

    private func loginSMTP(_ smtp: SMTPServer) async throws {
        if account.usesGoogleLogin {
            let token = try await GoogleAuth.shared.accessToken(for: account.id)
            try await smtp.authenticateXOAUTH2(email: account.email, accessToken: token)
        } else {
            try await smtp.login(username: account.username, password: try password())
        }
    }

    // MARK: Lese

    /// Gmails tråd-ID (X-GM-THRID) for e-post i innboksen, som tekst. Det er samme tall som står etter
    /// «thread-f:» i Gmail-lenker, og det er slik gjøremål fra den daglige kjøringen peker på e-posten.
    func gmailThreadIDs(uids: [UInt32]) async throws -> [UInt32: String] {
        guard account.kind == .gmail || account.imapHost.lowercased().contains("gmail"), !uids.isEmpty else { return [:] }
        return try await inInbox { server, _ in
            let attrs = try await server.fetchGmailAttributes(for: UIDSet(uids.map { UID($0) }))
            var result: [UInt32: String] = [:]
            for (uid, a) in attrs { result[uid.value] = String(a.threadID) }
            return result
        }
    }

    func fetchInbox(limit: Int = 60) async throws -> [MailItem] {
        let id = account.id
        return try await inInbox { server, selection in
            guard let latest = selection.latest(limit) else { return [] }
            let infos = try await server.fetchMessageInfosBulk(using: latest)
            return infos.compactMap { MailItem(accountID: id, info: $0) }
        }
    }

    /// Én e-post i innboksen (fra et push-varsel)
    func fetchInboxItem(uid: UInt32) async throws -> MailItem? {
        let id = account.id
        return try await inInbox { server, _ in
            let infos = try await server.fetchMessageInfosBulk(using: UIDSet(UID(uid)))
            return infos.first.flatMap { MailItem(accountID: id, info: $0) }
        }
    }

    /// Navnet på en spesialmappe hos denne kontoen (Gmail: «[Gmail]/Sent Mail» osv.)
    private var specialNames: [SpecialFolder: String] = [:]
    private var listedAll = false

    func folderName(_ folder: SpecialFolder) async throws -> String {
        if let known = specialNames[folder] { return known }
        let server = try await connectedServer()
        if !listedAll {
            _ = try? await server.listMailboxes()
            listedAll = true
        }
        let info: Mailbox.Info
        switch folder {
        case .drafts: info = try await server.draftsFolder
        case .sent: info = try await server.sentFolder
        case .archive: info = try await server.archiveFolder
        case .junk: info = try await server.junkFolder
        case .trash: info = try await server.trashFolder
        }
        specialNames[folder] = info.name
        return info.name
    }

    /// De nyeste e-postene i en spesialmappe
    func fetchFolder(_ folder: SpecialFolder, limit: Int = 50) async throws -> [MailItem] {
        let id = account.id
        let name = try await folderName(folder)
        return try await inMailbox(name) { server, selection in
            guard let latest = selection.latest(limit) else { return [] }
            let infos = try await server.fetchMessageInfosBulk(using: latest)
            return infos.compactMap { info -> MailItem? in
                var item = MailItem(accountID: id, info: info)
                item?.folder = name
                return item
            }
        }
    }

    /// Henter hele e-posten. Bruker BODY.PEEK, så den blir ikke merket som lest av seg selv.
    func fetchMessage(_ item: MailItem) async throws -> Message {
        do {
            return try await inMailbox(item.folder) { server, _ in
                try await server.fetchMessage(from: item.info)
            }
        } catch {
            // «No body structure received»: e-posten har fått ny plass (flyttet, arkivert, eller UID-en i
            // søkeindeksen er gammel). Finn den igjen på Message-ID i mappen, innboksen og arkivet (Tor 2.12.2026).
            guard let mid = item.info.messageId?.description, !mid.isEmpty else { throw error }
            var mapper = [item.folder, "INBOX"]
            if let arkiv = try? await folderName(.archive) { mapper.append(arkiv) }
            if let sendt = try? await folderName(.sent) { mapper.append(sendt) }
            var prøvd = Set<String>()
            for mappe in mapper where prøvd.insert(mappe).inserted {
                let funnet: Message? = try? await inMailbox(mappe) { server, _ in
                    let treff: UIDSet = try await server.search(criteria: [.header("Message-ID", mid)])
                    guard let uid = treff.toArray().last,
                          let info = try await server.fetchMessageInfosBulk(using: UIDSet(uid)).first else { return nil }
                    return try await server.fetchMessage(from: info)
                }
                if let funnet { return funnet }
            }
            throw error
        }
    }

    // MARK: Handlinger

    private func set(_ uid: UInt32) -> UIDSet { UIDSet(UID(uid)) }

    func setSeen(_ uid: UInt32, _ seen: Bool, in mailbox: String = "INBOX") async throws {
        try await inMailbox(mailbox) { server, _ in
            try await server.store(flags: [.seen], on: self.set(uid), operation: seen ? .add : .remove)
        }
    }

    func setFlagged(_ uid: UInt32, _ flagged: Bool, in mailbox: String = "INBOX") async throws {
        try await inMailbox(mailbox) { server, _ in
            try await server.store(flags: [.flagged], on: self.set(uid), operation: flagged ? .add : .remove)
        }
    }

    func archive(_ uid: UInt32, in mailbox: String = "INBOX") async throws {
        try await inMailbox(mailbox) { server, _ in
            let ids = self.set(uid)
            do {
                try await server.archive(messages: ids)
            } catch is UndefinedFolderError {
                // Serveren har ingen arkivmappe – lag «Archive» og flytt dit
                try? await server.createMailbox("Archive")
                try await server.store(flags: [.seen], on: ids, operation: .add)
                _ = try await server.move(messages: ids, to: "Archive")
            }
        }
    }

    /// Tilbake til innboksen fra arkivet. I Gmails «Alle e-poster» er arkiv bare en manglende
    /// innboks-etikett, så der kopieres e-posten til INBOX (gir etiketten tilbake); ellers flyttes den.
    func unarchive(_ uid: UInt32, in mailbox: String) async throws {
        let lower = mailbox.lowercased()
        let gmailAll = lower.contains("all mail") || lower.contains("alle e-poster") || lower.contains("all e-post")
        try await inMailbox(mailbox) { server, _ in
            if gmailAll {
                _ = try await server.copy(messages: self.set(uid), to: "INBOX")
            } else {
                _ = try await server.move(messages: self.set(uid), to: "INBOX")
            }
        }
    }

    func trash(_ uid: UInt32, in mailbox: String = "INBOX") async throws {
        try await inMailbox(mailbox) { server, _ in
            try await server.moveToTrash(messages: self.set(uid))
        }
    }

    func move(_ uid: UInt32, to folder: String, in mailbox: String = "INBOX") async throws {
        try await inMailbox(mailbox) { server, _ in
            _ = try await server.move(messages: self.set(uid), to: folder)
        }
    }

    /// Mappene på serveren (for «Flytt til» og regler)
    func folders() async throws -> [String] {
        try await inInbox { server, _ in
            try await server.listMailboxes()
                .filter { $0.isSelectable && $0.name.uppercased() != "INBOX" }
                .map(\.name)
                .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        }
    }

    // MARK: Søk

    /// Søker på serveren i én mappe. Gir de nyeste treffene (maks `limit`).
    func search(_ query: MailSearchQuery, in mailbox: String, limit: Int = 60) async throws -> [MailItem] {
        let id = account.id
        return try await inMailbox(mailbox) { server, _ in
            let found: UIDSet = try await server.search(criteria: query.criteria)
            let newest = Array(found.toArray().suffix(limit))
            guard !newest.isEmpty else { return [] }
            let infos = try await server.fetchMessageInfosBulk(using: UIDSet(newest))
            return infos.compactMap { info -> MailItem? in
                var item = MailItem(accountID: id, info: info)
                item?.folder = mailbox
                return item
            }
        }
    }

    /// Overskriftene til all e-post i en mappe siden en dato (til søkeindeksen på telefonen)
    func recent(in mailbox: String, since: Date, limit: Int = 4000) async throws -> [MailItem] {
        let id = account.id
        return try await inMailbox(mailbox) { server, _ in
            let found: UIDSet = try await server.search(criteria: [.since(since)])
            let newest = Array(found.toArray().suffix(limit))
            guard !newest.isEmpty else { return [] }
            var out: [MailItem] = []
            // I biter, så én stor mappe ikke gir ett enormt svar
            for start in stride(from: 0, to: newest.count, by: 400) {
                let chunk = Array(newest[start..<min(start + 400, newest.count)])
                let infos = try await server.fetchMessageInfosBulk(using: UIDSet(chunk))
                out += infos.compactMap { info -> MailItem? in
                    var item = MailItem(accountID: id, info: info)
                    item?.folder = mailbox
                    return item
                }
            }
            return out
        }
    }

    /// Mappene et søk i «alle mapper» går gjennom (Gmail: «Alle e-poster» dekker alt)
    func allSearchMailboxes() async -> [String] {
        if account.kind == .gmail, let all = try? await folderName(.archive) { return [all] }
        var names = ["INBOX"]
        for folder in [SpecialFolder.sent, .archive, .drafts] {
            if let name = try? await folderName(folder), !names.contains(name) { names.append(name) }
        }
        return names
    }

    // MARK: Kladd

    /// Lagrer en kladd i Kladd-mappen. Returnerer ingenting; gammel kladd slettes av den som kaller.
    func saveDraft(_ email: Email) async throws {
        let name = try await folderName(.drafts)
        try await inMailbox(name) { server, _ in
            _ = try await server.append(email: email, to: name, flags: [.draft, .seen])
        }
    }

    /// Sletter en kladd helt (kladder skal ikke i papirkurven)
    func deleteDraft(_ uid: UInt32, in mailbox: String) async throws {
        try await inMailbox(mailbox) { server, _ in
            let ids = self.set(uid)
            try await server.store(flags: [.deleted], on: ids, operation: .add)
            try await server.expunge(messages: ids)
        }
    }

    // MARK: Sende

    func send(_ email: Email) async throws {
        try await deliver(email)
        if !account.serverSavesSent { try? await saveSentCopy(email) }
    }

    /// Sender e-posten med SMTP (uten kopi i Sendt)
    func deliver(_ email: Email) async throws {
        let smtp = SMTPServer(host: account.smtpHost, port: account.smtpPort)
        try await smtp.connect()
        try await loginSMTP(smtp)
        _ = try await smtp.sendEmail(email)
        try? await smtp.disconnect()
    }

    /// Legger en kopi i Sendt, så den vises der i andre e-postprogrammer også (Gmail gjør det selv)
    func saveSentCopy(_ email: Email) async throws {
        if let mid = email.additionalHeaders?.first(where: { $0.key.caseInsensitiveCompare("Message-ID") == .orderedSame })?.value,
           (try? await sentContains(messageID: mid)) == true { return }
        let sent = try await folderName(.sent)
        try await inInbox { server, _ in
            _ = try await server.append(email: email, to: sent, flags: [.seen])
        }
    }

    /// E-poster i innboksen med en av disse Message-ID-ene (kopien til deg selv, se EgenKopi)
    func inboxUIDs(messageIDs: [String]) async throws -> [UInt32] {
        guard var criteria = messageIDs.first.map({ SearchCriteria.header("Message-ID", $0) }) else { return [] }
        for mid in messageIDs.dropFirst() { criteria = .or(criteria, .header("Message-ID", mid)) }
        return try await inInbox { server, _ in
            let found: UIDSet = try await server.search(criteria: [criteria])
            return found.toArray().map(\.value)
        }
    }

    /// Hvilke av disse Message-ID-ene finnes i mappen? Spør 20 om gangen og leser svarenes Message-ID.
    func messageIDs(present mids: [String], in mailbox: String) async throws -> Set<String> {
        var found: Set<String> = []
        var start = 0
        while start < mids.count {
            let part = Array(mids[start..<min(start + 20, mids.count)])
            start += 20
            var criteria = SearchCriteria.header("Message-ID", part[0])
            for mid in part.dropFirst() { criteria = .or(criteria, .header("Message-ID", mid)) }
            let ids: [String] = try await inMailbox(mailbox) { server, _ in
                let uids: UIDSet = try await server.search(criteria: [criteria])
                guard !uids.isEmpty else { return [] }
                return try await server.fetchMessageInfosBulk(using: uids).compactMap { $0.messageId?.description }
            }
            found.formUnion(ids)
        }
        return found
    }

    /// Arkiverer flere e-poster på én gang (én IMAP-kommando for hele bunken)
    func archive(uids: [UInt32], in mailbox: String = "INBOX") async throws {
        guard !uids.isEmpty else { return }
        try await inMailbox(mailbox) { server, _ in
            let ids = UIDSet(uids.map { UID($0) })
            do {
                try await server.archive(messages: ids)
            } catch is UndefinedFolderError {
                try? await server.createMailbox("Archive")
                try await server.store(flags: [.seen], on: ids, operation: .add)
                _ = try await server.move(messages: ids, to: "Archive")
            }
        }
    }

    /// Sletter flere e-poster på én gang (regler, Tor 2.12.2026)
    func trash(uids: [UInt32], in mailbox: String = "INBOX") async throws {
        guard !uids.isEmpty else { return }
        try await inMailbox(mailbox) { server, _ in
            try await server.moveToTrash(messages: UIDSet(uids.map { UID($0) }))
        }
    }

    /// Flytter flere e-poster på én gang
    func move(uids: [UInt32], to folder: String, in mailbox: String = "INBOX") async throws {
        guard !uids.isEmpty else { return }
        try await inMailbox(mailbox) { server, _ in
            _ = try await server.move(messages: UIDSet(uids.map { UID($0) }), to: folder)
        }
    }

    /// Merker flere e-poster som lest/ulest på én gang
    func setSeen(uids: [UInt32], _ seen: Bool, in mailbox: String = "INBOX") async throws {
        guard !uids.isEmpty else { return }
        try await inMailbox(mailbox) { server, _ in
            try await server.store(flags: [.seen], on: UIDSet(uids.map { UID($0) }), operation: seen ? .add : .remove)
        }
    }

    /// Ligger en e-post med denne Message-ID-en i Sendt? Brukes før et nytt sendeforsøk.
    func sentContains(messageID: String) async throws -> Bool {
        let sent = try await folderName(.sent)
        return try await inMailbox(sent) { server, _ in
            let found: UIDSet = try await server.search(criteria: [.header("Message-ID", messageID)])
            return !found.toArray().isEmpty
        }
    }
}
