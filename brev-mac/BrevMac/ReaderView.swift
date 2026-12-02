import SwiftUI
import SwiftMail
import WebKit

/// Høyre kolonne: viser valgt e-post, eller hvor mange som er valgt
struct ReaderContainer: View {
    @EnvironmentObject var mail: MailStore
    @EnvironmentObject var state: MacState

    var body: some View {
        let selected = state.selection.compactMap { mail.item($0) }
        if selected.count == 1, let item = selected.first {
            ReaderView(item: item)
                .id(item.id)
        } else if selected.count > 1 {
            ContentUnavailableView("\(selected.count) e-poster valgt", systemImage: "tray.full",
                                   description: Text("Bruk menyen E-post eller høyreklikk for å arkivere, slette eller feste alle."))
        } else {
            ContentUnavailableView("Ingen e-post valgt", systemImage: "envelope")
        }
    }
}

struct ReaderView: View {
    let item: MailItem
    @EnvironmentObject var mail: MailStore
    @EnvironmentObject var accounts: AccountStore
    @EnvironmentObject var state: MacState
    @Environment(\.openWindow) private var openWindow
    @State private var message: Message?
    @State private var loadError: String?

    /// Alle e-postene i samtalen denne e-posten hører til (bare denne hvis den står alene)
    private var samtale: [MailItem] {
        let alle = MailStore.collapseThreads(mail.visibleItems).members
        if let funnet = alle.values.first(where: { $0.contains { $0.id == item.id } }) { return funnet }
        return [item]
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
        }
        .background(.background)
        .toolbar {
            ToolbarItemGroup {
                Button { compose { .reply(item, $0, all: false) } } label: {
                    Label("Svar", systemImage: "arrowshape.turn.up.left")
                }
                .help("Svar (⌘R)")
                Button { compose { .reply(item, $0, all: true) } } label: {
                    Label("Svar alle", systemImage: "arrowshape.turn.up.left.2")
                }
                .help("Svar alle (⇧⌘R)")
                Button { compose { .forward(item, $0) } } label: {
                    Label("Videresend", systemImage: "arrowshape.turn.up.right")
                }
                .help("Videresend (⇧⌘F)")
            }
            ToolbarSpacer(.fixed)
            ToolbarItemGroup {
                if Fiken.looksLikeInvoice(item) {
                    Button { Task { await mail.sendToFiken(item) } } label: {
                        Label(Fiken.sentDate(item) == nil ? "Send til Fiken" : "Sendt til Fiken",
                              systemImage: Fiken.sentDate(item) == nil ? "doc.text.magnifyingglass" : "checkmark.circle")
                    }
                    .help("Send fakturaen til Fiken")
                }
                Button { remove { for i in samtale { await mail.archive(i) } } } label: {
                    Label("Arkiver", systemImage: "archivebox")
                }
                .help("Arkiver (⌃⌘A)")
                Button { remove { for i in samtale { await mail.trash(i) } } } label: {
                    Label("Slett", systemImage: "trash")
                }
                .help("Slett (⌘⌫)")
                Button { Task { await mail.toggleFlag(item) } } label: {
                    Label(item.isFlagged ? "Løsne" : "Fest", systemImage: item.isFlagged ? "pin.slash" : "pin")
                }
                .help(item.isFlagged ? "Løsne" : "Fest")
                Menu {
                    if mail.snoozeDate(for: item) != nil {
                        Button("Avbryt utsettelse") { mail.unsnooze(item) }
                    } else {
                        ForEach(SnoozeOption.options()) { option in
                            Button("\(option.title) (\(option.whenText))") {
                                mail.snooze(item, until: option.date)
                                state.selection = []
                            }
                        }
                    }
                } label: {
                    Label("Utsett", systemImage: "clock")
                }
                .help("Utsett")
            }
        }
        .task {
            do {
                let loaded = try await mail.message(for: item)
                message = loaded
                await mail.scanIfNeeded(item, loaded)
            } catch {
                loadError = MailStore.describe(error)
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(item.subject)
                .font(.title2.weight(.semibold))
                .textSelection(.enabled)
            HStack(alignment: .top, spacing: 10) {
                Avatar(name: item.senderName, key: item.senderAddress.isEmpty ? item.senderName : item.senderAddress, size: 38)
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(item.senderName).fontWeight(.semibold)
                        Text(item.senderAddress).foregroundStyle(.secondary)
                    }
                    .textSelection(.enabled)
                    if !item.toLine.isEmpty {
                        Text("Til: \(item.toLine)").font(.callout).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    Text(DateText.long.string(from: item.date)).font(.callout).foregroundStyle(.secondary)
                    if let acc = accounts.account(item.accountID), accounts.active.count > 1 {
                        Label(acc.label, systemImage: "circle.fill")
                            .font(.caption)
                            .foregroundStyle(acc.color)
                    }
                }
            }
            // Resten av samtalen (lista viser den som én rad), nyeste først. Klikk for å lese.
            if samtale.count > 1 {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(samtale.count) e-poster i samtalen").font(.caption).foregroundStyle(.secondary)
                    ForEach(samtale) { del in
                        Button {
                            state.selection = [del.id]
                        } label: {
                            HStack {
                                Image(systemName: del.id == item.id ? "envelope.open.fill" : "envelope")
                                    .foregroundStyle(del.id == item.id ? Theme.accent : .secondary)
                                Text(del.senderName).fontWeight(del.id == item.id ? .semibold : .regular)
                                Text(del.preview ?? "").foregroundStyle(.secondary).lineLimit(1)
                                Spacer()
                                Text(DateText.list(del.date)).foregroundStyle(.secondary)
                            }
                            .font(.callout)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(del.id == item.id)
                    }
                }
                .padding(10)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
            }
            if let suggestion = mail.suggestion(for: item.id) {
                HStack {
                    Image(systemName: "calendar.badge.plus").foregroundStyle(Theme.accent)
                    Text("Forslag: \(suggestion.title) – \(suggestion.whenText)")
                    Spacer()
                    Button("Ignorer") { mail.dismissSuggestion(item.id) }
                }
                .font(.callout)
                .padding(10)
                .background(Theme.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding(20)
    }

    @ViewBuilder
    private var content: some View {
        if let message {
            if let html = message.htmlBody, !html.isEmpty {
                MacHTMLView(html: html)
            } else {
                ScrollView {
                    Text(message.textBody ?? "")
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(20)
                }
            }
        } else if let loadError {
            ContentUnavailableView("Kunne ikke hente e-posten", systemImage: "exclamationmark.triangle",
                                   description: Text(loadError))
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func compose(_ make: @escaping (Message?) -> ComposeContext) {
        let context = make(message)
        openWindow(id: "compose", value: state.newCompose(context))
    }

    private func remove(_ action: @escaping () async -> Void) {
        // Gå til neste e-post i lista, som i Apple Mail
        let next = mail.neighbor(after: item)
        state.selection = next.map { [$0.id] } ?? []
        Task { await action() }
    }
}

/// HTML-e-post. Lenker åpnes i nettleseren, ikke i appen. Skript er slått av.
struct MacHTMLView: NSViewRepresentable {
    let html: String
    @Environment(\.colorScheme) private var scheme

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        view.setValue(false, forKey: "drawsBackground")
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {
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
          body { font: -apple-system-body; font-size: 14px; margin: 20px; word-wrap: break-word; background: #fff; color: #111; }
          img { max-width: 100% !important; height: auto !important; }
          table { max-width: 100% !important; }
          blockquote { border-left: 3px solid #ccd; margin-left: 0; padding-left: 10px; color: #556; }
        </style></head><body>\(html)</body></html>
        """
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var loaded: String?

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
            if action.navigationType == .linkActivated, let url = action.request.url {
                NSWorkspace.shared.open(url)
                decisionHandler(.cancel)
            } else {
                decisionHandler(.allow)
            }
        }
    }
}
