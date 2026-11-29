import SwiftUI
import SwiftMail

/// Lista i midten. Velg med klikk, ⇧/⌘-klikk for flere. Sveip med to fingre på styreflaten.
struct MessageListView: View {
    @EnvironmentObject var mail: MailStore
    @EnvironmentObject var accounts: AccountStore
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var state: MacState
    @Environment(\.openWindow) private var openWindow
    @State private var search = ""
    @State private var searchScope: SearchScope = .current

    private var isSearchActive: Bool { !search.trimmingCharacters(in: .whitespaces).isEmpty }

    private var items: [MailItem] {
        isSearchActive ? mail.searchResults : mail.visibleItems
    }

    private var isDrafts: Bool { mail.scope == .folder(.drafts) }
    private var showsRecipient: Bool {
        if case .folder(let f) = mail.scope { return f.showsRecipient }
        return false
    }

    var body: some View {
        List(selection: $state.selection) {
            ForEach(errorLines, id: \.self) { line in
                Label(line, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
            }
            if isSearchActive {
                HStack(spacing: 6) {
                    if mail.isSearching { ProgressView().controlSize(.small) }
                    Text(searchStatus).font(.caption).foregroundStyle(.secondary)
                }
            }
            ForEach(DateSections.group(items, enabled: mail.scope != .snoozed)) { section in
                Section {
                    ForEach(section.items) { item in
                        row(item)
                    }
                } header: {
                    if let title = section.title { Text(title) }
                }
            }
        }
        .listStyle(.inset)
        .contextMenu(forSelectionType: String.self) { ids in
            menu(for: ids.compactMap { mail.item($0) })
        } primaryAction: { ids in
            // Dobbeltklikk: kladd åpnes for redigering, annen e-post i eget vindu som svar
            guard let id = ids.first, let item = mail.item(id) else { return }
            if isDrafts {
                Task {
                    let message = try? await mail.message(for: item)
                    openWindow(id: "compose", value: state.newCompose(.fromDraft(item, message)))
                }
            }
        }
        .onDeleteCommand {
            let selected = state.selection.compactMap { mail.item($0) }
            state.selection = []
            Task { for item in selected { await mail.trash(item) } }
        }
        // Fritekst, "eksakt frase", fra:/til:/emne: – i denne mappen (som Spark) eller alle mapper
        .searchable(text: $search, placement: .toolbar, prompt: "Søk i \(title.lowercased())")
        .searchScopes($searchScope) {
            Text(title).tag(SearchScope.current)
            Text("Alle mapper").tag(SearchScope.all)
        }
        .searchSuggestions { suggestions }
        .onSubmit(of: .search) {
            mail.rememberSearch(search)
            Task { await mail.search(search, scope: searchScope, force: true) }
        }
        .task(id: "\(search)|\(searchScope.rawValue)|\(title)") {
            guard isSearchActive else {
                mail.clearSearch()
                return
            }
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            await mail.search(search, scope: searchScope)
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { mail.rememberSearch(search) }
        }
        .navigationTitle(title)
        .navigationSubtitle(subtitle)
        .animation(.smooth(duration: 0.3), value: items.map(\.id))
        .overlay {
            if items.isEmpty {
                if mail.isLoading || mail.loadingFolder != nil {
                    ProgressView()
                } else if isSearchActive {
                    if mail.isSearching { ProgressView() } else { ContentUnavailableView.search(text: search) }
                } else {
                    ContentUnavailableView("Ingen e-post her", systemImage: "tray")
                }
            }
        }
        .overlay(alignment: .bottom) { MacUndoSendBar() }
        .onChange(of: state.selection) { _, ids in
            guard settings.markReadOnOpen, ids.count == 1, let id = ids.first, let item = mail.item(id),
                  !item.isSeen else { return }
            Task {
                try? await Task.sleep(for: .seconds(1))
                if state.selection == [id] { await mail.markSeen(item) }
            }
        }
    }

    private func row(_ item: MailItem) -> some View {
        MacMessageRow(item: item,
                      account: accounts.account(item.accountID),
                      showAccount: mail.accountFilter == nil && accounts.inboxAccounts.count > 1,
                      showRecipient: showsRecipient,
                      snoozedUntil: mail.snoozeDate(for: item))
            .tag(item.id)
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        swipeButton(settings.swipeLeftFirst, item)
                        swipeButton(settings.swipeLeftSecond, item)
                    }
                    .swipeActions(edge: .leading, allowsFullSwipe: true) {
                        swipeButton(settings.swipeRightFirst, item)
                        swipeButton(settings.swipeRightSecond, item)
                    }
    }

    @ViewBuilder
    private var suggestions: some View {
        let typed = search.trimmingCharacters(in: .whitespaces)
        if typed.isEmpty {
            if !mail.recentSearches.isEmpty {
                Section("Nylige søk") {
                    ForEach(mail.recentSearches, id: \.self) { recent in
                        Label(recent, systemImage: "clock.arrow.circlepath").searchCompletion(recent)
                    }
                }
            }
        } else {
            ForEach(mail.contactSuggestions(for: search), id: \.address) { person in
                Label("\(person.name) – \(person.address)", systemImage: "person.crop.circle")
                    .searchCompletion(replacingLastWord(with: MailStore.fromToken(name: person.name, address: person.address) + " "))
            }
            if !typed.contains("\"") && !typed.contains(":") {
                Label("«\(typed)» som eksakt frase", systemImage: "quote.opening").searchCompletion("\"\(typed)\" ")
                Label("«\(typed)» i emnefeltet", systemImage: "textformat").searchCompletion("emne:\"\(typed)\" ")
                Label("E-post fra «\(typed)»", systemImage: "person").searchCompletion("fra:\"\(typed)\" ")
                Label("E-post til «\(typed)»", systemImage: "paperplane").searchCompletion("til:\"\(typed)\" ")
            }
        }
    }

    private var isFolderScopeForSearch: Bool {
        if case .folder = mail.scope { return true }
        return false
    }

    private var searchStatus: String {
        let n = mail.searchResults.count
        let place = searchScope == .all ? "alle mapper" : (isFolderScopeForSearch ? title.lowercased() : "\(title.lowercased()) og arkiv")
        if mail.isSearching { return "Søker i \(place) … \(n) treff så langt" }
        return n == 1 ? "1 treff i \(place)" : "\(n) treff i \(place)"
    }

    private func replacingLastWord(with token: String) -> String {
        var parts = search.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        if !parts.isEmpty { parts.removeLast() }
        return (parts + [token]).joined(separator: " ").trimmingCharacters(in: .init(charactersIn: " ")) + " "
    }

    private var errorLines: [String] {
        mail.accountErrors.compactMap { id, text in
            accounts.account(id).map { "\($0.label): \(text)" }
        }.sorted()
    }

    private var title: String {
        switch mail.scope {
        case .all: return "Innboks"
        case .unread: return "Ulest"
        case .flagged: return "Festet"
        case .snoozed: return "Utsatt"
        case .folder(let f): return f.title
        case .account(let id): return accounts.account(id)?.label ?? "Innboks"
        case .filter(let id): return settings.filter(id)?.name ?? "Filter"
        }
    }

    private var subtitle: String {
        let name = mail.accountFilter.flatMap { accounts.account($0)?.label } ?? "Alle kontoer"
        let unread = items.filter { !$0.isSeen }.count
        return unread > 0 ? "\(name) · \(unread) uleste" : name
    }

    // MARK: Handlinger

    @ViewBuilder
    private func swipeButton(_ action: SwipeAction, _ item: MailItem) -> some View {
        switch action {
        case .none:
            EmptyView()
        case .archive:
            Button { Task { await mail.archive(item) } } label: { Label("Arkiver", systemImage: "archivebox.fill") }
                .tint(Theme.archive)
        case .trash:
            Button(role: .destructive) { Task { await mail.trash(item) } } label: { Label("Slett", systemImage: "trash.fill") }
        case .toggleRead:
            Button { Task { await mail.toggleSeen(item) } } label: {
                Label(item.isSeen ? "Ulest" : "Lest", systemImage: item.isSeen ? "envelope.badge.fill" : "envelope.open.fill")
            }
            .tint(Theme.accent)
        case .flag:
            Button { Task { await mail.toggleFlag(item) } } label: {
                Label(item.isFlagged ? "Løsne" : "Fest", systemImage: item.isFlagged ? "pin.slash.fill" : "pin.fill")
            }
            .tint(Theme.flag)
        case .snooze:
            Button { state.snoozing = item } label: { Label("Utsett", systemImage: "clock.fill") }
                .tint(.purple)
        case .move, .task:
            EmptyView()
        }
    }

    @ViewBuilder
    private func menu(for selected: [MailItem]) -> some View {
        if let item = selected.first, selected.count == 1 {
            Button("Svar") { compose { .reply(item, $0, all: false) } }
            Button("Svar alle") { compose { .reply(item, $0, all: true) } }
            Button("Videresend") { compose { .forward(item, $0) } }
            Divider()
            Menu("Utsett") {
                if mail.snoozeDate(for: item) != nil {
                    Button("Avbryt utsettelse") { mail.unsnooze(item) }
                } else {
                    ForEach(SnoozeOption.options()) { option in
                        Button("\(option.title) (\(option.whenText))") { mail.snooze(item, until: option.date) }
                    }
                }
            }
        }
        if !selected.isEmpty {
            Button(selected.allSatisfy(\.isSeen) ? "Merk som ulest" : "Merk som lest") {
                let target = !selected.allSatisfy(\.isSeen)
                Task { for i in selected where i.isSeen != target { await mail.toggleSeen(i) } }
            }
            Button(selected.allSatisfy(\.isFlagged) ? "Løsne" : "Fest") {
                let target = !selected.allSatisfy(\.isFlagged)
                Task { for i in selected where i.isFlagged != target { await mail.toggleFlag(i) } }
            }
            Divider()
            Button("Arkiver") {
                state.selection = []
                Task { for i in selected { await mail.archive(i) } }
            }
            Button("Slett", role: .destructive) {
                state.selection = []
                Task { for i in selected { await mail.trash(i) } }
            }
        }
    }

    private func compose(_ make: @escaping (Message?) -> ComposeContext) {
        guard let id = state.selection.first, let item = mail.item(id) else { return }
        Task {
            let message = try? await mail.message(for: item)
            openWindow(id: "compose", value: state.newCompose(make(message)))
        }
    }
}

// MARK: Rad

struct MacMessageRow: View {
    let item: MailItem
    let account: Account?
    var showAccount: Bool
    var showRecipient = false
    var snoozedUntil: Date?

    private var name: String { showRecipient ? item.recipientName : item.senderName }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Circle()
                .fill(item.isSeen ? Color.clear : Theme.unreadDot)
                .frame(width: 8, height: 8)
                .padding(.top, 6)
            Avatar(name: name, key: showRecipient ? name : (item.senderAddress.isEmpty ? name : item.senderAddress), size: 34)
                .overlay(alignment: .bottomTrailing) {
                    if showAccount, let account {
                        Circle().fill(account.color).frame(width: 10, height: 10)
                            .overlay(Circle().stroke(.background, lineWidth: 1.5))
                            .offset(x: 2, y: 2)
                    }
                }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(name)
                        .fontWeight(item.isSeen ? .regular : .semibold)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if item.isFlagged {
                        Image(systemName: "pin.fill").font(.caption).foregroundStyle(Theme.flag)
                    }
                    if let snoozedUntil {
                        Label(SnoozeOption.describe(snoozedUntil), systemImage: "clock")
                            .font(.caption).foregroundStyle(.purple)
                    } else {
                        Text(DateText.list(item.date))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Text(item.subject)
                    .font(.callout)
                    .fontWeight(item.isSeen ? .regular : .medium)
                    .lineLimit(1)
                Text(item.preview ?? " ")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 5)
    }
}

// MARK: Angre sending

struct MacUndoSendBar: View {
    @EnvironmentObject var mail: MailStore

    var body: some View {
        if let pending = mail.pendingSend {
            TimelineView(.periodic(from: .now, by: 0.25)) { timeline in
                let left = max(0, Int(ceil(pending.deadline.timeIntervalSince(timeline.date))))
                HStack(spacing: 12) {
                    Text("Sender om \(left) s …").foregroundStyle(.secondary).monospacedDigit()
                    Button("Angre sending") { withAnimation(.snappy) { mail.undoSend() } }
                        .keyboardShortcut("z")
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .glassEffect(.regular, in: .capsule)
                .padding(.bottom, 12)
            }
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}
