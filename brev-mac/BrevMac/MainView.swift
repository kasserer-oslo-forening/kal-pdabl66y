import SwiftUI

/// Hovedvinduet: postkasser til venstre, lista i midten og e-posten til høyre (som Spark og Apple Mail)
struct MainView: View {
    @EnvironmentObject var mail: MailStore
    @EnvironmentObject var accounts: AccountStore
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var state: MacState
    @ObservedObject private var notifications = NotificationManager.shared
    @Environment(\.openWindow) private var openWindow
    /// Hurtigtast uten ⌘ på e-posten som er markert
    private func utfør(_ h: Hurtigtaster.Handling) {
        let valgte = state.selection.compactMap { mail.item($0) }
        let én = valgte.count == 1 ? valgte.first : nil
        switch h {
        case .nyEpost:
            openWindow(id: "compose", value: state.newCompose(.new(accountID: mail.defaultAccountID)))
        case .svar, .svarAlle, .videresend:
            guard let item = én else { return }
            Task {
                let m = try? await mail.message(for: item)
                let c: ComposeContext = h == .videresend ? .forward(item, m) : .reply(item, m, all: h == .svarAlle && !item.andreMottakere.isEmpty)
                openWindow(id: "compose", value: state.newCompose(c))
            }
        case .utsett:
            state.snoozing = én
        case .arkiver, .slett, .lestUlest, .fest:
            guard !valgte.isEmpty else { return }
            if h == .arkiver { state.fjern(valgte, som: .archive) { await mail.archive($0) }; return }
            if h == .slett { state.fjern(valgte, som: .trash) { await mail.trash($0) }; return }
            Task {
                for item in valgte {
                    switch h {
                    case .arkiver: await mail.archive(item)
                    case .slett: await mail.trash(item)
                    case .lestUlest: await mail.toggleSeen(item)
                    default: await mail.toggleFlag(item)
                    }
                }
            }
        }
    }

    @MainActor private static var gjenopprettet = false
    @Environment(\.openSettings) private var openSettings
    @State private var columns = NavigationSplitViewVisibility.all
    @State private var fikenAddress = ""

    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 190, ideal: 220, max: 300)
        } content: {
            Group {
                if state.sidebar == .outbox {
                    MacOutboxView()
                } else {
                    MessageListView()
                }
            }
                .navigationSplitViewColumnWidth(min: 300, ideal: 380, max: 560)
        } detail: {
            ReaderContainer()
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    openWindow(id: "compose", value: state.newCompose(.new(accountID: mail.defaultAccountID)))
                } label: {
                    Label("Ny e-post", systemImage: "square.and.pencil")
                }
                .help("Ny e-post (⌘N)")
            }
        }
        .onChange(of: state.sidebar) { _, item in
            guard let item else { return }
            state.selection = []
            mail.accountFilter = item.accountFilter
            mail.scope = item.scope
            if case .folder(let folder) = item.scope { Task { await mail.loadFolder(folder) } }
        }
        .onChange(of: mail.reopenCompose?.id) { _, id in
            if id != nil, let ctx = mail.reopenCompose {
                openWindow(id: "compose", value: state.newCompose(ctx))
                mail.reopenCompose = nil
            }
        }
        .onChange(of: notifications.openItemID) { _, id in
            guard let id else { return }
            state.sidebar = .inbox(nil)
            NSApp.activate()
            let messageID = notifications.openMessageID
            notifications.openItemID = nil
            notifications.openMessageID = nil
            // Gå rett til e-posten i varselet, også når den ikke er i lista ennå (Tor 3.12 og 4.12.2026)
            Task {
                if let item = await mail.finnFraVarsel(itemID: id, messageID: messageID) {
                    state.selection = [item.id]
                }
            }
        }
        .confirmationDialog("Utsett til", isPresented: Binding(
            get: { state.snoozing != nil }, set: { if !$0 { state.snoozing = nil } }),
            titleVisibility: .visible, presenting: state.snoozing
        ) { item in
            snoozeButtons(for: item)
        }
        // Ikke logget inn i gjørelista: spør med en gang ved oppstart, ikke gjemt i Innstillinger (Tor 2.12.2026)
        .sheet(isPresented: $state.visInnlogging) {
            MacInnloggingArk {
                state.gjoreInnlogget = GjorelisteInnlogging.innloggetSom != nil
                if state.gjoreInnlogget {
                    Task {
                        await RegelSynk.synk(settings)
                        await accounts.fillDefaultSignatures()
                        await mail.refresh()
                    }
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            state.gjoreInnlogget = GjorelisteInnlogging.innloggetSom != nil
        }
        .sheet(item: $state.ruleDraft) { rule in
            MacRuleEditView(rule: rule, isNew: true)
        }
        .sheet(item: $state.ruleBuilderItem) { item in
            MacRuleBuilderView(item: item)
        }
        // «Send til Fiken» uten adresse: spør om den, lagre den og send (som på iPhone)
        .alert("Fiken-adressen til NLF Oslo", isPresented: Binding(
            get: { mail.fikenAddressPrompt != nil },
            set: { if !$0 { mail.fikenAddressPrompt = nil } })
        ) {
            TextField("navn@innboks.fiken.no", text: $fikenAddress)
            Button("Send") {
                let item = mail.fikenAddressPrompt
                settings.fikenAddress = fikenAddress.trimmingCharacters(in: .whitespaces)
                mail.fikenAddressPrompt = nil
                if let item { Task { await mail.sendToFiken(item) } }
            }
            .disabled(!fikenAddress.contains("@"))
            Button("Avbryt", role: .cancel) {}
        } message: {
            Text("Finn adressen i Fiken under Innboks. Brev husker den til neste gang.")
        }
        .alert("Det gikk ikke", isPresented: Binding(
            get: { mail.actionError != nil },
            set: { if !$0 { mail.actionError = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(mail.actionError ?? "")
        }
        .overlay {
            if accounts.accounts.isEmpty {
                ContentUnavailableView {
                    Label("Velkommen til Brev", systemImage: "envelope")
                } description: {
                    Text("Legg til e-postkontoene dine i Innstillinger (⌘,).")
                } actions: {
                    Button("Åpne innstillinger") { openSettings() }
                        .buttonStyle(.borderedProminent)
                }
                .background(.background)
            }
        }
        .task {
            // Skrivevinduer som var åpne da Brev ble lukket, åpnes igjen med kladden (fra 0.7)
            if !Self.gjenopprettet {
                Self.gjenopprettet = true
                for d in LocalDrafts.all() where d.saveToServer != true && d.updated > Date().addingTimeInterval(-14 * 86400) {
                    openWindow(id: "compose", value: state.newCompose(d.context))
                }
            }
            await NotificationManager.shared.refreshStatus()
            // Enkelttaster som i Spark: E arkiverer osv. (Innstillinger → Hurtigtaster, Tor 2.12.2026)
            Hurtigtaster.shared.start { utfør($0) }
            if !state.gjoreInnlogget && !accounts.accounts.isEmpty { state.visInnlogging = true }
            // Reglene deles med iPhone via serveren (Tor 2.12.2026)
            Task { await RegelSynk.synk(settings) }
            // Standardsignatur på kontoer som ikke har egen (som på iPhone)
            Task { await accounts.fillDefaultSignatures() }
            // Dine egne navn på adresser deles mellom iPhone og Mac (Tor 5.12.2026)
            Task { await NavnSynk.hent() }
            await refreshLoop()
        }
    }

    @ViewBuilder
    private func snoozeButtons(for item: MailItem) -> some View {
        ForEach(SnoozeOption.options()) { (option: SnoozeOption) in
            Button(option.title + " – " + option.whenText) {
                mail.snooze(item, until: option.date)
                state.selection.remove(item.id)
            }
        }
        Button("Avbryt", role: .cancel) {}
    }

    /// Mac-en står ofte på hele dagen: sjekk ny e-post hvert 2. minutt og varsle
    private func refreshLoop() async {
        await mail.refresh()
        updateBadge()
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(120))
            await NotificationManager.shared.checkForNewMail(accounts: accounts, settings: settings)
            await mail.refresh()
            updateBadge()
        }
    }

    private func updateBadge() {
        let unread = mail.unreadInbox(nil)
        NSApp.dockTile.badgeLabel = settings.badgeUnread && unread > 0 ? "\(unread)" : nil
    }
}

// MARK: Sidemeny

struct SidebarView: View {
    @EnvironmentObject var mail: MailStore
    @EnvironmentObject var accounts: AccountStore
    @EnvironmentObject var state: MacState
    @EnvironmentObject var settings: SettingsStore
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        List(selection: $state.sidebar) {
            Section {
                row(.inbox(nil), "Alle innbokser", "tray.2", count: mail.unreadInbox(nil))
                row(.unread, "Ulest", "envelope.badge")
                row(.pinned, "Festet", "pin")
                row(.snoozed, "Utsatt", "clock")
                Button { openWindow(id: "kalender") } label: {
                    Label { Text("Kalender") } icon: { Image(systemName: "calendar").foregroundStyle(Theme.accent) }
                }
                .buttonStyle(.plain)
                .help("Åpne månedskalenderen (⌥⌘K)")
                if !mail.outbox.isEmpty {
                    row(.outbox, "Utboks", "tray.and.arrow.up",
                        count: mail.outbox.filter { $0.delivered != true }.count)
                }
            }
            if !settings.filters.isEmpty {
                Section("Filtre") {
                    ForEach(settings.filters) { f in
                        row(.filter(f.id), f.name.isEmpty ? "Filter" : f.name, f.icon,
                            count: mail.items(in: .filter(f.id)).filter { !$0.isSeen }.count)
                    }
                }
            }
            Section("Mapper") {
                ForEach([SpecialFolder.drafts, .sent, .archive, .junk, .trash], id: \.self) { folder in
                    row(.folder(folder), folder.title, folder.icon)
                }
            }
            Section("Kontoer") {
                ForEach(accounts.active) { acc in
                    DisclosureGroup {
                        ForEach([SpecialFolder.sent, .drafts, .archive, .junk, .trash], id: \.self) { folder in
                            row(.accountFolder(acc.id, folder), folder.title, folder.icon)
                        }
                    } label: {
                        // Innboksen kan alltid åpnes; med «skjul dubletter» vises det som ikke ligger i en annen innboks
                        row(.inbox(acc.id), acc.label, "tray", count: mail.unreadInbox(acc.id), color: acc.color)
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 6) {
                // Dagens poeng, i samme system som Gjøreliste (Tor 3.12.2026)
                if state.gjoreInnlogget { MacPoengKort() }
                if !state.gjoreInnlogget {
                    MacInnloggingLinje { state.visInnlogging = true }
                }
            }
        }
        .toolbar {
            ToolbarItem {
                Button {
                    Task { await mail.refresh() }
                } label: {
                    Label("Hent ny e-post", systemImage: "arrow.clockwise")
                }
                .help("Hent ny e-post (⇧⌘N)")
                .disabled(mail.isLoading)
            }
        }
    }

    private func row(_ item: SidebarItem, _ title: String, _ icon: String, count: Int = 0, color: Color? = nil) -> some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: icon).foregroundStyle(color ?? Theme.accent)
        }
        .badge(count)
        .tag(item)
        // Klikk i sidemenyen avslutter søket og går dit, også når mappen alt er valgt (Tor 2.12.2026)
        .simultaneousGesture(TapGesture().onEnded { state.avsluttSøk += 1 })
    }
}
