import SwiftUI

// FELLES KALENDER (felles/Kalender, 3.12.2026) – brukes av skjemaene på iPhone og Mac.

/// Appens tillegg til hendelsesskjemaet. Brev gir kontakter fra e-posten og fjerner forslaget når hendelsen lagres.
struct KalenderTillegg {
    /// Flere forslag til deltakere (navn, adresse) for teksten som skrives
    var kontakter: @MainActor (String) -> [(navn: String, adresse: String)] = { _ in [] }
    /// Kalles når hendelsen er lagret
    var lagret: @MainActor (EventDraft) -> Void = { _ in }
}

extension EnvironmentValues {
    @Entry var kalenderTillegg = KalenderTillegg()
}
