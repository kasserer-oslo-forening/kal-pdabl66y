import Foundation
import WidgetKit

/// Felles for klokkeappen og klokke-widgeten (Apple Watch, 4.12.2026).
/// Nøkkelen og siste øyeblikksbilde ligger i App Group-en på klokka.
/// Widgeten henter ferske data fra Supabase (RPC `klokke_hent`) og bruker det lagrede bildet uten nett.
enum KlokkeData {
    private static var defaults: UserDefaults { Shared.defaults }
    private static let nokkelKey = "klokkeNokkel"
    private static let snapKey = "klokkeSnap"

    static var nokkel: String? { defaults.string(forKey: nokkelKey) }
    static var tilkoblet: Bool { nokkel != nil }

    static func lagre(nokkel: String) { defaults.set(nokkel, forKey: nokkelKey) }

    static func lagre(snap: Data) {
        guard (try? JSONDecoder().decode(WidgetSnapshot.self, from: snap)) != nil else { return }
        defaults.set(snap, forKey: snapKey)
    }

    /// Siste lagrede bilde. Poengene gjelder bare den dagen telefonen skrev dem.
    static func lagret() -> WidgetSnapshot {
        guard let d = defaults.data(forKey: snapKey),
              let s = try? JSONDecoder().decode(WidgetSnapshot.self, from: d) else { return .empty }
        return gjeldende(s)
    }

    static func gjeldende(_ snap: WidgetSnapshot) -> WidgetSnapshot {
        var s = snap
        if s.day != ShortDate.today {
            s.points = 0
            s.doneToday = 0
            if s.lukket != nil { s.lukket = 0 }
            s.urgentLeft = s.items.filter(\.urgent).count
        }
        return s
    }

    /// Henter ferskt bilde fra Supabase og lagrer det. Faller tilbake på det lagrede.
    static func hent() async -> WidgetSnapshot {
        guard let n = nokkel else { return lagret() }
        var req = URLRequest(url: Supabase.url.appendingPathComponent("rest/v1/rpc/klokke_hent"))
        req.httpMethod = "POST"
        req.timeoutInterval = 12
        req.setValue(Supabase.nokkel, forHTTPHeaderField: "apikey")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["p_app": "gjoreliste", "p_nokkel": n])
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              (try? JSONDecoder().decode(WidgetSnapshot.self, from: data)) != nil else { return lagret() }
        defaults.set(data, forKey: snapKey)
        return lagret()
    }

    /// Hvor viktig widgeten er akkurat nå, så Smart Stack viser den når det passer (0–100).
    static func relevans(_ s: WidgetSnapshot, ved d: Date) -> Float {
        guard s.loggedIn else { return 0 }
        // En oppgave med klokkeslett som nettopp har dukket opp, er viktigst.
        if s.items.contains(where: { i in i.appears(on: d).map { $0 <= d && d.timeIntervalSince($0) < 3_600 } ?? false }) {
            return 90
        }
        let igjen = s.visible(at: d).urgentLeft
        if igjen > 0 { return Float(min(70, 40 + igjen * 3)) }
        return s.items.isEmpty ? 1 : 15
    }
}
