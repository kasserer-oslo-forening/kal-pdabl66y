import Foundation
import SwiftUI

enum AccountKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case imap, gmail
    var id: String { rawValue }
}

struct Account: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    /// Navnet som står som avsender, f.eks. «Tor Sparhell»
    var displayName: String
    /// Kort navn i appen, f.eks. «Sparhell» eller «Gmail»
    var label: String
    var email: String
    var username: String
    var imapHost: String
    var imapPort: Int = 993
    var smtpHost: String
    var smtpPort: Int = 465
    var kind: AccountKind = .imap
    var colorIndex: Int = 0
    /// Signatur som settes inn nederst i nye e-poster og svar
    var signature: String?
    /// Pauset konto: hentes ikke, og e-posten vises ikke i Brev (lagres som valgfri for eldre data)
    var paused: Bool?
    var isPaused: Bool { paused == true }
    /// Innboksen vises ikke i Brev (f.eks. fordi e-posten videresendes til en annen konto).
    /// Sendt og Kladd vises fortsatt, og kontoen kan brukes til å sende.
    var hideInbox: Bool?
    var inboxHidden: Bool { hideInbox == true }
    /// Svar og ny e-post fra denne kontoen sendes fra en annen konto (f.eks. Gmail → tor@sparhell.no)
    var sendFromID: UUID?

    var color: Color { Theme.accountColors[colorIndex % Theme.accountColors.count] }

    /// Gmail legger sendt e-post i Sendt selv. Andre servere trenger at appen lagrer en kopi.
    var serverSavesSent: Bool { kind == .gmail }

    /// Gmail logges inn med Google (OAuth). Andre kontoer bruker passord.
    var usesGoogleLogin: Bool { kind == .gmail }

    static func sparhell() -> Account {
        Account(displayName: "Tor Sparhell", label: "Sparhell",
                email: "tor" + "@" + "sparhell.no", username: "tor" + "@" + "sparhell.no",
                imapHost: "mail.sparhell.no", imapPort: 993,
                smtpHost: "mail.sparhell.no", smtpPort: 465,
                kind: .imap, colorIndex: 0)
    }

    static func gmail() -> Account {
        Account(displayName: "Tor Sparhell", label: "Gmail",
                email: "torsparhell" + "@" + "gmail.com", username: "torsparhell" + "@" + "gmail.com",
                imapHost: "imap.gmail.com", imapPort: 993,
                smtpHost: "smtp.gmail.com", smtpPort: 465,
                kind: .gmail, colorIndex: 1)
    }

    static func blank() -> Account {
        Account(displayName: "", label: "", email: "", username: "",
                imapHost: "", smtpHost: "", colorIndex: 2)
    }
}
