import SwiftUI

/// Merke på e-post som bare ligger i en «skjult» innboks (Tor 2.12.2026).
/// Innboksen er skjult fordi e-posten skal komme til en annen konto (f.eks. tor@sparhell.no → Gmail).
/// Vises den likevel, kom den ikke fram dit, og det skal synes.
struct SkjultInnboksMerke: View {
    let konto: String

    var body: some View {
        Label("Bare i \(konto)", systemImage: "tray.and.arrow.down.fill")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.orange)
            .lineLimit(1)
            .accessibilityLabel("Ligger bare i innboksen til \(konto), ikke i den andre kontoen")
            .help("Innboksen til \(konto) er skjult fordi e-posten skal komme til en annen konto. Denne kom ikke dit, så den vises her.")
    }
}
