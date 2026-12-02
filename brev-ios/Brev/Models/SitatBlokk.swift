import SwiftUI

/// Sitatet under svaret i skrivevinduet: en grønn strek i stedet for «>»-linjer, som i Spark (Tor 2.12.2026).
/// Lukket viser den de første linjene; pilen viser hele sitatet, krysset fjerner det.
/// Delt mellom iPhone og Mac (ligger i Models fordi den mappen er delt).
struct SitatBlokk: View {
    let hode: String
    let tekst: String
    var linjer = 3
    let fjern: () -> Void
    @State private var åpen = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(Color.green)
                .frame(width: 3)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(hode)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Button {
                        withAnimation(reduceMotion ? nil : .spring(duration: 0.3)) { åpen.toggle() }
                    } label: {
                        Image(systemName: åpen ? "chevron.up.circle" : "chevron.down.circle")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(åpen ? "Vis mindre av sitatet" : "Vis hele sitatet")
                    Button(action: fjern) { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Fjern sitatet")
                        #if os(macOS)
                        .help("Fjern sitatet fra svaret")
                        #endif
                }
                if åpen {
                    ScrollView {
                        Text(tekst.trimmingCharacters(in: .whitespacesAndNewlines))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 260)
                } else {
                    Text(tekst.trimmingCharacters(in: .whitespacesAndNewlines))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(linjer)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}
