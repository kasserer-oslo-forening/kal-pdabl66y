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

    var id: String { "\(accountID.uuidString)-\(uid)" }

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
        if let n = s.name?.trimmingCharacters(in: CharacterSet(charactersIn: "\" ")), !n.isEmpty { return n }
        return s.address
    }

    var senderAddress: String { sender?.address ?? "" }

    /// Adressen et svar skal gå til (Reply-To hvis den finnes)
    var replyAddress: EmailAddress? {
        Self.firstAddress(info.replyToAddresses) ?? sender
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
