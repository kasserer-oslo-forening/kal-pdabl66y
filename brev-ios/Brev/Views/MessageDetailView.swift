import SwiftUI
import WebKit
import QuickLook
import SwiftMail

struct MessageDetailView: View {
    let itemID: String
    @Binding var compose: ComposeContext?
    @Binding var path: [MailItem]
    @EnvironmentObject var mail: MailStore
    @EnvironmentObject var accounts: AccountStore
    @EnvironmentObject var settings: SettingsStore
    @Environment(\.dismiss) private var dismiss
    @State private var moving: MailItem?
    @State private var addingEvent: EventDraft?

    @State private var message: Message?
    @State private var loadError: String?
    @State private var item: MailItem?
    @State private var previewURL: URL?
    @State private var composingTask: TaskComposeRequest?
    @EnvironmentObject var tasks: TaskStore

    var body: some View {
        VStack(spacing: 0) {
            if let item {
                header(item)
                if let suggestion = mail.suggestion(for: item.id) {
                    SuggestionBanner(suggestion: suggestion) {
                        addingEvent = suggestion.draft(from: item.id, subject: item.subject, sender: item.senderName)
                    } onDismiss: {
                        mail.dismissSuggestion(item.id)
                    }
                }
                TaskBanner(item: item, composing: $composingTask)
                Divider()
                content
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .task {
            item = mail.item(itemID)
            guard let current = item else { return }
            if settings.markReadOnOpen { await mail.markSeen(current) }
            do {
                let loaded = try await mail.message(for: current)
                message = loaded
                await mail.scanIfNeeded(current, loaded)
            } catch {
                loadError = MailStore.describe(error)
            }
        }
        .quickLookPreview($previewURL)
        .sheet(item: $composingTask) { request in
            TaskComposerView(item: request.item, suggestion: request.suggestion)
        }
        .sheet(item: $addingEvent) { draft in
            EventEditorView(draft: draft)
        }
        .sheet(item: $moving) { target in
            FolderPicker(accountID: target.accountID) { folder in
                act(on: target) { await mail.move(target, to: folder) }
            }
        }
        .onReceive(mail.$items) { items in
            if let fresh = items.first(where: { $0.id == itemID }) { item = fresh }
        }
    }

    // MARK: Topp

    private func header(_ item: MailItem) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(item.subject)
                .font(.title3.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)

            HStack(alignment: .top, spacing: 12) {
                Avatar(name: item.senderName, key: item.senderAddress, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.senderName).font(.headline)
                    if item.senderAddress != item.senderName {
                        Text(item.senderAddress).font(.caption).foregroundStyle(.secondary)
                    }
                    if !item.toLine.isEmpty {
                        Text("Til: \(item.toLine)").font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    Text(DateText.list(item.date)).font(.caption).foregroundStyle(.secondary)
                    if let acc = accounts.account(item.accountID), accounts.accounts.count > 1 {
                        Text(acc.label)
                            .font(.caption2.weight(.medium))
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(acc.color.opacity(0.15), in: Capsule())
                            .foregroundStyle(acc.color)
                    }
                }
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Innhold

    @ViewBuilder
    private var content: some View {
        if let message {
            VStack(spacing: 0) {
                if let html = message.htmlBody {
                    HTMLView(html: html)
                } else {
                    ScrollView {
                        Text(message.textBody ?? "")
                            .font(.body)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding()
                    }
                }
                if !message.attachments.isEmpty {
                    attachmentBar(message)
                }
            }
        } else if let loadError {
            ContentUnavailableView("Kunne ikke hente e-posten", systemImage: "exclamationmark.triangle",
                                   description: Text(loadError))
        } else {
            ProgressView().frame(maxHeight: .infinity)
        }
    }

    private func attachmentBar(_ message: Message) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack {
                ForEach(Array(message.attachments.enumerated()), id: \.offset) { _, part in
                    Button { open(part) } label: {
                        Label(part.suggestedFilename, systemImage: "paperclip")
                            .font(.caption)
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(.thinMaterial, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal).padding(.vertical, 8)
        }
        .background(.bar)
    }

    /// Lagrer vedlegget midlertidig og åpner det i forhåndsvisning (der det også kan deles/lagres).
    private func open(_ part: MessagePart) {
        guard let data = part.decodedData() else { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(part.suggestedFilename)
        do {
            try data.write(to: url, options: .atomic)
            previewURL = url
        } catch {
            loadError = MailStore.describe(error)
        }
    }

    /// Arkiver/slett/flytt, og gå så til neste e-post eller tilbake til lista (som valgt i innstillingene)
    private func act(on item: MailItem, _ action: @escaping () async -> Void) {
        let next = settings.afterAction == .next ? mail.neighbor(after: item) : nil
        Task {
            await action()
            if let next {
                path = [next]
            } else {
                dismiss()
            }
        }
    }

    // MARK: Verktøylinje

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            if let item {
                Button {
                    Task { await mail.toggleFlag(item) }
                } label: {
                    Image(systemName: item.isFlagged ? "pin.fill" : "pin")
                }
                .tint(Theme.flag)
            }
        }
        ToolbarItemGroup(placement: .bottomBar) {
            if let item {
                Button {
                    act(on: item) { await mail.archive(item) }
                } label: { Image(systemName: "archivebox") }

                Spacer()
                Button {
                    act(on: item) { await mail.trash(item) }
                } label: { Image(systemName: "trash") }

                Spacer()
                Button { moving = item } label: { Image(systemName: "folder") }

                Spacer()
                Button {
                    Task { await mail.toggleSeen(item) }
                } label: {
                    Image(systemName: item.isSeen ? "envelope.badge" : "envelope.open")
                }

                Spacer()
                Menu {
                    Button { compose = .forward(item, message) } label: {
                        Label("Videresend", systemImage: "arrowshape.turn.up.right")
                    }
                    Button { compose = .reply(item, message, all: true) } label: {
                        Label("Svar alle", systemImage: "arrowshape.turn.up.left.2")
                    }
                    Divider()
                    Button { composingTask = TaskComposeRequest(item: item, suggestion: tasks.suggestion(for: item)) } label: {
                        Label("Lag gjøremål", systemImage: "checklist")
                    }
                    Menu {
                        SnoozeMenuItems(item: item) { if !path.isEmpty { path.removeLast() } }
                    } label: {
                        Label("Utsett", systemImage: "clock")
                    }
                } label: {
                    Image(systemName: "arrowshape.turn.up.right")
                }

                Spacer()
                Button { compose = .reply(item, message, all: false) } label: {
                    Image(systemName: "arrowshape.turn.up.left.fill")
                }
            }
        }
    }
}

/// Viser HTML-e-post. Lenker åpnes i Safari, ikke inne i appen.
struct HTMLView: UIViewRepresentable {
    let html: String

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.dataDetectorTypes = [.link, .phoneNumber, .address, .calendarEvent]
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        view.isOpaque = false
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        guard context.coordinator.loaded != html else { return }
        context.coordinator.loaded = html
        view.loadHTMLString(Self.wrap(html), baseURL: nil)
    }

    private static func wrap(_ html: String) -> String {
        """
        <!doctype html><html><head>
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <style>
          :root { color-scheme: light; }
          body { font: -apple-system-body; margin: 14px; word-wrap: break-word; background: #fff; }
          img { max-width: 100% !important; height: auto !important; }
          table { max-width: 100% !important; }
          blockquote { border-left: 3px solid #ccd; margin-left: 0; padding-left: 10px; color: #556; }
        </style></head><body>\(html)</body></html>
        """
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var loaded: String?

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if action.navigationType == .linkActivated, let url = action.request.url {
                UIApplication.shared.open(url)
                decisionHandler(.cancel)
            } else {
                decisionHandler(.allow)
            }
        }
    }
}
