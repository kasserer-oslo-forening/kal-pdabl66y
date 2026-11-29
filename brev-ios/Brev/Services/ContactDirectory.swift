import Foundation
import Contacts

/// Adresseforslag når du skriver i Til/Kopi (som Spark): kontakter på telefonen, Google-kontaktene
/// (inkl. «Andre kontakter» – folk du har skrevet med) og alle avsendere/mottakere i e-posten.
@MainActor
final class ContactDirectory: ObservableObject {
    struct Contact: Codable, Hashable, Sendable {
        var name: String
        var address: String
    }

    static let shared = ContactDirectory()

    /// Fra telefonen og Google (lagres på disk så forslagene er klare med en gang)
    @Published private(set) var stored: [Contact] = []
    @Published private(set) var googleNeedsSignIn: [UUID] = []
    private var loadedAt: Date?

    private static var fileURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("brev-kontakter.json")
    }

    init() {
        if let data = try? Data(contentsOf: Self.fileURL),
           let list = try? JSONDecoder().decode([Contact].self, from: data) {
            stored = list
        }
    }

    /// Henter kontaktene på nytt (høyst hver 6. time, eller når du ber om det)
    func refresh(accounts: [Account], force: Bool = false) async {
        if !force, let loadedAt, Date().timeIntervalSince(loadedAt) < 6 * 3600 { return }
        loadedAt = Date()
        var all: [Contact] = await Self.phoneContacts()
        var needsSignIn: [UUID] = []
        for account in accounts where account.usesGoogleLogin {
            switch await Self.googleContacts(account.id) {
            case .success(let list): all += list
            case .failure: needsSignIn.append(account.id)
            }
        }
        googleNeedsSignIn = needsSignIn
        var seen = Set<String>()
        let unique = all.filter { seen.insert($0.address.lowercased()).inserted }
        guard !unique.isEmpty else { return }
        stored = unique
        if let data = try? JSONEncoder().encode(unique) {
            try? data.write(to: Self.fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }

    /// Forslag for det siste ordet i feltet. Folk du ofte har e-post med kommer først.
    func suggestions(for fieldText: String, history: [(name: String, address: String)], exclude: Set<String>,
                     limit: Int = 8) -> [Contact] {
        let needle = Self.lastToken(fieldText).lowercased()
        guard !needle.isEmpty else { return [] }

        var score: [String: (contact: Contact, points: Int)] = [:]
        func add(_ name: String, _ address: String, points: Int) {
            let key = address.lowercased()
            guard key.contains("@"), !exclude.contains(key) else { return }
            let clean = name.trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
            guard Self.matches(needle, name: clean, address: key) else { return }
            if var existing = score[key] {
                existing.points += points
                if existing.contact.name.isEmpty || existing.contact.name.lowercased() == key { existing.contact.name = clean }
                score[key] = existing
            } else {
                score[key] = (Contact(name: clean.lowercased() == key ? "" : clean, address: address), points)
            }
        }
        for person in history { add(person.name, person.address, points: 3) }
        for contact in stored { add(contact.name, contact.address, points: 1) }

        return score.values
            .sorted {
                if $0.points != $1.points { return $0.points > $1.points }
                return $0.contact.name.localizedCaseInsensitiveCompare($1.contact.name) == .orderedAscending
            }
            .prefix(limit)
            .map(\.contact)
    }

    /// Treff på starten av et ord i navnet, eller hvor som helst i adressen («sty» → styret@…)
    private static func matches(_ needle: String, name: String, address: String) -> Bool {
        if address.contains(needle) { return true }
        let lower = name.lowercased()
        if lower.hasPrefix(needle) { return true }
        return lower.split(whereSeparator: { $0 == " " || $0 == "-" || $0 == "." }).contains { $0.hasPrefix(needle) }
    }

    /// Det som skrives nå: teksten etter siste komma/semikolon
    static func lastToken(_ text: String) -> String {
        let parts = text.split(separator: ",", omittingEmptySubsequences: false)
            .flatMap { $0.split(separator: ";", omittingEmptySubsequences: false) }
        return (parts.last.map(String.init) ?? "").trimmingCharacters(in: .whitespaces)
    }

    /// Bytter ut det som skrives nå med den valgte adressen
    static func complete(_ text: String, with contact: Contact) -> String {
        var parts = text.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        if !parts.isEmpty { parts.removeLast() }
        let kept = parts.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return (kept + [contact.address]).joined(separator: ", ") + ", "
    }

    // MARK: Telefonens kontakter

    nonisolated private static func phoneContacts() async -> [Contact] {
        #if !os(iOS)
        return []
        #else
        let store = CNContactStore()
        let status = CNContactStore.authorizationStatus(for: .contacts)
        if status == .notDetermined {
            guard (try? await store.requestAccess(for: .contacts)) == true else { return [] }
        } else if status != .authorized && status != .limited {
            return []
        }
        return await Task.detached(priority: .utility) {
            let keys = [CNContactGivenNameKey, CNContactFamilyNameKey, CNContactOrganizationNameKey,
                        CNContactEmailAddressesKey] as [CNKeyDescriptor]
            let request = CNContactFetchRequest(keysToFetch: keys)
            var list: [Contact] = []
            try? store.enumerateContacts(with: request) { contact, _ in
                let full = [contact.givenName, contact.familyName].filter { !$0.isEmpty }.joined(separator: " ")
                let name = full.isEmpty ? contact.organizationName : full
                for email in contact.emailAddresses {
                    list.append(Contact(name: name, address: email.value as String))
                }
            }
            return list
        }.value
        #endif
    }

    // MARK: Google-kontakter (People API)

    private struct PeopleResponse: Decodable {
        struct Person: Decodable {
            struct Name: Decodable { let displayName: String? }
            struct Email: Decodable { let value: String? }
            let names: [Name]?
            let emailAddresses: [Email]?
        }
        let connections: [Person]?
        let otherContacts: [Person]?
        let nextPageToken: String?
    }

    private enum GoogleContactsError: Error { case noAccess }

    /// Kontakter + «Andre kontakter» (alle du har sendt e-post til fra Gmail)
    nonisolated private static func googleContacts(_ accountID: UUID) async -> Result<[Contact], Error> {
        do {
            let token = try await GoogleAuth.shared.accessToken(for: accountID)
            var list: [Contact] = []
            list += try await peoplePages(token: token, path: "people/me/connections",
                                          fields: [URLQueryItem(name: "personFields", value: "names,emailAddresses")])
            list += try await peoplePages(token: token, path: "otherContacts",
                                          fields: [URLQueryItem(name: "readMask", value: "names,emailAddresses")])
            return .success(list)
        } catch {
            return .failure(error)
        }
    }

    nonisolated private static func peoplePages(token: String, path: String, fields: [URLQueryItem]) async throws -> [Contact] {
        var list: [Contact] = []
        var pageToken: String?
        for _ in 0..<10 {
            var components = URLComponents(string: "https://people.googleapis.com/v1/" + path)!
            components.queryItems = fields + [URLQueryItem(name: "pageSize", value: "1000")]
                + (pageToken.map { [URLQueryItem(name: "pageToken", value: $0)] } ?? [])
            var request = URLRequest(url: components.url!)
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw GoogleContactsError.noAccess }
            let page = try JSONDecoder().decode(PeopleResponse.self, from: data)
            for person in (page.connections ?? []) + (page.otherContacts ?? []) {
                let name = person.names?.first?.displayName ?? ""
                for email in person.emailAddresses ?? [] {
                    if let value = email.value { list.append(Contact(name: name, address: value)) }
                }
            }
            pageToken = page.nextPageToken
            if pageToken == nil { break }
        }
        return list
    }
}
