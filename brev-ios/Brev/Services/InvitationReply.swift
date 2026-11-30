import Foundation
import SwiftMail

/// Svarer på en møteinvitasjon: sender en kalender-e-post (METHOD:REPLY) til arrangøren, slik
/// Mail, Outlook og Google Kalender gjør. Arrangørens kalender oppdaterer svaret ditt automatisk.
@MainActor
enum InvitationReply {
    /// Adressen invitasjonen faktisk ble sendt til (f.eks. tor@sparhell.no)
    static func attendee(for invitation: Invitation, item: MailItem, accounts: AccountStore) -> String {
        let account = accounts.account(item.accountID)
        let sending = account.flatMap { accounts.sendingAccount(for: $0.id) } ?? account
        let own = Set(accounts.accounts.map { $0.email.lowercased() })
        let received = MailItem.all(item.info.toAddresses + item.info.ccAddresses).map { $0.address.lowercased() }
        return invitation.attendees.first { own.contains($0) }
            ?? invitation.attendees.first { received.contains($0) }
            ?? received.first { own.contains($0) }
            ?? (sending ?? account)?.email.lowercased() ?? ""
    }

    static func send(_ invitation: Invitation, response: Invitation.Response,
                     item: MailItem, accounts: AccountStore) async throws {
        guard let organizer = invitation.organizerEmail, invitation.canReply,
              let account = accounts.account(item.accountID) else { return }
        let sending = accounts.sendingAccount(for: account.id) ?? account

        let attendee = Self.attendee(for: invitation, item: item, accounts: accounts)

        let name = sending.displayName.isEmpty ? attendee : sending.displayName
        let ics = invitation.replyICS(response: response, attendee: attendee, name: name)
        let email = Email(
            sender: EmailAddress(name: sending.displayName.isEmpty ? nil : sending.displayName, address: sending.email),
            recipients: [EmailAddress(address: organizer)],
            subject: "\(response.subjectPrefix): \(invitation.title)",
            textBody: "\(name) har \(response.verb) invitasjonen «\(invitation.title)».",
            attachments: [Attachment(filename: "invite.ics",
                                     mimeType: "text/calendar; method=REPLY; charset=UTF-8",
                                     data: Data(ics.utf8))]
        )
        let service = MailService(account: sending)
        try await service.send(email)
        await service.disconnect()
        invitation.saveResponse(response)
    }
}
