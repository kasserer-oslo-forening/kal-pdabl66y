import Foundation
import Combine
import Security
import SwiftUI

/// Synk av innstillinger og kalendersett mellom iPhone og Mac (Tor 2.12.2026).
///
/// Hendelsene synkes allerede gjennom Google. Det som bare lå på enheten – kalendersettene, standardkalenderen,
/// skjulte kalendere, vær, varsler og «Skjul bursdager» – ligger nå i Supabase-tabellen `almanakk_oppsett`
/// (én rad). Innloggingen er Tors vanlige e-post og passord fra Gjøreliste, én gang per enhet.
///
/// Kalendernøklene i appen er «konto-UUID|kalender-id», og konto-UUID-en er forskjellig på hver enhet.
/// I tabellen lagres de derfor som «e-post|kalender-id» og oversettes tilbake på hver enhet.
@MainActor
final class AlmanakkSynk: ObservableObject {
    static let shared = AlmanakkSynk()

    @Published private(set) var innloggetSom: String?
    @Published private(set) var sistSynket: Date?
    @Published private(set) var jobber = false
    @Published var feil: String?

    nonisolated static let supabaseURL = "https://oqdjxiokzjepznvhbvkn.supabase.co"
    /// Den offentlige (publishable) nøkkelen – samme som i krasjrapportene. Tilgangen styres av innloggingen.
    nonisolated static let nokkel = "sb_publishable_PxQBW9-6M1Xm3YKiSWI6ow_1XNsT0YH"

    private weak var settings: SettingsStore?
    private weak var accounts: AccountStore?
    private var bag = Set<AnyCancellable>()
    private var opplasting: Task<Void, Never>?
    private var bruker = false
    /// Det siste vi fikk fra serveren (beholder sett-nøkler for kontoer som ikke finnes på denne enheten)
    private var sisteFraServer: Oppsett?

    private let d = UserDefaults.standard
    private let endretNokkel = "almanakk.synk.endret"       // lokal klokke: sist endret her
    private let synketLokalt = "almanakk.synk.lokalt"       // lokal klokke: sist synket
    private let synketServer = "almanakk.synk.server"       // serverens tid for raden vi sist så

    private init() {
        innloggetSom = Innlogging.les()?.email
        sistSynket = d.object(forKey: synketLokalt) as? Date
    }

    /// Kalles én gang når appen starter
    func start(settings: SettingsStore, accounts: AccountStore) {
        guard self.settings == nil else { return }
        self.settings = settings
        self.accounts = accounts
        settings.objectWillChange
            .sink { [weak self] _ in
                guard let self, !self.bruker else { return }
                self.d.set(Date(), forKey: self.endretNokkel)
                self.planleggOpplasting()
            }
            .store(in: &bag)
    }

    // MARK: Innlogging

    func loggInn(epost: String, passord: String) async throws {
        try await Innlogging.loggInn(epost: epost, passord: passord)
        innloggetSom = Innlogging.les()?.email ?? epost
        feil = nil
        // Første gang: har serveren noe, hentes det. Ellers lastes det som ligger her opp.
        d.removeObject(forKey: synketServer)
        d.set(Date.distantPast, forKey: endretNokkel)
        await synk()
    }

    func loggUt() {
        Innlogging.lagre(nil)
        innloggetSom = nil
        d.removeObject(forKey: synketServer)
        d.removeObject(forKey: synketLokalt)
        sistSynket = nil
    }

    // MARK: Synk

    /// Henter fra serveren når den er nyere, ellers lastes endringer herfra opp.
    func synk() async {
        guard innloggetSom != nil, let settings, accounts != nil, !jobber else { return }
        jobber = true
        defer { jobber = false }
        do {
            let server = try await hent()
            sisteFraServer = server?.oppsett
            let endret = d.object(forKey: endretNokkel) as? Date ?? .distantPast
            let lokalt = d.object(forKey: synketLokalt) as? Date ?? .distantPast
            let serverSist = d.object(forKey: synketServer) as? Date ?? .distantPast
            // Nyere på serveren og ingen endringer her siden sist: hent. Endret begge steder: denne enheten vinner.
            if let server, server.oppdatert > serverSist, endret <= lokalt {
                bruk(server.oppsett, på: settings)
                d.set(server.oppdatert, forKey: synketServer)
                merkSynket()
            } else if endret > lokalt || server == nil {
                try await lastOpp()
            } else {
                merkSynket()
            }
            feil = nil
        } catch {
            feil = ErrorText.describe(error)
        }
    }

    /// Henter oppsettet fra serveren og bruker det, uansett hva som er endret her.
    /// Brukes når en Google-konto er lagt til, så sett fra den andre enheten får med kalenderne for kontoen.
    func hentFraServer() async {
        guard innloggetSom != nil, let settings, !jobber else { return }
        jobber = true
        defer { jobber = false }
        do {
            guard let server = try await hent() else { return }
            sisteFraServer = server.oppsett
            bruk(server.oppsett, på: settings)
            d.set(server.oppdatert, forKey: synketServer)
            merkSynket()
        } catch {
            feil = ErrorText.describe(error)
        }
    }

    private func planleggOpplasting() {
        guard innloggetSom != nil else { return }
        opplasting?.cancel()
        opplasting = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, let self else { return }
            do { try await self.lastOpp(); self.feil = nil }
            catch { self.feil = ErrorText.describe(error) }
        }
    }

    private func merkSynket() {
        let nå = Date()
        d.set(nå, forKey: synketLokalt)
        sistSynket = nå
    }

    // MARK: Oversetting mellom enhetens nøkler og e-post-nøkler

    /// «konto-UUID|kalender» → «e-post|kalender» (felles for alle enheter)
    func serverNøkkel(_ nøkkel: String) -> String? { tilServer(nøkkel) }
    /// «e-post|kalender» → nøkkelen på denne enheten
    func lokalNøkkel(_ nøkkel: String) -> String? { fraServer(nøkkel) }

    /// Tilgangsnøkkel til Supabase (for møteforslag); nil = ikke logget inn
    func tilgang() async -> String? { await Innlogging.tilgang() }

    private func tilServer(_ nøkkel: String) -> String? {
        let deler = nøkkel.split(separator: "|", maxSplits: 1).map(String.init)
        guard deler.count == 2, let id = UUID(uuidString: deler[0]),
              let konto = accounts?.account(id) else { return nil }
        return konto.email.lowercased() + "|" + deler[1]
    }

    private func fraServer(_ nøkkel: String) -> String? {
        let deler = nøkkel.split(separator: "|", maxSplits: 1).map(String.init)
        guard deler.count == 2,
              let konto = accounts?.accounts.first(where: { $0.email.lowercased() == deler[0].lowercased() }) else { return nil }
        return konto.id.uuidString + "|" + deler[1]
    }

    /// Server-nøkler for kontoer som ikke er lagt til på denne enheten (beholdes uendret)
    private func fremmede(_ nøkler: [String]) -> [String] {
        nøkler.filter { fraServer($0) == nil }
    }

    private func lagOppsett(_ s: SettingsStore) -> Oppsett {
        let gamleSett = Dictionary(uniqueKeysWithValues: (sisteFraServer?.sett ?? []).map { ($0.id, $0) })
        return Oppsett(
            sett: s.calendarSets.map { set in
                let egne = set.calendarKeys.compactMap(tilServer)
                let andre = fremmede(gamleSett[set.id]?.kalendere ?? [])
                return .init(id: set.id, navn: set.name, kalendere: egne + andre)
            },
            standardkalender: s.defaultCalendar.flatMap(tilServer) ?? sisteFraServer?.standardkalender.flatMap { fraServer($0) == nil ? $0 : nil },
            skjulte: s.hiddenCalendars.compactMap(tilServer) + fremmede(sisteFraServer?.skjulte ?? []),
            visVær: s.showWeather,
            værsted: s.weatherPlace,
            varsler: s.eventAlerts,
            varselMinutter: s.eventAlertMinutes,
            skjulBursdager: s.hideBirthdays
        )
    }

    private func bruk(_ o: Oppsett, på s: SettingsStore) {
        bruker = true
        defer { bruker = false }
        let sett = o.sett.map { CalendarSet(id: $0.id, name: $0.navn, calendarKeys: $0.kalendere.compactMap(fraServer)) }
        if sett != s.calendarSets { s.calendarSets = sett }
        if let aktiv = s.activeCalendarSet, !sett.contains(where: { $0.id == aktiv }) { s.activeCalendarSet = nil }
        if let std = o.standardkalender.flatMap(fraServer), std != s.defaultCalendar { s.defaultCalendar = std }
        let skjulte = Set(o.skjulte.compactMap(fraServer))
        if skjulte != s.hiddenCalendars { s.hiddenCalendars = skjulte }
        if o.visVær != s.showWeather { s.showWeather = o.visVær }
        if o.værsted != s.weatherPlace { s.weatherPlace = o.værsted }
        if o.varsler != s.eventAlerts { s.eventAlerts = o.varsler }
        if o.varselMinutter != s.eventAlertMinutes { s.eventAlertMinutes = o.varselMinutter }
        if o.skjulBursdager != s.hideBirthdays { s.hideBirthdays = o.skjulBursdager }
    }

    // MARK: Nettverk

    struct Oppsett: Codable, Equatable {
        struct Sett: Codable, Equatable { var id: UUID; var navn: String; var kalendere: [String] }
        var sett: [Sett] = []
        var standardkalender: String?
        var skjulte: [String] = []
        var visVær = true
        var værsted: WeatherPlace?
        var varsler = false
        var varselMinutter = 10
        var skjulBursdager = false

        var harInnhold: Bool { !sett.isEmpty || standardkalender != nil || !skjulte.isEmpty }
    }

    private struct Rad: Decodable { let data: Oppsett?; let oppdatert: String? }

    private static func dato(_ tekst: String?) -> Date {
        let t = (tekst ?? "").replacingOccurrences(of: " ", with: "T")
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: t) ?? f.date(from: t + ":00") { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: t) ?? f.date(from: t + ":00") ?? .distantPast
    }

    private func forespørsel(_ sti: String) async throws -> URLRequest {
        guard let tilgang = await Innlogging.tilgang() else {
            innloggetSom = nil
            throw SynkFeil.ikkeInnlogget
        }
        var r = URLRequest(url: URL(string: Self.supabaseURL + "/rest/v1/" + sti)!)
        r.setValue(Self.nokkel, forHTTPHeaderField: "apikey")
        r.setValue("Bearer " + tilgang, forHTTPHeaderField: "Authorization")
        return r
    }

    private func hent() async throws -> (oppsett: Oppsett, oppdatert: Date)? {
        let r = try await forespørsel("almanakk_oppsett?select=data,oppdatert&id=eq.tor")
        let (data, svar) = try await URLSession.shared.data(for: r)
        let kode = (svar as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(kode) else { throw SynkFeil.server(kode) }
        guard let rad = try JSONDecoder().decode([Rad].self, from: data).first, let o = rad.data else { return nil }
        return (o, Self.dato(rad.oppdatert))
    }

    private func lastOpp() async throws {
        guard let settings else { return }
        let oppsett = lagOppsett(settings)
        var r = try await forespørsel("almanakk_oppsett?on_conflict=id")
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue("resolution=merge-duplicates,return=representation", forHTTPHeaderField: "Prefer")
        #if os(macOS)
        let enhet = "Mac"
        #else
        let enhet = "iPhone"
        #endif
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let body: [String: Any] = [
            "id": "tor",
            "data": try JSONSerialization.jsonObject(with: JSONEncoder().encode(oppsett)),
            "enhet": enhet,
            "oppdatert": f.string(from: Date())
        ]
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, svar) = try await URLSession.shared.data(for: r)
        let kode = (svar as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(kode) else { throw SynkFeil.server(kode) }
        if let rad = try? JSONDecoder().decode([Rad].self, from: data).first {
            d.set(Self.dato(rad.oppdatert), forKey: synketServer)
            sisteFraServer = rad.data
        }
        merkSynket()
    }

    enum SynkFeil: LocalizedError {
        case ikkeInnlogget, server(Int)
        var errorDescription: String? {
            switch self {
            case .ikkeInnlogget: return "Logg inn på nytt for å synke."
            case .server(let k): return "Synken feilet (HTTP \(k))."
            }
        }
    }

    // MARK: Innlogging i Supabase (som i Brev, men egen oppføring i nøkkelringen)

    enum Innlogging {
        struct Okt: Codable { var access_token: String; var refresh_token: String; var expires_at: Double; var email: String? }
        private struct Svar: Decodable { let access_token: String; let refresh_token: String; let expires_in: Double?; let user: Bruker? }
        private struct Bruker: Decodable { let email: String? }

        private static var base: [String: Any] {
            var q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: "no.sparhell.almanakk.synk",
                                    kSecAttrAccount as String: "gjoreliste-okt"]
            #if os(macOS)
            q[kSecUseDataProtectionKeychain as String] = true
            #endif
            return q
        }

        static func les() -> Okt? {
            var q = base
            q[kSecReturnData as String] = true
            q[kSecMatchLimit as String] = kSecMatchLimitOne
            var ut: AnyObject?
            guard SecItemCopyMatching(q as CFDictionary, &ut) == errSecSuccess, let d = ut as? Data else { return nil }
            return try? JSONDecoder().decode(Okt.self, from: d)
        }

        static func lagre(_ o: Okt?) {
            SecItemDelete(base as CFDictionary)
            guard let o, let d = try? JSONEncoder().encode(o) else { return }
            var q = base
            q[kSecValueData as String] = d
            q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            SecItemAdd(q as CFDictionary, nil)
        }

        struct InnloggingFeil: LocalizedError { let errorDescription: String? }

        private static func auth(_ grant: String, _ body: [String: Any]) async throws -> Okt {
            var c = URLComponents(string: AlmanakkSynk.supabaseURL + "/auth/v1/token")!
            c.queryItems = [URLQueryItem(name: "grant_type", value: grant)]
            var r = URLRequest(url: c.url!)
            r.httpMethod = "POST"
            r.setValue(AlmanakkSynk.nokkel, forHTTPHeaderField: "apikey")
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try JSONSerialization.data(withJSONObject: body)
            let (data, resp) = try await URLSession.shared.data(for: r)
            let kode = (resp as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(kode) else {
                if kode == 400 || kode == 401 { throw InnloggingFeil(errorDescription: "Feil e-post eller passord.") }
                throw InnloggingFeil(errorDescription: "Innloggingen feilet (HTTP \(kode)).")
            }
            let s = try JSONDecoder().decode(Svar.self, from: data)
            return Okt(access_token: s.access_token, refresh_token: s.refresh_token,
                       expires_at: Date().timeIntervalSince1970 + (s.expires_in ?? 3600), email: s.user?.email ?? les()?.email)
        }

        static func loggInn(epost: String, passord: String) async throws {
            lagre(try await auth("password", ["email": epost.trimmingCharacters(in: .whitespaces).lowercased(), "password": passord]))
        }

        /// Gyldig tilgangsnøkkel, fornyet ved behov. nil = ikke logget inn.
        static func tilgang() async -> String? {
            guard var o = les() else { return nil }
            if o.expires_at - 60 < Date().timeIntervalSince1970 {
                do { o = try await auth("refresh_token", ["refresh_token": o.refresh_token]); lagre(o) }
                catch is InnloggingFeil { lagre(nil); return nil }
                catch { return o.access_token }   // uten nett: prøv med den vi har
            }
            return o.access_token
        }
    }
}

/// Skjema for synk (Innstillinger → Synk med Mac/iPhone)
struct AlmanakkSynkView: View {
    @ObservedObject var synk = AlmanakkSynk.shared
    @State private var epost = ""
    @State private var passord = ""
    @State private var logger = false

    var body: some View {
        Form {
            if let som = synk.innloggetSom {
                Section {
                    LabeledContent("Logget inn som", value: som)
                    if let sist = synk.sistSynket {
                        LabeledContent("Sist synket", value: sist.formatted(.relative(presentation: .named)))
                    }
                    Button {
                        Task { await synk.synk() }
                    } label: {
                        HStack {
                            Text("Synk nå")
                            if synk.jobber { Spacer(); ProgressView().controlSize(.small) }
                        }
                    }
                    .disabled(synk.jobber)
                    Button("Logg ut", role: .destructive) { synk.loggUt() }
                } footer: {
                    Text("Kalendersett, standardkalender, skjulte kalendere, vær, varsler og «Skjul bursdager» er like på iPhone og Mac. Hendelsene synkes alltid gjennom Google.")
                }
            } else {
                Section {
                    TextField("E-post", text: $epost)
                        .textContentType(.username)
                        #if os(iOS)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        #endif
                        .autocorrectionDisabled()
                    SecureField("Passord", text: $passord)
                        .textContentType(.password)
                    Button {
                        Task {
                            logger = true
                            do { try await synk.loggInn(epost: epost, passord: passord); passord = "" }
                            catch { synk.feil = ErrorText.describe(error) }
                            logger = false
                        }
                    } label: {
                        HStack {
                            Text("Logg inn")
                            if logger { Spacer(); ProgressView().controlSize(.small) }
                        }
                    }
                    .disabled(logger || epost.isEmpty || passord.isEmpty)
                } footer: {
                    Text("Samme e-post og passord som i Gjøreliste. Gjøres én gang på iPhone og én gang på Mac.")
                }
            }
            if let feil = synk.feil {
                Section { Text(feil).foregroundStyle(.red) }
            }
        }
        .navigationTitle("Synk")
    }
}
