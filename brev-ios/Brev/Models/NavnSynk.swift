import Foundation
import Contacts

/// Endre navn på en kontakt og velge hvor det nye navnet skal synkes (Tor 5.12.2026).
///
/// - **Brev**: ditt eget navn på adressen (NameBook), delt mellom iPhone og Mac via tabellen `brev_navn`.
/// - **Kontakter**: kontakten i Kontakter (iCloud) får nytt navn, eller lages hvis den ikke finnes.
/// - **Google-kontakter** for hver Gmail-konto: kontakten får nytt navn, eller lages
///   (en «Andre kontakter»-oppføring blir da en vanlig kontakt med riktig navn).
///
/// Valgene huskes til neste gang.
enum NavnSynk {
    // MARK: Valgene (huskes)

    private static let kontakterKey = "brev.navnSynk.kontakter"
    private static let googleKey = "brev.navnSynk.google"

    static var tilKontakter: Bool {
        get { UserDefaults.standard.object(forKey: kontakterKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: kontakterKey) }
    }

    /// Google-kontoer som skal få navnet. nil = ikke valgt ennå (da er alle på).
    static var tilGoogle: Set<String>? {
        get { (UserDefaults.standard.array(forKey: googleKey) as? [String]).map(Set.init) }
        set { UserDefaults.standard.set(newValue.map(Array.init), forKey: googleKey) }
    }

    enum Feil: LocalizedError {
        case tillatelse
        case ingenKontaktTilgang
        case server(String)

        var errorDescription: String? {
            switch self {
            case .tillatelse: return "Google må gi Brev lov til å endre kontakter. Trykk «Gi tillatelse»."
            case .ingenKontaktTilgang: return "Brev har ikke tilgang til Kontakter (slå det på for Brev under Personvern)."
            case .server(let s): return s
            }
        }
    }

    // MARK: Brev (iPhone og Mac)

    private struct Rad: Codable { let adresse: String; let navn: String }

    private static func request(_ path: String, method: String, body: Data? = nil, prefer: String? = nil) async -> (Data, Int)? {
        guard let tilgang = await GjorelisteInnlogging.tilgang(),
              let url = URL(string: Secrets.supabaseURL + path) else { return nil }
        var r = URLRequest(url: url, timeoutInterval: 20)
        r.httpMethod = method
        r.setValue(Secrets.supabaseAnonKey, forHTTPHeaderField: "apikey")
        r.setValue("Bearer " + tilgang, forHTTPHeaderField: "Authorization")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let prefer { r.setValue(prefer, forHTTPHeaderField: "Prefer") }
        r.httpBody = body
        guard let (data, response) = try? await URLSession.shared.data(for: r) else { return nil }
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    /// Lagrer (eller fjerner) navnet på serveren, så den andre enheten får det
    static func lastOpp(_ navn: String?, for adresse: String) async {
        let nøkkel = adresse.lowercased()
        if let navn, !navn.isEmpty {
            let body = try? JSONEncoder().encode([Rad(adresse: nøkkel, navn: navn)])
            _ = await request("/rest/v1/brev_navn?on_conflict=adresse", method: "POST", body: body,
                              prefer: "resolution=merge-duplicates,return=minimal")
        } else {
            let q = nøkkel.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? nøkkel
            _ = await request("/rest/v1/brev_navn?adresse=eq.\(q)", method: "DELETE")
        }
    }

    /// Ved oppstart: navn fra den andre enheten kommer hit, og navn bare her sendes opp
    @MainActor
    static func hent() async {
        guard let (data, status) = await request("/rest/v1/brev_navn?select=adresse,navn", method: "GET"),
              status == 200, let rader = try? JSONDecoder().decode([Rad].self, from: data) else { return }
        let fjern = Dictionary(rader.map { ($0.adresse.lowercased(), $0.navn) }, uniquingKeysWith: { a, _ in a })
        var endret = false
        for (adresse, navn) in fjern where NameBook.name(for: adresse) != navn {
            NameBook.set(navn, for: adresse, synk: false)
            endret = true
        }
        for (adresse, navn) in NameBook.alle where fjern[adresse] == nil {
            await lastOpp(navn, for: adresse)
        }
        if endret { NotificationCenter.default.post(name: .brevNavnEndret, object: nil) }
    }

    // MARK: Kontakter (iCloud)

    /// Gir kontakten med adressen nytt navn, eller lager den
    static func kontakter(navn: String, adresse: String) async throws {
        let store = CNContactStore()
        let status = CNContactStore.authorizationStatus(for: .contacts)
        if status == .notDetermined {
            guard (try? await store.requestAccess(for: .contacts)) == true else { throw Feil.ingenKontaktTilgang }
        } else if !Kontakter.harTilgang(status) {
            throw Feil.ingenKontaktTilgang
        }
        let (fornavn, etternavn) = delNavn(navn)
        try await Task.detached(priority: .userInitiated) {
            let keys = [CNContactGivenNameKey, CNContactFamilyNameKey, CNContactMiddleNameKey,
                        CNContactOrganizationNameKey, CNContactTypeKey] as [CNKeyDescriptor]
            let funnet = (try? store.unifiedContacts(matching: CNContact.predicateForContacts(matchingEmailAddress: adresse),
                                                     keysToFetch: keys)) ?? []
            let lagre = CNSaveRequest()
            if funnet.isEmpty {
                let ny = CNMutableContact()
                ny.givenName = fornavn
                ny.familyName = etternavn
                ny.emailAddresses = [CNLabeledValue(label: CNLabelWork, value: adresse as NSString)]
                lagre.add(ny, toContainerWithIdentifier: nil)
            } else {
                for kontakt in funnet {
                    guard let m = kontakt.mutableCopy() as? CNMutableContact else { continue }
                    if m.contactType == .organization && m.givenName.isEmpty && m.familyName.isEmpty {
                        m.organizationName = navn
                    } else {
                        m.givenName = fornavn
                        m.middleName = ""
                        m.familyName = etternavn
                    }
                    lagre.update(m)
                }
            }
            try store.execute(lagre)
        }.value
    }

    // MARK: Google-kontakter (People API)

    private struct Person: Decodable {
        struct Email: Decodable { let value: String? }
        let resourceName: String?
        let etag: String?
        let emailAddresses: [Email]?
    }
    private struct Side: Decodable { let connections: [Person]?; let nextPageToken: String? }

    /// Gir Google-kontakten med adressen nytt navn, eller lager den. Kaster `.tillatelse` når
    /// Google-innloggingen er fra før Brev fikk lov til å endre kontakter.
    static func google(_ kontoID: UUID, navn: String, adresse: String) async throws {
        let token = try await GoogleAuth.shared.accessToken(for: kontoID)
        let nøkkel = adresse.lowercased()
        let (fornavn, etternavn) = delNavn(navn)
        let navnFelt: [[String: String]] = [["givenName": fornavn, "familyName": etternavn]]

        // Finn kontakten blant dine Google-kontakter
        var treff: Person?
        var sideToken: String?
        for _ in 0..<10 {
            var c = URLComponents(string: "https://people.googleapis.com/v1/people/me/connections")!
            c.queryItems = [URLQueryItem(name: "personFields", value: "emailAddresses"),
                            URLQueryItem(name: "pageSize", value: "1000")]
                + (sideToken.map { [URLQueryItem(name: "pageToken", value: $0)] } ?? [])
            let (data, status) = try await kall(c.url!, token: token)
            guard status == 200 else { throw feil(status, data) }
            let side = try JSONDecoder().decode(Side.self, from: data)
            treff = side.connections?.first { p in
                (p.emailAddresses ?? []).contains { $0.value?.lowercased() == nøkkel }
            }
            sideToken = side.nextPageToken
            if treff != nil || sideToken == nil { break }
        }

        if let treff, let rn = treff.resourceName {
            var c = URLComponents(string: "https://people.googleapis.com/v1/\(rn):updateContact")!
            c.queryItems = [URLQueryItem(name: "updatePersonFields", value: "names")]
            let body: [String: Any] = ["etag": treff.etag ?? "", "names": navnFelt]
            let (data, status) = try await kall(c.url!, token: token, method: "PATCH", body: body)
            guard status == 200 else { throw feil(status, data) }
        } else {
            let body: [String: Any] = ["names": navnFelt, "emailAddresses": [["value": adresse]]]
            let (data, status) = try await kall(URL(string: "https://people.googleapis.com/v1/people:createContact")!,
                                                token: token, method: "POST", body: body)
            guard status == 200 else { throw feil(status, data) }
        }
    }

    private static func kall(_ url: URL, token: String, method: String = "GET", body: [String: Any]? = nil) async throws -> (Data, Int) {
        var r = URLRequest(url: url, timeoutInterval: 30)
        r.httpMethod = method
        r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let body {
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, response) = try await URLSession.shared.data(for: r)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    private static func feil(_ status: Int, _ data: Data) -> Error {
        let tekst = String(data: data, encoding: .utf8) ?? ""
        if status == 401 || status == 403,
           tekst.contains("insufficient") || tekst.contains("SCOPE") || tekst.contains("PERMISSION_DENIED") {
            return Feil.tillatelse
        }
        return Feil.server("Google svarte \(status)")
    }

    /// «Janne L. Håkonsen» → («Janne L.», «Håkonsen»)
    static func delNavn(_ navn: String) -> (String, String) {
        let deler = navn.split(separator: " ").map(String.init)
        guard deler.count > 1 else { return (navn, "") }
        return (deler.dropLast().joined(separator: " "), deler.last ?? "")
    }
}
