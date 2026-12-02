import SwiftUI
import Contacts
import SwiftMail
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Meny for en avsender eller mottaker i overskriften (Tor 2.12.2026): kopier adressen,
/// skriv en ny e-post, eller legg personen i Kontakter. Samme på iPhone (langt trykk) og Mac (klikk).
struct PersonMeny: View {
    let adresse: EmailAddress
    var nyEpost: (String) -> Void

    private var navn: String { (adresse.name ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "\"' ")) }

    var body: some View {
        Button { Utklipp.kopier(adresse.address) } label: { Label("Kopier adressen", systemImage: "doc.on.doc") }
        if !navn.isEmpty {
            Button { Utklipp.kopier("\(navn) <\(adresse.address)>") } label: {
                Label("Kopier navn og adresse", systemImage: "person.text.rectangle")
            }
        }
        Button { nyEpost(adresse.address) } label: { Label("Ny e-post til \(navn.isEmpty ? adresse.address : navn)", systemImage: "square.and.pencil") }
        Button { Task { await Kontakter.leggTil(navn: navn, adresse: adresse.address) } } label: {
            Label("Legg til i Kontakter", systemImage: "person.crop.circle.badge.plus")
        }
    }
}

enum Utklipp {
    static func kopier(_ tekst: String) {
        #if os(iOS)
        UIPasteboard.general.string = tekst
        #else
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(tekst, forType: .string)
        #endif
    }
}

/// Legger en person i Kontakter (iCloud), så den også finnes i andre apper
enum Kontakter {
    /// «Begrenset tilgang» finnes bare på iPhone
    static func harTilgang(_ status: CNAuthorizationStatus) -> Bool {
        #if os(iOS)
        return status == .authorized || status == .limited
        #else
        return status == .authorized
        #endif
    }

    @discardableResult
    static func leggTil(navn: String, adresse: String) async -> Bool {
        let store = CNContactStore()
        let status = CNContactStore.authorizationStatus(for: .contacts)
        if status == .notDetermined {
            guard (try? await store.requestAccess(for: .contacts)) == true else { return false }
        } else if !harTilgang(status) {
            return false
        }
        return await Task.detached(priority: .userInitiated) {
            // Finnes adressen fra før, legges den ikke inn igjen
            let finnes = (try? store.unifiedContacts(matching: CNContact.predicateForContacts(matchingEmailAddress: adresse),
                                                     keysToFetch: [CNContactIdentifierKey as CNKeyDescriptor])) ?? []
            if !finnes.isEmpty { return true }
            let ny = CNMutableContact()
            let deler = navn.split(separator: " ").map(String.init)
            if deler.count > 1 {
                ny.givenName = deler.dropLast().joined(separator: " ")
                ny.familyName = deler.last ?? ""
            } else if let første = deler.first {
                ny.givenName = første
            } else {
                ny.givenName = adresse
            }
            ny.emailAddresses = [CNLabeledValue(label: CNLabelWork, value: adresse as NSString)]
            let lagre = CNSaveRequest()
            lagre.add(ny, toContainerWithIdentifier: nil)
            do { try store.execute(lagre) } catch { return false }
            await MainActor.run { ContactDirectory.shared.lagtTilKontakter(Contact(name: navn, address: adresse)) }
            return true
        }.value
    }

    typealias Contact = ContactDirectory.Contact
}
