import SwiftUI
import AppKit
import SwiftMail

/// Lista i midten. Velg med klikk, ⇧/⌘-klikk for flere. Sveip med to fingre på styreflaten.
struct MessageListView: View {
    @EnvironmentObject var mail: MailStore
    @EnvironmentObject var accounts: AccountStore
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var state: MacState
    @EnvironmentObject var tasks: TaskStore
    @ObservedObject private var poeng = PoengStore.shared
    /// Ett gjøremål øverst i innboksen (Tor 4.12.2026), som på iPhone
    @ObservedObject private var neste = NesteGjoremalStore.shared
    @AppStorage(NesteGjoremalStore.visKey) private var visNesteGjoremal = true
    @Environment(\.openWindow) private var openWindow
    @State private var search = ""
    @State private var searchScope: SearchScope = .current
    @State private var hovered: String?
    /// Direkte sveip (Tor 3.12.2026): Apples egne sveip-handlinger, men handlingen skjer idet du slipper,
    /// uten stopp med knapper. `fingreNede` følger styreflaten; `venter` er en rad som er sveipet opp.
    @State private var fingreNede = false
    @State private var venter: (id: String, action: SwipeAction)?
    @State private var lukk: [String: Int] = [:]
    @State private var monitor: Any?
    @ObservedObject private var oppfolging = OppfolgingStore.shared

    private var isSearchActive: Bool { !search.trimmingCharacters(in: .whitespaces).isEmpty }

    private var items: [MailItem] {
        let alle = isSearchActive ? mail.searchResults : mail.visibleItems
        return state.fjernes.isEmpty ? alle : alle.filter { !state.fjernes.contains($0.id) }
    }

    private var isDrafts: Bool { mail.scope == .folder(.drafts) }
    private var isFolderScope: Bool {
        if case .folder = mail.scope { return true }
        return false
    }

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

    /// Radene i den rekkefølgen de vises, så «neste e-post» etter arkivering blir riktig
    private var samtaleRekkefølge: [String] { threads.rows.map(\.id) }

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
            // Ett gjøremål øverst, valgt for å få deg i gang (Tor 4.12.2026)
            if visNesteGjoremal, !isSearchActive, !isFolderScope, mail.scope != .snoozed {
                if let bobla = tasks.doneBubble {
                    MacGjortLinje(tittel: bobla.title)
                } else if let oppgave = neste.oppgave {
                    MacNesteGjoremalRad(oppgave: oppgave)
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
                        row(item, count: samtaler.members[item.id]?.count ?? 1,
                            vedlegg: MailItem.vedleggNavn(i: samtaler.members[item.id] ?? [item]))
                    }
                } header: {
                    if let title = section.title { Text(title) }
                }
            }
        }
        .listStyle(.inset)
        // Macen står åpen lenge: hent gjøremålet på nytt hvert femte minutt
        .task {
            while !Task.isCancelled {
                await neste.oppdater(tving: true)
                try? await Task.sleep(for: .seconds(300))
            }
        }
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
                } else if mail.scope == .all, let tom = poeng.tomFeiring {
                    // Tom innboks: +25 første gang i dag, og rekken (Tor 3.12.2026)
                    ContentUnavailableView {
                        Label("Tom innboks!", systemImage: "checkmark.seal.fill")
                            .foregroundStyle(.green)
                            .symbolEffect(.bounce, value: tom.poeng)
                    } description: {
                        Text((tom.poeng > 0 ? "+\(tom.poeng) poeng. " : "")
                             + (tom.rekke > 1 ? "\(tom.rekke) dager på rad." : "Første dag i rekken."))
                    }
                } else {
                    ContentUnavailableView("Ingen e-post her", systemImage: "tray")
                }
            }
        }
        .overlay(alignment: .bottom) { MacUndoSendBar() }
        .onChange(of: samtaleRekkefølge, initial: true) { _, ider in state.rekkefølge = ider }
        // Gjøremålene til e-postene, så poengene vises på radene (Tor 3.12.2026)
        .task(id: mail.items.count) {
            await tasks.refresh(for: mail.items, threads: await mail.loadGmailThreads(for: mail.items))
        }
        .onAppear { følgFingre() }
        .onDisappear {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
        .onChange(of: settings.afterAction, initial: true) { _, valg in state.gåTilNeste = valg == .next }
        .onChange(of: state.avsluttSøk) { _, _ in avsluttSøk() }
        .onChange(of: state.sidebar) { _, _ in avsluttSøk() }
        .onChange(of: state.selection) { _, ids in
            guard settings.markReadOnOpen, ids.count == 1, let id = ids.first, let item = mail.item(id),
                  !item.isSeen else { return }
            Task {
                try? await Task.sleep(for: .seconds(1))
                if state.selection == [id] { await mail.markSeen(item) }
            }
        }
    }

    /// «Send til Fiken» på fakturaer, som på iPhone (Tor 3.12.2026)
    private func fikenTilstand(_ item: MailItem) -> MacMessageRow.FikenTilstand {
        _ = mail.fikenSent
        if let sendt = Fiken.sentDate(item) { return .sendt(sendt) }
        return Fiken.looksLikeInvoice(item) ? .kan : .ingen
    }

    private func row(_ item: MailItem, count: Int = 1, vedlegg: [String]? = nil) -> some View {
        MacMessageRow(item: item,
                      count: count,
                      task: tasks.task(for: item),
                      fiken: fikenTilstand(item),
                      onFiken: { Task { await mail.sendToFiken(item) } },
                      account: accounts.account(item.accountID),
                      showAccount: mail.accountFilter == nil && accounts.active.count > 1,
                      showRecipient: showsRecipient,
                      snoozedUntil: mail.snoozeDate(for: item),
                      vedlegg: vedlegg ?? item.vedleggNavn)
            // Første linje hentes når raden vises, også langt nede i søk og mapper (Tor 5.12.2026)
            .onAppear { mail.ensurePreview(item) }
            .modifier(UtgangsAnimasjon(handling: state.utgang[item.id]))
            .modifier(sveip(item))
            .id("\(item.id)#\(lukk[item.id] ?? 0)")
            .onHover { inne in
                if inne { hovered = item.id } else if hovered == item.id { hovered = nil }
            }
            .tag(item.id)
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
        if n >= MailStore.searchLimit { return "Over \(n) treff i \(place) – de nyeste vises" }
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

    /// Apples egne sveip-handlinger (samme som Mail på Mac). Med «Gjør handlingen med en gang»
    /// vises bare den første handlingen, og den utføres idet du slipper (Tor 3.12.2026).
    private func sveip(_ item: MailItem) -> MacSveip<some View> {
        MacSveip(direkte: settings.directSwipe,
                 venstre: settings.swipeLeftFirst, venstre2: settings.swipeLeftSecond,
                 høyre: settings.swipeRightFirst, høyre2: settings.swipeRightSecond,
                 knapp: { swipeButton($0, item) },
                 vist: { action, synlig in
                     if synlig {
                         venter = (item.id, action)
                         if !fingreNede { utførVenter() }
                     } else if venter?.id == item.id {
                         venter = nil
                     }
                 })
    }

    private func utførVenter() {
        guard let v = venter else { return }
        venter = nil
        let id = v.id, action = v.action
        guard let item = mail.item(id) else { return }
        switch action {
        case .archive: state.fjern(expanded([item]), glid: false) { await mail.archive($0) }
        case .trash: state.fjern(expanded([item]), glid: false) { await mail.trash($0) }
        case .toggleRead:
            NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
            Task { await mail.toggleSeen(item) }
            withAnimation(.snappy) { lukk[id, default: 0] += 1 }
        case .flag:
            NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
            Task { await mail.toggleFlag(item) }
            withAnimation(.snappy) { lukk[id, default: 0] += 1 }
        case .snooze:
            state.snoozing = item
            lukk[id, default: 0] += 1
        default: break
        }
    }

    /// Ser bare på styreflaten (svelger ingenting): når slipper fingrene?
    private func følgFingre() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { e in
            switch e.phase {
            case .began, .mayBegin, .changed: fingreNede = true
            case .ended, .cancelled:
                fingreNede = false
                if settings.directSwipe, venter != nil {
                    // Gi systemet et øyeblikk til å legge knappen i ro først
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { utførVenter() }
                }
            default: break
            }
            return e
        }
    }

    @ViewBuilder
    private func swipeButton(_ action: SwipeAction, _ item: MailItem) -> some View {
        switch action {
        case .none:
            EmptyView()
        case .archive:
            Button(role: .destructive) { state.fjern(expanded([item]), glid: false) { await mail.archive($0) } } label: { Label("Arkiver", systemImage: "archivebox.fill") }
                .tint(Theme.archive)
        case .trash:
            Button(role: .destructive) { state.fjern(expanded([item]), glid: false) { await mail.trash($0) } } label: { Label("Slett", systemImage: "trash.fill") }
                .tint(.red)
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
                state.fjern(alle, som: .trash) { await mail.trash($0) }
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
    /// Gjøremålet e-posten er koblet til: poengene vises på raden (Tor 3.12.2026)
    var task: GjorelisteAPI.LinkedTask? = nil
    enum FikenTilstand: Equatable { case ingen, kan, sendt(Date) }
    var fiken: FikenTilstand = .ingen
    var onFiken: () -> Void = {}
    let account: Account?
    var showAccount: Bool
    var showRecipient = false
    var snoozedUntil: Date?
    /// Filnavnene på vedleggene i e-posten/samtalen
    var vedlegg: [String] = []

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
                    if let task { PoengMerke(task: task) }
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
                Text(item.preview.flatMap { $0.isEmpty ? nil : $0 } ?? " ")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if !vedlegg.isEmpty {
                    VedleggMerke(navn: vedlegg).padding(.top, 2)
                }
                switch fiken {
                case .kan:
                    Button(action: onFiken) {
                        Label("Send til Fiken", systemImage: "arrow.right")
                            .font(.callout.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
                    .tint(.green)
                    .padding(.top, 3)
                case .sendt(let d):
                    Label("Sendt til Fiken \(DateText.list(d))", systemImage: "checkmark.circle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.green)
                case .ingen:
                    EmptyView()
                }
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


/// Sveip med Apples egne `swipeActions`. Direkte: bare første handling, og den gjøres idet du slipper
/// (krever macOS 27 for å vite når knappen vises; ellers vanlig sveip med knapper).
struct MacSveip<Knapp: View>: ViewModifier {
    let direkte: Bool
    let venstre: SwipeAction, venstre2: SwipeAction
    let høyre: SwipeAction, høyre2: SwipeAction
    let knapp: (SwipeAction) -> Knapp
    let vist: (SwipeAction, Bool) -> Void

    func body(content: Content) -> some View {
        if direkte, #available(macOS 27, *) {
            content
                .swipeActions(edge: .trailing, allowsFullSwipe: venstre != .none) {
                    knapp(venstre)
                } onPresentationChanged: { vist(venstre, $0) }
                .swipeActions(edge: .leading, allowsFullSwipe: høyre != .none) {
                    knapp(høyre)
                } onPresentationChanged: { vist(høyre, $0) }
        } else {
            content
                .swipeActions(edge: .trailing, allowsFullSwipe: venstre != .none) {
                    knapp(venstre)
                    if !direkte { knapp(venstre2) }
                }
                .swipeActions(edge: .leading, allowsFullSwipe: høyre != .none) {
                    knapp(høyre)
                    if !direkte { knapp(høyre2) }
                }
        }
    }
}


/// Arkivering/sletting med tastatur eller meny (Tor 3.12.2026): raden farges grønn (arkiv) eller rød (slett)
/// med ikonet til høyre, mens innholdet glir ut til venstre og blekner – så krymper raden bort.
struct UtgangsAnimasjon: ViewModifier {
    let handling: SwipeAction?

    func body(content: Content) -> some View {
        let aktiv = handling != nil
        let farge: Color = handling == .trash ? .red : Theme.archive
        content
            .offset(x: aktiv ? -90 : 0)
            .opacity(aktiv ? 0 : 1)
            .background {
                if aktiv {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(farge)
                        .overlay(alignment: .trailing) {
                            Image(systemName: handling == .trash ? "trash.fill" : "archivebox.fill")
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.trailing, 18)
                        }
                        .padding(.horizontal, -6)
                        .transition(.opacity)
                }
            }
    }
}


/// Linja med ett gjøremål øverst i lista (Tor 4.12.2026): klikk på teksten = åpne i Gjøreliste,
/// avkrysningsboksen = huk av. «…» har Vis en annen, tommel opp/ned og Skjul linja.
struct MacNesteGjoremalRad: View {
    let oppgave: GjorelisteAPI.NesteOppgave
    @ObservedObject private var neste = NesteGjoremalStore.shared
    @AppStorage(NesteGjoremalStore.visKey) private var vis = true
    @State private var hukket = false

    var body: some View {
        HStack(spacing: 8) {
            Button(action: huk) {
                Image(systemName: hukket ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(hukket ? Color.green : Color.accentColor)
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.borderless)
            .help("Huk av")
            .accessibilityLabel("Huk av «\(oppgave.t)»")

            Button { neste.apne() } label: {
                VStack(alignment: .leading, spacing: 1) {
                    Text(oppgave.t).fontWeight(.medium).strikethrough(hukket).lineLimit(1)
                    Label(NesteGjoremalStore.undertekst(oppgave), systemImage: NesteGjoremalStore.symbol(oppgave))
                        .font(.callout).foregroundStyle(.secondary).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Åpne i Gjøreliste")

            Menu {
                meny
            } label: { Image(systemName: "ellipsis.circle") }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
        .padding(.vertical, 3)
        .contextMenu { meny }
    }

    @ViewBuilder private var meny: some View {
        Button("Gjort", action: huk)
        Button("Åpne i Gjøreliste") { neste.apne() }
        Button("Vis en annen") { Task { await neste.annen() } }
        Divider()
        Section("Hjelper dette valget deg i gang?") {
            Button { neste.gi(tommel: 1) } label: {
                Label("Ja", systemImage: neste.tommel == 1 ? "hand.thumbsup.fill" : "hand.thumbsup")
            }
            Button { neste.gi(tommel: -1) } label: {
                Label("Nei", systemImage: neste.tommel == -1 ? "hand.thumbsdown.fill" : "hand.thumbsdown")
            }
        }
        Divider()
        Button("Skjul linja") { vis = false }
    }

    private func huk() {
        guard !hukket else { return }
        withAnimation(.snappy) { hukket = true }
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        Task {
            try? await Task.sleep(for: .milliseconds(450))
            await neste.gjort()
            hukket = false
        }
    }
}

/// «Gjort · +20 p · Angre» i noen sekunder etter avhukingen (Mac har ingen boble nederst)
struct MacGjortLinje: View {
    let tittel: String
    @EnvironmentObject var tasks: TaskStore

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).font(.title3)
            VStack(alignment: .leading, spacing: 1) {
                Text(tittel).fontWeight(.medium).strikethrough().foregroundStyle(.secondary).lineLimit(1)
                Text(tasks.doneTekst).font(.callout).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Button("Angre") { Task { await tasks.undoDone() } }
        }
        .padding(.vertical, 3)
    }
}
