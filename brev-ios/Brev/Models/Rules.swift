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
    // De fem første fantes før 1.12.2026; de nye kommer etter (som Gmails filtre)
    case markRead, flag, archive, trash, move, forward, silence
    var id: String { rawValue }
    var title: String {
        switch self {
        case .markRead: return "Merk som lest"
        case .flag: return "Fest"
        case .archive: return "Arkiver (hopp over innboksen)"
        case .trash: return "Slett"
        case .move: return "Flytt til mappe"
        case .forward: return "Videresend til"
        case .silence: return "Ikke varsle meg"
        }
    }
    var icon: String {
        switch self {
        case .markRead: return "envelope.open"
        case .flag: return "pin"
        case .archive: return "archivebox"
        case .trash: return "trash"
        case .move: return "folder"
        case .forward: return "arrow.right"
        case .silence: return "bell.slash"
        }
    }
    /// Tar e-posten ut av innboksen (bare én av disse kan gjelde)
    var removesFromInbox: Bool { self == .archive || self == .trash || self == .move }
}

struct MailRule: Codable, Identifiable, Hashable, Sendable, ConditionSet {
    var id = UUID()
    var name = ""
    var enabled = true
    var accountID: UUID?
    var match: RuleMatch = .all
    var conditions: [RuleCondition] = [RuleCondition()]
    /// Første/viktigste handling (fra før flere handlinger fantes; leses av eldre versjoner og push-serveren)
    var action: RuleAction = .archive
    var folder = ""
    /// Flere handlinger på én gang, som i Gmail (nil = bare `action`)
    var actions: [RuleAction]?
    /// Videresend til denne adressen
    var forwardTo: String?
    /// Bare e-post med vedlegg
    var hasAttachment: Bool?
    /// Hvorfor regelen finnes (f.eks. forklaringen fra Claude)
    var note: String?

    var effectiveActions: [RuleAction] {
        let list = actions ?? [action]
        return list.isEmpty ? [action] : list
    }

    /// Skal ikke gi varsel: alt som stilner, arkiverer, sletter, flytter eller merker som lest
    var silences: Bool {
        effectiveActions.contains { $0 == .silence || $0 == .markRead || $0.removesFromInbox }
    }

    func applies(to item: MailItem) -> Bool {
        let acts = effectiveActions
        return enabled
            && conditions.contains { !$0.value.trimmingCharacters(in: .whitespaces).isEmpty }
            && (!acts.contains(.move) || !folder.isEmpty)
            && (!acts.contains(.forward) || (forwardTo ?? "").contains("@"))
            && (hasAttachment != true || item.hasAttachments)
            && conditionsMatch(item)
    }

    var summary: String {
        var cond = conditions.filter { !$0.value.isEmpty }
            .map { "\($0.field.title) \($0.op.title) «\($0.value)»" }
        if hasAttachment == true { cond.append("har vedlegg") }
        let act = effectiveActions.map { a -> String in
            switch a {
            case .move: return "Flytt til \(folder)"
            case .forward: return "Videresend til \(forwardTo ?? "")"
            default: return a.title
            }
        }.joined(separator: ", ")
        let joined = cond.joined(separator: match == .all ? " og " : " eller ")
        return cond.isEmpty ? act : "\(joined) → \(act)"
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

extension MailItem {
    /// Filnavnene på vedleggene, ut fra strukturen serveren oppgir (uten å hente innholdet).
    /// Kalenderinvitasjoner (vises som invitasjonskort) og bilder inni teksten telles ikke.
    /// Brukes til vedleggsmerket i lista (Tor 5.12.2026: vedlegg skal synes mye bedre).
    var vedleggNavn: [String] {
        info.parts.compactMap { part -> String? in
            let disp = part.disposition?.lowercased()
            guard disp == "attachment" || (part.filename != nil && disp != "inline") else { return nil }
            let navn = part.filename ?? "Vedlegg"
            if navn.lowercased().hasSuffix(".ics") || part.contentType.lowercased().hasPrefix("text/calendar") { return nil }
            return navn
        }
    }

    /// Vedleggene i en hel samtale, uten dubletter (samme fil videresendt flere ganger vises én gang)
    static func vedleggNavn(i samtale: [MailItem]) -> [String] {
        var sett = Set<String>()
        return samtale.flatMap(\.vedleggNavn).filter { sett.insert($0.lowercased()).inserted }
    }

    /// Har e-posten vedlegg (ut fra strukturen serveren oppgir, uten å hente innholdet)
    var hasAttachments: Bool {
        info.parts.contains { part in
            part.disposition?.lowercased() == "attachment"
                || (part.filename != nil && part.disposition?.lowercased() != "inline")
        }
    }
}
