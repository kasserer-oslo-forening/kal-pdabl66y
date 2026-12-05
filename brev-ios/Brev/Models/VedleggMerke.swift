import SwiftUI

/// Vedleggsmerket i lista: binders og filnavn i appens farge, så det synes med en gang at
/// e-posten (eller samtalen) har vedlegg (Tor 29.11 og 5.12.2026: vedlegg var alt for lite synlige).
/// Delt mellom iPhone og Mac.
struct VedleggMerke: View {
    let navn: [String]

    var body: some View {
        if let første = navn.first {
            Label(navn.count > 1 ? "\(første)  +\(navn.count - 1)" : første, systemImage: "paperclip")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.accent)
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Theme.accent.opacity(0.14), in: Capsule())
                .accessibilityLabel(navn.count == 1 ? "Vedlegg: \(første)" : "\(navn.count) vedlegg")
        }
    }
}
