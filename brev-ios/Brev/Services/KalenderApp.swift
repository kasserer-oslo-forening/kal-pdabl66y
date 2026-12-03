import Foundation

/// Brevs kroker for den felles kalenderen i felles/Kalender (3.12.2026).
/// Ligger i Services, så både iPhone- og Mac-appen får den.
@MainActor
enum KalenderApp {
    static let navn = "Brev"

    /// Feiltekst til brukeren
    static func beskriv(_ error: Error) -> String { MailStore.describe(error) }

    /// Kalles når CalendarStore lages
    static func koble(_ store: CalendarStore) {}

    /// Kalles når hendelsene eller innstillingene er endret
    static func oppdatert() {}
}

/// Brev har ikke «Skjul bursdager» (det har Almanakk); den felles kalenderen spør etter innstillingen.
extension SettingsStore {
    var hideBirthdays: Bool { false }
    /// Uker på skjermen i månedsvisningen (Almanakk har det som innstilling; Brev viser 5 som før)
    var visibleWeeks: Int { 5 }
}
