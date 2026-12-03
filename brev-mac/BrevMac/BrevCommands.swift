import SwiftUI

/// Menylinjen med hurtigtaster, som i Apple Mail
struct BrevCommands: Commands {
    @ObservedObject var mail: MailStore
    @ObservedObject var state: MacState
    @ObservedObject var settings: SettingsStore
    @Environment(\.openWindow) private var openWindow

    private var selected: [MailItem] {
        state.selection.compactMap { mail.item($0) }
    }

    private var single: MailItem? { selected.count == 1 ? selected.first : nil }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Ny e-post") {
                openWindow(id: "compose", value: state.newCompose(.new(accountID: mail.defaultAccountID)))
            }
            .keyboardShortcut("n")
        }

        CommandMenu("Postkasse") {
            Button("Hent ny e-post") { Task { await mail.refresh() } }
                .keyboardShortcut("n", modifiers: [.command, .shift])
            Divider()
            Button("Alle innbokser") { state.sidebar = .inbox(nil) }
                .keyboardShortcut("1")
            Button("Ulest") { state.sidebar = .unread }
                .keyboardShortcut("2")
            Button("Festet") { state.sidebar = .pinned }
                .keyboardShortcut("3")
            Button("Utsatt") { state.sidebar = .snoozed }
                .keyboardShortcut("4")
            Button("Sendt") { state.sidebar = .folder(.sent) }
                .keyboardShortcut("5")
            Button("Kladd") { state.sidebar = .folder(.drafts) }
                .keyboardShortcut("6")
        }

        CommandMenu("E-post") {
            Button("Svar") { reply(all: false) }
                .keyboardShortcut("r")
                .disabled(single == nil)
            Button("Svar alle") { reply(all: true) }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(single == nil)
            Button("Videresend") { forward() }
                .keyboardShortcut("f", modifiers: [.command, .shift])
                .disabled(single == nil)
            Divider()
            Button("Arkiver") { act { await mail.archive($0) } }
                .keyboardShortcut("a", modifiers: [.command, .control])
                .disabled(selected.isEmpty)
            Button("Slett") { act { await mail.trash($0) } }
                .keyboardShortcut(.delete, modifiers: [.command])
                .disabled(selected.isEmpty)
            Button("Fest / løsne") { act { await mail.toggleFlag($0) } }
                .keyboardShortcut("l", modifiers: [.command, .shift])
                .disabled(selected.isEmpty)
            Button("Merk som lest / ulest") { act { await mail.toggleSeen($0) } }
                .keyboardShortcut("u", modifiers: [.command, .shift])
                .disabled(selected.isEmpty)
            Button("Utsett …") { state.snoozing = single }
                .keyboardShortcut("s", modifiers: [.command, .control])
                .disabled(single == nil)
        }
    }

    private func act(_ action: @escaping (MailItem) async -> Void) {
        let items = selected
        state.selection = []
        Task { for item in items { await action(item) } }
    }

    private func reply(all: Bool) {
        guard let item = single else { return }
        Task {
            let message = try? await mail.message(for: item)
            state.svarInline(.reply(item, message, all: all), itemID: item.id, openWindow: openWindow)
        }
    }

    private func forward() {
        guard let item = single else { return }
        Task {
            let message = try? await mail.message(for: item)
            state.svarInline(.forward(item, message), itemID: item.id, openWindow: openWindow)
        }
    }
}
