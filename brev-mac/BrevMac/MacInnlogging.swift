import SwiftUI

// Innloggingen til gjørelista skal synes, ikke gjemmes i Innstillinger (Tor 2.12.2026, regel for alle Mac-appene).
// Uten den virker ikke regler og filtre fra iPhone, Send senere fra serveren, gjøremål og standardsignaturer.

/// Arket som kommer ved oppstart når Brev ikke er logget inn i gjørelista
struct MacInnloggingArk: View {
    @Environment(\.dismiss) private var dismiss
    var ferdig: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Label("Logg inn i gjørelista", systemImage: "person.crop.circle.badge.exclamationmark")
                    .font(.title2.weight(.semibold))
                Text("Brev på Macen trenger innloggingen for å hente reglene og filtrene fra iPhone, sende «Send senere» fra serveren, lage gjøremål og hente standardsignaturene. Uten den blir for eksempel e-post som en regel skulle ryddet bort, liggende i innboksen.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding([.horizontal, .top], 20)
            GjorelisteInnloggingView()
                .formStyle(.grouped)
            HStack {
                Spacer()
                Button("Senere") { lukk() }
                    .keyboardShortcut(.cancelAction)
                Button("Ferdig") { lukk() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(GjorelisteInnlogging.innloggetSom == nil)
            }
            .padding()
        }
        .frame(width: 500, height: 440)
    }

    private func lukk() {
        ferdig()
        dismiss()
    }
}

/// Fast linje nederst i sidemenyen så lenge Brev ikke er logget inn
struct MacInnloggingLinje: View {
    var loggInn: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Ikke logget inn i gjørelista", systemImage: "exclamationmark.triangle.fill")
                .font(.callout.weight(.semibold))
                .foregroundStyle(.orange)
            Text("Regler, filtre, Send senere og gjøremål virker ikke.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Button("Logg inn …", action: loggInn)
                .buttonStyle(.borderedProminent)
                .tint(.orange)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
        .padding(10)
    }
}
