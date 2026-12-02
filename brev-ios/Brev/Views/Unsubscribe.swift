import SwiftUI
import SwiftMail

/// Linjen øverst i e-posten mens Brev melder deg av, og resultatet
struct UnsubscribeStatusRow: View {
    let item: MailItem
    @ObservedObject private var unsubscriber = Unsubscriber.shared
    @Environment(\.openURL) private var openURL

    var body: some View {
        if let status = unsubscriber.status[item.id] {
            HStack(spacing: 10) {
                switch status {
                case .working:
                    ProgressView()
                    Text("Melder deg av …").foregroundStyle(.secondary)
                case .done(let text):
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text(text)
                case .needsPage(let url):
                    Image(systemName: "exclamationmark.circle").foregroundStyle(.orange)
                    Text("Siden må bekreftes").foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    Button("Åpne siden") { openURL(url) }
                case .failed(let text):
                    Image(systemName: "xmark.circle").foregroundStyle(.red)
                    Text(text).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .font(.subheadline)
            .frame(minHeight: 44)
            .padding(.horizontal, 12)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .accessibilityElement(children: .combine)
            .padding(.horizontal, 14)
        }
    }
}
