import Foundation
import Contacts

/// Legger kollegaene fra telefonlista (SharePoint) inn i Kontakter som
/// «Fornavn CN Etternavn», så du ser at det er en kollega som ringer.
///
/// - Nye kollegaer legges til (mellomnavn «CN», firma «CargoNet», i gruppen «CargoNet»).
/// - Kontakter appen har laget før (mellomnavn «CN» + firma «CargoNet») oppdateres.
/// - Kontakter du har lagt inn selv med samme nummer røres ikke.
/// - Ingen kontakter slettes.
enum ContactsSync {
    struct Resultat { var nye = 0; var oppdatert = 0; var finnesFraFor = 0; var uendret = 0 }

    static var enabled: Bool {
        get { UserDefaults.standard.bool(forKey: "kontakter.synk") }
        set { UserDefaults.standard.set(newValue, forKey: "kontakter.synk") }
    }

    static func requestAccess() async -> Bool {
        let status = CNContactStore.authorizationStatus(for: .contacts)
        if status == .authorized || status == .limited { return true }
        if status == .denied || status == .restricted { return false }
        return (try? await CNContactStore().requestAccess(for: .contacts)) ?? false
    }

    static func digits(_ s: String) -> String {
        let d = s.filter(\.isNumber)
        return d.count > 8 ? String(d.suffix(8)) : d   // norske nummer: sammenlign de 8 siste sifrene
    }

    /// Kjør synk. Må kalles utenfor hovedtråden (Contacts kan være treg).
    static func sync(_ lines: [String]) throws -> Resultat {
        let store = CNContactStore()
        let keys: [CNKeyDescriptor] = [CNContactGivenNameKey, CNContactMiddleNameKey, CNContactFamilyNameKey,
                                       CNContactOrganizationNameKey, CNContactJobTitleKey, CNContactPhoneNumbersKey] as [CNKeyDescriptor]
        // Alle kontakter med telefonnummer, slått opp på de 8 siste sifrene
        var byNumber: [String: [CNContact]] = [:]
        try store.enumerateContacts(with: CNContactFetchRequest(keysToFetch: keys)) { c, _ in
            for n in c.phoneNumbers { byNumber[digits(n.value.stringValue), default: []].append(c) }
        }
        let group = cargoNetGroup(store)
        var r = Resultat()
        let save = CNSaveRequest()
        var changes = 0

        for line in lines {
            let f = line.split(separator: ";", omittingEmptySubsequences: false).map { String($0).trimmingCharacters(in: .whitespaces) }
            guard f.count >= 3 else { continue }
            let (etternavn, fornavn, tel) = (f[0], f[1], f[2])
            let depot = f.count > 3 ? f[3] : ""
            let key = digits(tel)
            guard key.count == 8, !fornavn.isEmpty || !etternavn.isEmpty else { continue }
            let tittel = depot.isEmpty ? "Lokfører" : "Lokfører, \(depot)"

            if let existing = byNumber[key] {
                if let ours = existing.first(where: { $0.middleName == "CN" && $0.organizationName == "CargoNet" }) {
                    if ours.givenName != fornavn || ours.familyName != etternavn || ours.jobTitle != tittel {
                        let m = ours.mutableCopy() as! CNMutableContact
                        m.givenName = fornavn; m.familyName = etternavn; m.jobTitle = tittel
                        save.update(m); r.oppdatert += 1; changes += 1
                    } else { r.uendret += 1 }
                } else {
                    r.finnesFraFor += 1   // du har lagret nummeret selv – la det være
                }
                continue
            }
            let c = CNMutableContact()
            c.givenName = fornavn
            c.middleName = "CN"
            c.familyName = etternavn
            c.organizationName = "CargoNet"
            c.jobTitle = tittel
            c.phoneNumbers = [CNLabeledValue(label: CNLabelPhoneNumberMobile, value: CNPhoneNumber(stringValue: tel))]
            save.add(c, toContainerWithIdentifier: nil)
            if let group { save.addMember(c, to: group) }
            r.nye += 1; changes += 1
            byNumber[key] = [c]
        }
        if changes > 0 { try store.execute(save) }
        return r
    }

    /// Gruppen «CargoNet» i standardkontoen (lages hvis den mangler; ikke alle kontoer støtter grupper)
    private static func cargoNetGroup(_ store: CNContactStore) -> CNGroup? {
        if let g = (try? store.groups(matching: nil))?.first(where: { $0.name == "CargoNet" }) { return g }
        let g = CNMutableGroup(); g.name = "CargoNet"
        let req = CNSaveRequest(); req.add(g, toContainerWithIdentifier: nil)
        do { try store.execute(req); return g } catch { return nil }
    }
}
