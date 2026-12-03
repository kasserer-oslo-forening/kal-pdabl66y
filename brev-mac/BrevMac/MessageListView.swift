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
    /// Sveip med to fingre: raden under pekeren følger fingrene, og slipper du langt nok ut,
    /// skjer handlingen med en gang – uten at knapper kommer frem først (Tor 2.12.2026)
    @State private var hovered: String?
    @State private var sveip: CGFloat = 0
    @State private var sveipId: String?
    @State private var monitor: Any?
    @ObservedObject private var oppfolging = OppfolgingStore.shared
    private let sveipGrense: CGFloat = 90

    private var isSearchActive: Bool { !search.trimmingCharacters(in: .whitespaces).isEmpty }

    private var items: [MailItem] {
        let alle = isSearchActive ? mail.searchResults : mail.visibleItems
        return state.fjernes.isEmpty ? alle : alle.filter { !state.fjernes.contains($0.id) }
    }

    private var isDrafts: Bool { mail.scope == .folder(.drafts) }

    private func avsluttSøk() {
        guard !search.isEmpty else { return }
        search = ""
        mail.clearSearch()
        state.selection = []
    }

    /// Samtaler som én rad, som på iPhone (Tor 2.12.2026). Ikke i søk, kladd og utsatt.
    private var threads: (rows: [MailItem], members: [String: [MailItem]]) {
        guard settings.groupThreads, !isSearchActive, !isDrafts, mail.scope != .snoozed else { return (items, [:]) }
        return MailStore.collapseThreads(items)
    }

    /// Hele samtalen for de valgte radene (arkiver/slett/lest gjelder alle e-postene i den)
    private func expanded(_ selected: [MailItem]) -> [MailItem] {
        let members = threads.members
        return selected.flatMap { members[$0.id] ?? [$0] }
    }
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
            // Påminn meg hvis ingen svarer: det som har gått ut uten svar (Tor 2.12.2026)
            if !isSearchActive, mail.scope == .all, !oppfolging.due.isEmpty {
                Section("Venter på svar") {
                    ForEach(oppfolging.due) { o in
                        HStack(spacing: 10) {
                            Image(systemName: "bell.badge").foregroundStyle(.orange)
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Ingen svar fra \(o.to)").fontWeight(.medium).lineLimit(1)
                                Text(o.subject.isEmpty ? "(uten emne)" : o.subject)
                                    .font(.callout).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer()
                            Button("Følg opp") {
                                openWindow(id: "compose", value: state.newCompose(o.composeContext))
                                oppfolging.snooze(o.id, until: Date().addingTimeInterval(3 * 86400))
                            }
                            Menu {
                                Button("Om 2 dager") { oppfolging.snooze(o.id, until: Date().addingTimeInterval(2 * 86400)) }
                                Button("Om 1 uke") { oppfolging.snooze(o.id, until: Date().addingTimeInterval(7 * 86400)) }
                                Divider()
                                Button("Ferdig – trenger ikke svar") { oppfolging.remove(o.id) }
                            } label: { Image(systemName: "ellipsis.circle") }
                            .menuStyle(.borderlessButton)
                            .fixedSize()
                        }
                        .padding(.vertical, 3)
                    }
                }
            }
            let samtaler = threads
            ForEach(DateSections.group(samtaler.rows, enabled: mail.scope != .snoozed)) { section in
                Section {
                    ForEach(section.items) { item in
                        row(item, count: samtaler.members[item.id]?.count ?? 1)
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
            } else {
                openWindow(id: "reader", value: item.id)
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
        .onAppear { startSveip() }
        .onChange(of: state.avsluttSøk) { _, _ in avsluttSøk() }
        .onChange(of: state.sidebar) { _, _ in avsluttSøk() }
        .onDisappear {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
        .onChange(of: state.selection) { _, ids in
            guard settings.markReadOnOpen, ids.count == 1, let id = ids.first, let item = mail.item(id),
                  !item.isSeen else { return }
            Task {
                try? await Task.sleep(for: .seconds(1))
                if state.selection == [id] { await mail.markSeen(item) }
            }
        }
    }

    private func row(_ item: MailItem, count: Int = 1) -> some View {
        MacMessageRow(item: item,
                      count: count,
                      account: accounts.account(item.accountID),
                      showAccount: mail.accountFilter == nil && accounts.active.count > 1,
                      showRecipient: showsRecipient,
                      snoozedUntil: mail.snoozeDate(for: item))
            .offset(x: sveipId == item.id ? sveip : 0)
            .background(alignment: sveip < 0 ? .trailing : .leading) {
                if sveipId == item.id, sveip != 0 {
                    sveipBakgrunn(sveip < 0 ? settings.swipeLeftFirst : settings.swipeRightFirst,
                                  klar: abs(sveip) >= sveipGrense, bredde: abs(sveip), venstre: sveip < 0)
                }
            }
            .onHover { inne in
                if inne { hovered = item.id } else if hovered == item.id { hovered = nil }
            }
            .tag(item.id)
    }

    @ViewBuilder
    private func sveipBakgrunn(_ action: SwipeAction, klar: Bool, bredde: CGFloat, venstre: Bool) -> some View {
        let (navn, ikon, farge): (String, String, Color) = {
            switch action {
            case .archive: return ("Arkiver", "archivebox.fill", Theme.archive)
            case .trash: return ("Slett", "trash.fill", .red)
            case .toggleRead: return ("Lest/ulest", "envelope.open.fill", Theme.accent)
            case .flag: return ("Fest", "pin.fill", Theme.flag)
            case .snooze: return ("Utsett", "clock.fill", .purple)
            default: return ("", "", .clear)
            }
        }()
        // Som Spark: fargen fyller hele det avdekkede feltet og blir sterk når du har dratt langt nok,
        // og ikon og tekst følger kanten av raden (Tor 3.12.2026)
        ZStack(alignment: venstre ? .leading : .trailing) {
            Rectangle().fill(farge.opacity(klar ? 1 : 0.45))
            Label(navn, systemImage: ikon)
                .font(.callout.weight(.semibold))
                .foregroundStyle(.white)
                .opacity(bredde > 40 ? 1 : 0)
                .scaleEffect(klar ? 1 : 0.9)
                .padding(.horizontal, 16)
                .fixedSize()
        }
        .frame(width: bredde)
        .frame(maxHeight: .infinity)
        .animation(.snappy(duration: 0.15), value: klar)
        .accessibilityHidden(true)
    }

    /// Handlinger som tar e-posten ut av lista: raden sveipes helt ut før den krymper bort
    private func tarUt(_ action: SwipeAction) -> Bool {
        action == .archive || action == .trash
    }

    private func utfør(_ action: SwipeAction, _ item: MailItem) {
        let alle = expanded([item])
        switch action {
        case .archive: state.fjern(alle) { await mail.archive($0) }
        case .trash: state.fjern(alle) { await mail.trash($0) }
        case .toggleRead: Task { await mail.toggleSeen(item) }
        case .flag: Task { await mail.toggleFlag(item) }
        case .snooze: state.snoozing = item
        default: break
        }
    }

    /// Fanger sveip med to fingre på styreflaten over lista
    private func startSveip() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { e in
            guard e.hasPreciseScrollingDeltas else { return e }
            // Momentum etter at fingrene slapp: svelg den bare hvis vi sveipet
            if e.phase == [] {
                return e.momentumPhase != [] && sveipId != nil ? nil : e
            }
            let fingre = e.isDirectionInvertedFromDevice ? e.scrollingDeltaX : -e.scrollingDeltaX
            if e.phase == .began || e.phase == .mayBegin {
                sveipId = nil
                sveip = 0
                return e
            }
            if e.phase == .changed {
                if sveipId == nil {
                    // Start bare når bevegelsen er tydelig sidelengs
                    guard abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY) * 1.5, abs(e.scrollingDeltaX) > 1,
                          let id = hovered else { return e }
                    sveipId = id
                }
                let ny = sveip + fingre
                let action = ny < 0 ? settings.swipeLeftFirst : settings.swipeRightFirst
                let før = abs(sveip) >= sveipGrense
                // Følger fingrene fritt, men med motstand langt ute (som gummistrikk)
                let fri: CGFloat = 260
                let a = abs(ny)
                let dempet = a <= fri ? a : fri + (a - fri) * 0.35
                sveip = action == .none ? 0 : (ny < 0 ? -dempet : dempet)
                if før != (abs(sveip) >= sveipGrense) {
                    NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                }
                return nil
            }
            if e.phase == .ended || e.phase == .cancelled {
                if let id = sveipId {
                    let action = sveip < 0 ? settings.swipeLeftFirst : settings.swipeRightFirst
                    if e.phase == .ended, abs(sveip) >= sveipGrense, let item = mail.item(id) {
                        if tarUt(action) {
                            // Fargen fyller hele raden, så krymper raden bort (Spark/Mail)
                            withAnimation(.easeOut(duration: 0.16)) { sveip = sveip < 0 ? -900 : 900 }
                            Task {
                                try? await Task.sleep(for: .milliseconds(170))
                                utfør(action, item)
                                try? await Task.sleep(for: .milliseconds(350))
                                sveipId = nil
                                sveip = 0
                            }
                        } else {
                            NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
                            utfør(action, item)
                            withAnimation(.spring(duration: 0.3, bounce: 0.25)) { sveip = 0 }
                            Task { try? await Task.sleep(for: .milliseconds(300)); sveipId = nil }
                        }
                    } else {
                        withAnimation(.snappy) { sveip = 0 }
                        Task { try? await Task.sleep(for: .milliseconds(250)); sveipId = nil }
                    }
                    return nil
                }
                return e
            }
            return sveipId == nil ? e : nil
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
            Button { Task { for i in expanded([item]) { await mail.archive(i) } } } label: { Label("Arkiver", systemImage: "archivebox.fill") }
                .tint(Theme.archive)
        case .trash:
            Button(role: .destructive) { Task { for i in expanded([item]) { await mail.trash(i) } } } label: { Label("Slett", systemImage: "trash.fill") }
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
        if let item = selected.first, selected.count == 1 {
            Divider()
            Button("Lag regel for \(item.senderName) …") { state.ruleBuilderItem = item }
            if Fiken.looksLikeInvoice(item) || !settings.fikenAddress.isEmpty {
                Button("Send til Fiken") { Task { await mail.sendToFiken(item) } }
            }
            Divider()
        }
        let alle = expanded(selected)
        if !alle.isEmpty {
            Button(alle.allSatisfy(\.isSeen) ? "Merk som ulest" : "Merk som lest") {
                let target = !alle.allSatisfy(\.isSeen)
                Task { for i in alle where i.isSeen != target { await mail.toggleSeen(i) } }
            }
            Button(alle.allSatisfy(\.isFlagged) ? "Løsne" : "Fest") {
                let target = !alle.allSatisfy(\.isFlagged)
                Task { for i in alle where i.isFlagged != target { await mail.toggleFlag(i) } }
            }
            Divider()
            Button("Arkiver") {
                state.fjern(alle) { await mail.archive($0) }
            }
            Button("Slett", role: .destructive) {
                state.fjern(alle) { await mail.trash($0) }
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
    /// Antall e-poster i samtalen (1 = ikke en samtale)
    var count = 1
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
                        if count > 1 {
                            Text("\(count)")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 5)
                                .background(.quaternary, in: Capsule())
                                .accessibilityLabel("\(count) e-poster i samtalen")
                        }
                        Text(DateText.list(item.date))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Text(item.subject)
                    .font(.callout)
                    .fontWeight(item.isSeen ? .regular : .medium)
                    .lineLimit(1)
                if let account, account.inboxHidden, item.folder == "INBOX" {
                    SkjultInnboksMerke(konto: account.label)
                }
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
