// FELLES KALENDER (felles/Kalender) – se felles/README.md.
// «Skjul» i slettedialogen (Tor 3.12.2026): fjerner en hendelse bare fra Tors egen kalendervisning,
// uten å slette den hos Google og uten å sende avlysning til deltakerne. Nyttig for møter han
// har arrangert men ikke deltar på selv. Skjulte hendelser vises igjen fra Innstillinger.
import SwiftUI

/// Det som ble skjult sist, for angre-boblen
struct SkjultHendelse: Identifiable, Equatable {
    let id = UUID()
    let tittel: String
    let nøkkel: String
}

extension CalendarStore {
    /// Om hendelsen (eller hele serien den hører til) er skjult
    func erSkjult(_ event: CalEvent) -> Bool {
        let skjulte = settings.hiddenEvents
        guard !skjulte.isEmpty else { return false }
        if skjulte.contains(event.eventID) { return true }
        if let serie = event.recurringEventID, skjulte.contains(serie) { return true }
        return false
    }

    /// Skjuler hendelsen. `serie: true` skjuler alle forekomstene i en gjentakende serie.
    func skjul(_ event: CalEvent, serie: Bool = false) {
        let nøkkel = serie ? (event.recurringEventID ?? event.eventID) : event.eventID
        settings.hiddenEvents.insert(nøkkel)
        sistSkjult = SkjultHendelse(tittel: event.title, nøkkel: nøkkel)
        KalenderApp.oppdatert()
        if settings.eventAlerts { Task { await scheduleAlerts() } }
    }

    /// Angrer siste «Skjul»
    func angreSkjul() {
        guard let s = sistSkjult else { return }
        settings.hiddenEvents.remove(s.nøkkel)
        sistSkjult = nil
        KalenderApp.oppdatert()
        if settings.eventAlerts { Task { await scheduleAlerts() } }
    }

    /// Viser alle skjulte hendelser igjen
    func visAlleSkjulte() {
        settings.hiddenEvents = []
        sistSkjult = nil
        KalenderApp.oppdatert()
        if settings.eventAlerts { Task { await scheduleAlerts() } }
    }
}

/// Liten boble nederst med «Angre», som i Mail (CLAUDE.md: angre-boble, Tor 1.12.2026)
struct SkjulAngreBoble: ViewModifier {
    @ObservedObject var calendar: CalendarStore

    func body(content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            if let s = calendar.sistSkjult {
                HStack(spacing: 14) {
                    Text("«\(s.tittel)» er skjult")
                        .font(.subheadline)
                        .lineLimit(1)
                    Button("Angre") {
                        withAnimation(.spring) { calendar.angreSkjul() }
                    }
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.borderless)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .background(.regularMaterial, in: Capsule())
                .padding(.bottom, 24)
                .padding(.horizontal, 16)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .task(id: s.id) {
                    try? await Task.sleep(for: .seconds(6))
                    if calendar.sistSkjult?.id == s.id {
                        withAnimation(.spring) { calendar.sistSkjult = nil }
                    }
                }
            }
        }
        .animation(.spring, value: calendar.sistSkjult)
    }
}

extension View {
    /// Angre-boblen etter «Skjul». Legg den på kalenderens hovedvisning.
    func skjulAngreBoble(_ calendar: CalendarStore) -> some View {
        modifier(SkjulAngreBoble(calendar: calendar))
    }
}
