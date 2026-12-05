import Foundation
import Security
import SwiftUI
import Felles

/// Google for kasserer-kontoen: leser kontingentarkene på den delte disken «Kontingentutbetaling»
/// og kursene i «Nettside Kalender». Innloggingen (felles GoogleAuth, bare lesetilgang) lagres i nøkkelringen.
@MainActor
final class GoogleDisk: ObservableObject {
    static let delt = GoogleDisk()
    /// Den delte disken «Kontingentutbetaling»
    static let kontingentDisk = "0AE4Iiwsvu6-qUk9PVA"
    private static let kontoId = UUID(uuidString: "6f1c2b9e-5d0a-4c1e-9b7a-0c4e2f3a1d11")!

    @Published var epost: String? = UserDefaults.standard.string(forKey: "googleEpost")
    var innlogget: Bool { epost != nil && Nokkelring.les(Self.kontoId.uuidString) != nil }

    struct Feil: LocalizedError { let errorDescription: String? }

    static func start() {
        GoogleAuth.oppsett = GoogleOppsett(
            scopes: "https://www.googleapis.com/auth/drive.readonly https://www.googleapis.com/auth/calendar.readonly openid email",
            utgattTekst: "Google-innloggingen har gått ut. Logg inn med kasserer-kontoen på nytt (Kontingent eller Kurs).",
            refreshToken: { Nokkelring.les($0.uuidString) })
    }

    func loggInn() async throws {
        let r = try await GoogleAuth.signIn(hint: nil)
        Nokkelring.lagre(r.refreshToken, for: Self.kontoId.uuidString)
        await GoogleAuth.shared.remember(r, for: Self.kontoId)
        UserDefaults.standard.set(r.email, forKey: "googleEpost")
        epost = r.email
    }

    private func token() async throws -> String {
        do { return try await GoogleAuth.shared.accessToken(for: Self.kontoId) }
        catch {
            epost = nil
            UserDefaults.standard.removeObject(forKey: "googleEpost")
            throw Feil(errorDescription: "Logg inn med Google (kasserer-kontoen) for å lese Disk og kalenderen.")
        }
    }

    private func hent(_ url: URL) async throws -> Data {
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.setValue("Bearer \(try await token())", forHTTPHeaderField: "Authorization")
        let (data, resp) = try await URLSession.shared.data(for: req)
        let kode = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(kode) else {
            let tekst = String(data: data, encoding: .utf8) ?? ""
            let tjeneste = url.host?.contains("calendar") == true || url.path.contains("calendar") ? "Google Calendar" : "Google Disk"
            // Tjenesten er ikke slått på i Google Cloud-prosjektet til innloggingen: gi Tor lenken som slår den på
            if kode == 403, tekst.contains("SERVICE_DISABLED") || tekst.contains("has not been used") {
                let api = tjeneste == "Google Disk" ? "drive.googleapis.com" : "calendar-json.googleapis.com"
                let prosjekt = tekst.range(of: #"project (\d+)"#, options: .regularExpression)
                    .map { String(tekst[$0].dropFirst(8)) } ?? ""
                let lenke = "https://console.cloud.google.com/apis/library/\(api)?project=\(prosjekt)"
                throw Feil(errorDescription: "\(tjeneste) er ikke slått på for appen ennå. [Slå på \(tjeneste)-tilgang](\(lenke)) (trykk «Aktiver»), vent et par minutter og prøv igjen.")
            }
            throw Feil(errorDescription: "\(tjeneste) svarte \(kode): \(tekst.prefix(200))")
        }
        return data
    }

    struct Ark: Identifiable, Hashable {
        let id: String
        let navn: String
        let laget: Date
    }

    /// Kontingentarkene (Google Regneark) på den delte disken, nyeste først
    func kontingentark() async throws -> [Ark] {
        var c = URLComponents(string: "https://www.googleapis.com/drive/v3/files")!
        c.queryItems = [
            URLQueryItem(name: "q", value: "mimeType = 'application/vnd.google-apps.spreadsheet' and trashed = false and name contains 'Kontingentutbetaling'"),
            URLQueryItem(name: "corpora", value: "drive"),
            URLQueryItem(name: "driveId", value: Self.kontingentDisk),
            URLQueryItem(name: "includeItemsFromAllDrives", value: "true"),
            URLQueryItem(name: "supportsAllDrives", value: "true"),
            URLQueryItem(name: "orderBy", value: "createdTime desc"),
            URLQueryItem(name: "pageSize", value: "60"),
            URLQueryItem(name: "fields", value: "files(id,name,createdTime)"),
        ]
        let j = J(try JSONSerialization.jsonObject(with: try await hent(c.url!)))
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return j["files"].a.compactMap { f in
            guard let id = f["id"].s, let navn = f["name"].s, let t = f["createdTime"].s, let d = iso.date(from: t) else { return nil }
            return Ark(id: id, navn: navn, laget: d)
        }
    }

    /// Arket som CSV (første fane) og som PDF (til bilag)
    func csv(_ id: String) async throws -> String {
        let url = URL(string: "https://www.googleapis.com/drive/v3/files/\(id)/export?mimeType=text/csv&supportsAllDrives=true")!
        return String(data: try await hent(url), encoding: .utf8) ?? ""
    }

    /// Nettside Kalender (foreningens offentlige kalender), der kursene legges ut
    static let nettsideKalender = "oslo.lokmann.no_7u8rqea1ptlk0dptauqukqss1g" + "\u{40}group.calendar.google.com"

    struct Hendelse: Identifiable, Hashable {
        let id: String
        let tittel: String
        let start: Date
        /// Siste dag (inklusiv)
        let slutt: Date
        let beskrivelse: String
    }

    /// Hendelser i Nettside Kalender med «kurs» i tittelen
    func kurs(fra: Date, til: Date) async throws -> [Hendelse] {
        let iso = ISO8601DateFormatter()
        var c = URLComponents(string: "https://www.googleapis.com/calendar/v3/calendars/\(Self.nettsideKalender.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "")/events")!
        c.queryItems = [
            URLQueryItem(name: "timeMin", value: iso.string(from: fra)),
            URLQueryItem(name: "timeMax", value: iso.string(from: til)),
            URLQueryItem(name: "singleEvents", value: "true"),
            URLQueryItem(name: "orderBy", value: "startTime"),
            URLQueryItem(name: "maxResults", value: "250"),
        ]
        let j = J(try JSONSerialization.jsonObject(with: try await hent(c.url!)))
        let tid = ISO8601DateFormatter()
        return j["items"].a.compactMap { e in
            guard let id = e["id"].s, let tittel = e["summary"].s, tittel.lowercased().contains("kurs"),
                  e["status"].s != "cancelled" else { return nil }
            let start = e["start"]["date"].s.flatMap { dag($0) } ?? e["start"]["dateTime"].s.flatMap { tid.date(from: $0) }
            var slutt = e["end"]["dateTime"].s.flatMap { tid.date(from: $0) }
            if let d = e["end"]["date"].s.flatMap({ dag($0) }) { slutt = Calendar.current.date(byAdding: .day, value: -1, to: d) }
            guard let start else { return nil }
            return Hendelse(id: id, tittel: tittel.trimmingCharacters(in: .whitespaces), start: start,
                            slutt: max(start, slutt ?? start), beskrivelse: e["description"].s ?? "")
        }
    }

    func pdf(_ id: String) async throws -> Data {
        try await hent(URL(string: "https://www.googleapis.com/drive/v3/files/\(id)/export?mimeType=application/pdf&supportsAllDrives=true")!)
    }
}

/// Enkel nøkkelring for Google-innloggingen
enum Nokkelring {
    private static let tjeneste = "no.sparhell.regnskap.google"

    static func lagre(_ verdi: String, for konto: String) {
        let sok: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                  kSecAttrService as String: tjeneste, kSecAttrAccount as String: konto]
        SecItemDelete(sok as CFDictionary)
        var ny = sok
        ny[kSecValueData as String] = Data(verdi.utf8)
        ny[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(ny as CFDictionary, nil)
    }

    static func les(_ konto: String) -> String? {
        let sok: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: tjeneste,
                                  kSecAttrAccount as String: konto, kSecReturnData as String: true,
                                  kSecMatchLimit as String: kSecMatchLimitOne]
        var ut: AnyObject?
        guard SecItemCopyMatching(sok as CFDictionary, &ut) == errSecSuccess, let d = ut as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
}

/// Feiltekst som kan ha en lenke (markdown), f.eks. til å slå på Google-tjenesten
func feilTekst(_ s: String) -> Text {
    Text((try? AttributedString(markdown: s)) ?? AttributedString(s))
}
