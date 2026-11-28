import Foundation
import SwiftMail

// MARK: Betingelser (brukes av både regler og filtre)

enum RuleField: String, Codable, CaseIterable, Identifiable, Sendable {
    case from, to, subject, anywhere
    var id: String { rawValue }
    var title: String {
        switch self {
        case .from: return "Fra"
        case .to: return "Til/kopi"
        case .subject: return "Emne"
        case .anywhere: return "Hvor som helst"
        }
    }
}

enum RuleOperator: String, Codable, CaseIterable, Identifiable, Sendable {
    case contains, notContains, equals, startsWith, endsWith
    var id: String { rawValue }
    var title: String {
        switch self {
        case .contains: return "inneholder"
        case .notContains: return "inneholder ikke"
        case .equals: return "er nøyaktig"
        case .startsWith: return "begynner med"
        case .endsWith: return "slutter med"
        }
    }
}

struct RuleCondition: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var field: RuleField = .from
    var op: RuleOperator = .contains
    var value: String = ""

    func matches(_ item: MailItem) -> Bool {
        let needle = value.trimmingCharacters(in: .whitespaces).lowercased()
        guard !needle.isEmpty else { return false }
        let haystacks = texts(for: item).map { $0.lowercased() }
        switch op {
        case .contains: return haystacks.contains { $0.contains(needle) }
        case .notContains: return !haystacks.contains { $0.contains(needle) }
        case .equals: return haystacks.contains { $0 == needle }
        case .startsWith: return haystacks.contains { $0.hasPrefix(needle) }
        case .endsWith: return haystacks.contains { $0.hasSuffix(needle) }
        }
    }

    private func texts(for item: MailItem) -> [String] {
        let recipients = (MailItem.all(item.info.toAddresses) + MailItem.all(item.info.ccAddresses))
            .flatMap { [$0.address, $0.name ?? ""] }
        switch field {
        case .from: return [item.senderName, item.senderAddress]
        case .to: return recipients
        case .subject: return [item.subject]
        case .anywhere: return [item.senderName, item.senderAddress, item.subject, item.preview ?? ""] + recipients
        }
    }
}

enum RuleMatch: String, Codable, CaseIterable, Identifiable, Sendable {
    case all, any
    var id: String { rawValue }
    var title: String { self == .all ? "Alle betingelsene" : "Minst én betingelse" }
}

/// Felles for regler og filtre: hvilken konto og hvilke betingelser.
protocol ConditionSet {
    var accountID: UUID? { get }
    var match: RuleMatch { get }
    var conditions: [RuleCondition] { get }
}

extension ConditionSet {
    func conditionsMatch(_ item: MailItem) -> Bool {
        if let accountID, item.accountID != accountID { return false }
        let active = conditions.filter { !$0.value.trimmingCharacters(in: .whitespaces).isEmpty }
        guard !active.isEmpty else { return true }
        switch match {
        case .all: return active.allSatisfy { $0.matches(item) }
        case .any: return active.contains { $0.matches(item) }
        }
    }
}

// MARK: Regler – gjør noe automatisk med e-post som kommer inn

enum RuleAction: String, Codable, CaseIterable, Identifiable, Sendable {
    case markRead, flag, archive, trash, move
    var id: String { rawValue }
    var title: String {
        switch self {
        case .markRead: return "Merk som lest"
        case .flag: return "Fest"
        case .archive: return "Arkiver"
        case .trash: return "Slett"
        case .move: return "Flytt til mappe"
        }
    }
    var icon: String {
        switch self {
        case .markRead: return "envelope.open"
        case .flag: return "pin"
        case .archive: return "archivebox"
        case .trash: return "trash"
        case .move: return "folder"
        }
    }
}

struct MailRule: Codable, Identifiable, Hashable, Sendable, ConditionSet {
    var id = UUID()
    var name = ""
    var enabled = true
    var accountID: UUID?
    var match: RuleMatch = .all
    var conditions: [RuleCondition] = [RuleCondition()]
    var action: RuleAction = .archive
    var folder = ""

    func applies(to item: MailItem) -> Bool {
        enabled
            && conditions.contains { !$0.value.trimmingCharacters(in: .whitespaces).isEmpty }
            && (action != .move || !folder.isEmpty)
            && conditionsMatch(item)
    }

    var summary: String {
        let cond = conditions.filter { !$0.value.isEmpty }
            .map { "\($0.field.title) \($0.op.title) «\($0.value)»" }
            .joined(separator: match == .all ? " og " : " eller ")
        let act = action == .move ? "Flytt til \(folder)" : action.title
        return cond.isEmpty ? act : "\(cond) → \(act)"
    }
}

// MARK: Filtre – egne «smarte mapper» som blander innbokser

struct SmartFilter: Codable, Identifiable, Hashable, Sendable, ConditionSet {
    var id = UUID()
    var name = ""
    var icon = "line.3.horizontal.decrease.circle"
    var accountID: UUID?
    var match: RuleMatch = .all
    var conditions: [RuleCondition] = [RuleCondition()]
    var onlyUnread = false
    var onlyFlagged = false

    func includes(_ item: MailItem) -> Bool {
        if onlyUnread && item.isSeen { return false }
        if onlyFlagged && !item.isFlagged { return false }
        return conditionsMatch(item)
    }

    static let icons = ["line.3.horizontal.decrease.circle", "person.2", "briefcase", "train.side.front.car",
                        "creditcard", "newspaper", "cart", "star", "bell", "house"]
}

// MARK: Hvilken «postkasse» som vises

enum MailboxScope: Hashable, Sendable {
    case all, unread, flagged
    case snoozed
    case account(UUID)
    case filter(UUID)
    case folder(SpecialFolder)
}

/// Spesialmappene på serveren (finnes med andre navn hos Gmail, f.eks. «[Gmail]/Sent Mail»)
enum SpecialFolder: String, CaseIterable, Hashable, Sendable, Codable {
    case drafts, sent, archive, junk, trash

    var title: String {
        switch self {
        case .drafts: return "Kladd"
        case .sent: return "Sendt"
        case .archive: return "Arkiv"
        case .junk: return "Søppelpost"
        case .trash: return "Papirkurv"
        }
    }

    var icon: String {
        switch self {
        case .drafts: return "doc"
        case .sent: return "paperplane"
        case .archive: return "archivebox"
        case .junk: return "xmark.bin"
        case .trash: return "trash"
        }
    }

    /// Mappe der lista skal vise mottaker i stedet for avsender
    var showsRecipient: Bool { self == .sent || self == .drafts }
}
