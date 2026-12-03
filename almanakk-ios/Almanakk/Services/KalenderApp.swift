import Foundation

/// Almanakks kroker for den felles kalenderen i felles/Kalender (3.12.2026).
/// Ligger i Services, så både iPhone- og Mac-appen får den.
@MainActor
enum KalenderApp {
    static let navn = "Almanakk"

    /// Feiltekst til brukeren
    static func beskriv(_ error: Error) -> String { ErrorText.describe(error) }

    /// Kalles når CalendarStore lages
    static func koble(_ store: CalendarStore) { WidgetBridge.shared.calendar = store }

    /// Kalles når hendelsene eller innstillingene er endret
    static func oppdatert() { WidgetBridge.shared.scheduleWrite() }
}
