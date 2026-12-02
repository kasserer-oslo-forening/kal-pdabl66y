import Foundation
import SwiftMail

/// Én e-post i innboksen (bare hodet – selve innholdet hentes ved behov).
struct MailItem: Identifiable, Hashable, Sendable {
    let accountID: UUID
    let uid: UInt32
    let info: MessageInfo
    var preview: String?
    var isSeen: Bool
    var isFlagged: Bool
    /// IMAP-mappen e-posten ligger i (INBOX for innboksen)
    var folder: String = "INBOX"

    /// Innboksen beholder den gamle ID-en (varsler og hurtigbuffer bruker den)
    var id: String {
        folder == "INBOX" ? "\(accountID.uuidString)-\(uid)" : "\(accountID.uuidString)-\(folder)-\(uid)"
    }

    /// Mottakerne, til Sendt og Kladd
    var recipientName: String {
        let list = Self.all(info.toAddresses)
        guard let first = list.first else { return "(Ingen mottaker)" }
        let shown = NameBook.display(first)
        return list.count > 1 ? "\(shown) +\(list.count - 1)" : shown
    }

    init?(accountID: UUID, info: MessageInfo) {
        guard let uid = info.uid else { return nil }
        self.accountID = accountID
        self.uid = uid.value
        self.info = info
        self.isSeen = info.flags.contains { if case .seen = $0 { return true } else { return false } }
        self.isFlagged = info.flags.contains { if case .flagged = $0 { return true } else { return false } }
    }

    var subject: String {
        let s = info.subject?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return s.isEmpty ? "(Uten emne)" : s
    }

    var date: Date { info.date ?? info.internalDate ?? .distantPast }

    var sender: EmailAddress? { Self.firstAddress(info.fromAddresses) }

    var senderName: String {
        guard let s = sender else { return Self.describe(info.fromAddresses.first) ?? "Ukjent" }
        if let own = NameBook.name(for: s.address) { return own }
        if let n = s.name?.trimmingCharacters(in: CharacterSet(charactersIn: "\" ")), !n.isEmpty { return n }
        return s.address
    }

    var senderAddress: String { sender?.address ?? "" }

    /// Adressen et svar skal gå til (Reply-To hvis den finnes)
    var replyAddress: EmailAddress? {
        Self.firstAddress(info.replyToAddresses) ?? sender
    }

    /// Dine egne adresser (alle kontoene), så «Svar alle» ikke tar med deg selv (Tor 2.12.2026).
    /// Settes av AccountStore når kontolista endres.
    nonisolated(unsafe) static var egneAdresser: Set<String> = []

    /// Andre mottakere enn avsenderen og deg selv. Tom = «Svar alle» er det samme som «Svar».
    var andreMottakere: [EmailAddress] {
        let avsender = (replyAddress?.address ?? senderAddress).lowercased()
        var sett = Set<String>()
        return (Self.all(info.toAddresses) + Self.all(info.ccAddresses)).filter { a in
            let x = a.address.lowercased()
            guard x != avsender, !Self.egneAdresser.contains(x), !sett.contains(x) else { return false }
            sett.insert(x)
            return true
        }
    }

    /// Kopi-mottakerne, til overskriften
    var ccLine: String {
        Self.all(info.ccAddresses).map { $0.name ?? $0.address }.joined(separator: ", ")
    }

    var toLine: String {
        Self.all(info.toAddresses).map { $0.name ?? $0.address }.joined(separator: ", ")
    }

    static func firstAddress(_ list: [AddressListEntry]) -> EmailAddress? {
        all(list).first
    }

    static func all(_ list: [AddressListEntry]) -> [EmailAddress] {
        list.flatMap { entry -> [EmailAddress] in
            switch entry {
            case .mailbox(let a): return [a]
            case .group(_, let members): return members
            case .invalid: return []
            }
        }
    }

    private static func describe(_ entry: AddressListEntry?) -> String? {
        switch entry {
        case .mailbox(let a): return a.name ?? a.address
        case .group(let name, _): return name
        case .invalid(let s): return s
        case .none: return nil
        }
    }

    static func == (a: MailItem, b: MailItem) -> Bool {
        a.id == b.id && a.isSeen == b.isSeen && a.isFlagged == b.isFlagged && a.preview == b.preview
    }

    func hash(into h: inout Hasher) { h.combine(id) }
}

/// Lagres på disk, så lista vises med en gang neste gang appen åpnes
extension MailItem: Codable {}
