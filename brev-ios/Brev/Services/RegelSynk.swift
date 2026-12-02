import Foundation

/// Reglene deles mellom iPhone og Mac via tabellen brev_push_oppsett (kolonnen regler, som push-serveren også bruker).
/// Endret her siden sist synk → lastes opp. Ellers, nyere på serveren → hentes ned (Tor 2.12.2026).
enum RegelSynk {
    private struct Rad: Decodable { let regler: [MailRule]?; let oppdatert: String? }
    private static let endretNøkkel = "brev.reglerEndret"
    private static let synketNøkkel = "brev.reglerSynket"

    private static func hent() async -> (regler: [MailRule], oppdatert: Date)? {
        guard let tilgang = await GjorelisteInnlogging.tilgang(),
              let url = URL(string: Secrets.supabaseURL + "/rest/v1/brev_push_oppsett?select=regler,oppdatert&limit=1") else { return nil }
        var r = URLRequest(url: url)
        r.setValue(Secrets.supabaseAnonKey, forHTTPHeaderField: "apikey")
        r.setValue("Bearer " + tilgang, forHTTPHeaderField: "Authorization")
        guard let (data, response) = try? await URLSession.shared.data(for: r),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let rad = (try? JSONDecoder().decode([Rad].self, from: data))?.first else { return nil }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let tekst = (rad.oppdatert ?? "").replacingOccurrences(of: " ", with: "T")
        let dato = f.date(from: tekst) ?? f.date(from: tekst + ":00") ?? .distantPast
        return (rad.regler ?? [], dato)
    }

    static func lastOpp(_ regler: [MailRule]) async {
        guard let data = try? JSONEncoder().encode(regler),
              let json = try? JSONSerialization.jsonObject(with: data) else { return }
        if (try? await PushAPI.rpc("brev_push_regler", ["p_regler": json])) != nil {
            UserDefaults.standard.set(Date(), forKey: synketNøkkel)
        }
    }

    @MainActor
    static func synk(_ settings: SettingsStore) async {
        let d = UserDefaults.standard
        let synket = d.object(forKey: synketNøkkel) as? Date ?? .distantPast
        let endret = d.object(forKey: endretNøkkel) as? Date ?? .distantPast
        if endret > synket {
            await lastOpp(settings.rules)
            return
        }
        guard let server = await hent(), server.oppdatert > synket else { return }
        if server.regler != settings.rules { settings.rules = server.regler }
        d.set(Date(), forKey: synketNøkkel)
    }
}
