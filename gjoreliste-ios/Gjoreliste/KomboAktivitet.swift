import Foundation
import ActivityKit

/// Kombo-nedtellingen i Dynamic Island (Tor 3.12.2026). Bare iPhone; Mac-appen har ikke denne fila.
@MainActor
enum KomboAktivitet {
    private static var slutt: Task<Void, Never>?

    /// k oppgaver på rad, siste nå. Komboen ryker 10 minutter etter siste oppgave.
    static func oppdater(k: Int, poeng: Int) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let til = Date().addingTimeInterval(600)
        let state = KomboAttributes.ContentState(k: k, slutt: til, nesteBonus: min(20, 5 * max(1, k - 1)), poeng: poeng)
        let innhold = ActivityContent(state: state, staleDate: til)
        Task {
            if let a = Activity<KomboAttributes>.activities.first {
                await a.update(innhold)
            } else {
                _ = try? Activity.request(attributes: KomboAttributes(), content: innhold)
            }
        }
        // Avslutt når tiden er ute (om appen fortsatt kjører; ellers blir den «utløpt» og forsvinner av seg selv)
        slutt?.cancel()
        slutt = Task {
            try? await Task.sleep(for: .seconds(601))
            guard !Task.isCancelled else { return }
            await avslutt()
        }
    }

    static func avslutt() async {
        for a in Activity<KomboAttributes>.activities {
            await a.end(nil, dismissalPolicy: .after(Date().addingTimeInterval(30)))
        }
    }

    /// Rydder bort en kombo som er utløpt (kalles når appen åpnes).
    static func ryddUtlopt() {
        Task {
            for a in Activity<KomboAttributes>.activities where a.content.state.slutt < Date() {
                await a.end(nil, dismissalPolicy: .immediate)
            }
        }
    }
}
