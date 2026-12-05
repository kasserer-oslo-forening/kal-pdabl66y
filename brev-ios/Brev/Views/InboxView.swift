import SwiftUI

struct InboxView: View {
    /// Dagens poeng, i samme system som Gjøreliste (Tor 3.12.2026)
    @ObservedObject private var poeng = PoengStore.shared
    /// Ett gjøremål øverst i innboksen (Tor 4.12.2026)
    @ObservedObject private var neste = NesteGjoremalStore.shared
    @AppStorage(NesteGjoremalStore.visKey) private var visNesteGjoremal = true
    @EnvironmentObject var mail: MailStore
    @EnvironmentObject var accounts: AccountStore
    @EnvironmentObject var settings: SettingsStore
    @State private var compose: ComposeContext?
    @ObservedObject private var oppfolging = OppfolgingStore.shared
    @State private var showSettings = false
    /// Dagen i panelet på den indre skjermen (felles kalenderskjermer, 3.12.2026)
    @State private var valgtDag = CalendarMath.cal.startOfDay(for: Date())
    @State private var showOutbox = false
    @State private var fikenAddressDraft = ""
    /// Bredden på lista, til søkefeltet i topplinja (i stedet for UIScreen.main, som ikke vet hvilken skjerm på Duo)
    @State private var listeBredde: CGFloat = 0
    @State private var newFilter: SmartFilter?
    @State private var moving: MailItem?
    @State private var path: [MailItem] = []
    @State private var showCalendar = false
    @State private var newEvent: EventDraft?
    @State private var taskCompose: TaskComposeRequest?
    @State private var showCalendars = false
    @State private var snoozing: MailItem?
    @State private var didInitialRefresh = false
    @State private var searchText = ""
    @State private var searchFocused = false
    @State private var searchScope: SearchScope = .current
    /// Søket som sto oppe sist (som i Spark): vises igjen når appen åpnes, uansett hvor lenge siden
    @AppStorage("brev.activeSearch") private var savedSearch = ""
    @AppStorage("brev.activeSearchScope") private var savedSearchScope = SearchScope.current.rawValue
    @EnvironmentObject var tasks: TaskStore
    @ObservedObject private var notifications = NotificationManager.shared
    @EnvironmentObject var calendar: CalendarStore

    @Environment(\.horizontalSizeClass) private var bredde
    /// Bredden på hele vinduet, så skillet i delt visning havner ved bretten
    @State private var vinduBredde: CGFloat = 0
    @Environment(\.scenePhase) private var scenePhase
    /// Når Brev sist gikk i bakgrunnen, og når en e-post sist ble åpnet fra et varsel
    @State private var iBakgrunnenFra: Date?
    @State private var varselÅpnet = Date.distantPast
    /// Har Brev vært borte så lenge, åpnes innboksen i stedet for e-posten som sto åpen (Tor 4.12.2026)
    private static let glemÅpenEtter: TimeInterval = 10 * 60
    /// Indre skjerm (Duo): lista til venstre og e-posten til høyre, som Mail på iPad (designchatten 1.12.2026).
    /// Kalenderen bruker hele bredden.
    private var deltVisning: Bool { bredde == .regular && !showCalendar }

    var body: some View {
        Group {
            if deltVisning {
                NavigationSplitView {
                    innhold
                        .navigationSplitViewColumnWidth(vinduBredde > 0 ? vinduBredde / 2 : 334)
                } detail: {
                    NavigationStack {
                        if let item = path.last {
                            MessageDetailView(itemID: item.id, start: item, compose: $compose, path: $path)
                                .id(item.id)
                        } else {
                            ContentUnavailableView("Ingen e-post valgt", systemImage: "envelope",
                                                   description: Text("Velg en e-post i lista."))
                        }
                    }
                }
                .navigationSplitViewStyle(.balanced)
            } else {
                NavigationStack(path: $path) {
                    innhold
                        .navigationDestination(for: MailItem.self) { item in
                            MessageDetailView(itemID: item.id, start: item, compose: $compose, path: $path)
                        }
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { vinduBredde = $0 }
    }

    private var innhold: some View {
            Group {
                if showCalendar {
                    CalendarMonthView(newEvent: $newEvent, valgtDag: $valgtDag)
                } else {
                    mailList
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { listeBredde = $0 }
            .navigationTitle(showCalendar ? "" : title)
            .navigationBarTitleDisplayMode(.inline)
            // Tittelen vises som meny øverst til venstre (som i Spark), ikke midt på
            .toolbar(removing: .title)
            .onChange(of: mail.scope) { _, scope in
                if case .folder(let folder) = scope { Task { await mail.loadFolder(folder) } }
            }
            .modifier(SnoozeDialog(item: $snoozing))
            .toolbar {
                if !showCalendar {
                    // ☰ = hvilke innbokser, «Innboks ⌄» = hvilken mappe
                    ToolbarItem(placement: .topBarLeading) { accountMenu.tint(.primary) }
                    ToolbarItem(placement: .topBarLeading) { folderMenu }
                        .sharedBackgroundVisibility(.hidden)
                    // I topplinjen står søket som et felt du trykker på. Mens du søker, får selve søkefeltet
                    // en egen linje i full bredde over lista, så du ser hva du skriver (Tor 2.12.2026).
                    if settings.searchPlacement.showsField && !(searchFocused || isSearchActive) {
                        ToolbarItem(placement: .topBarLeading) { searchOpener }
                            .sharedBackgroundVisibility(.hidden)
                    }
                }
                // Søkeknapp øverst i søylen (innstillingen «Søk», Tor 1.12.2026)
                if !showCalendar && settings.searchPlacement.showsButton && !(isSearchActive || searchFocused) {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            withAnimation(.snappy) { searchFocused = true }
                        } label: {
                            Image(systemName: "magnifyingglass")
                        }
                        .tint(.primary)
                        .accessibilityLabel("Søk")
                    }
                }
                // Avslutt søket og gå tilbake dit du kom fra (øverst i sidemenyen mens du søker)
                if !showCalendar && (isSearchActive || searchFocused) {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            withAnimation(.snappy) {
                                searchFocused = false
                                searchText = ""
                                savedSearch = ""
                            }
                        } label: {
                            Image(systemName: "xmark")
                        }
                        .tint(.primary)
                        .accessibilityLabel("Avslutt søket")
                    }
                }
                // Rekkefølge i sidemenyen, ovenfra: e-post/kalender, (kalendersett), innstillinger, ny.
                // Hvite symboler på grått glass og blå «skriv ny», som Spark – lett å se i mørk modus.
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) { showCalendar.toggle() }
                    } label: {
                        Image(systemName: showCalendar ? "tray.full" : "calendar")
                    }
                    .tint(.primary)
                    .accessibilityLabel(showCalendar ? "Innboks" : "Kalender")
                }
                if showCalendar {
                    ToolbarSpacer(.fixed, placement: .topBarTrailing)
                    ToolbarItem(placement: .topBarTrailing) { calendarSetMenu.tint(.primary) }
                }
                // Minimerte utkast: én knapp per utkast i søylen, trykk for å åpne igjen (Tor 30.11.2026)
                if !mail.minimizedDrafts.isEmpty {
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        ForEach(mail.minimizedDrafts) { draft in
                            Button {
                                compose = mail.restoreMinimized(draft.id)
                            } label: {
                                Label(draft.subject.isEmpty ? "Utkast" : draft.subject, systemImage: "square.and.pencil.circle")
                            }
                            .tint(Theme.accent)
                            .accessibilityLabel("Fortsett utkastet \(draft.subject)")
                        }
                    }
                }
                // «Ny e-post» / «Ny hendelse» nederst i søylen, der tommelen hviler (Tor 30.11.2026, se brev-ios/DESIGN.md)
                ToolbarItemGroup(placement: .bottomBar) {
                    Spacer()
                    Button {
                        if showCalendar {
                            newEvent = EventDraft.at(Date())
                        } else {
                            compose = ComposeContext.new(accountID: mail.defaultAccountID)
                        }
                    } label: {
                        Image(systemName: showCalendar ? "plus" : "square.and.pencil")
                    }
                    .buttonStyle(.glassProminent)
                    .tint(Theme.accent)
                    .accessibilityLabel(showCalendar ? "Ny hendelse" : "Ny e-post")
                }
            }
            .task {
                // Lista fra forrige gang vises med en gang; hent nytt i bakgrunnen én gang ved oppstart
                if !didInitialRefresh {
                    didInitialRefresh = true
                    mail.wakeScheduledSends()
                    // Standardsignatur på kontoer som ikke har egen (Tor 2.12.2026)
                    Task { await accounts.fillDefaultSignatures() }
                    // Dine egne navn på adresser deles mellom iPhone og Mac (Tor 5.12.2026)
                    Task { await NavnSynk.hent() }
                    // Regler laget på Macen kommer hit, og omvendt (Tor 2.12.2026)
                    Task { await RegelSynk.synk(settings) }
                    if !savedSearch.isEmpty {
                        searchScope = SearchScope(rawValue: savedSearchScope) ?? .current
                        searchText = savedSearch
                    }
                    await refresh()
                    // Én gang: rydd sparhell-innboksen for det du alt har arkivert i Gmail (Tor 1.12.2026)
                    await mail.catchUpMirrorArchive()
                }
            }
            .sheet(item: $taskCompose) { request in
                TaskComposerView(item: request.item, suggestion: request.suggestion)
            }
            .sheet(isPresented: $showCalendars) {
                CalendarsSheet()
                    .presentationDetents([.large, .medium])
            }
            .task(id: notifications.openItemID) { await openFromNotification() }
            // Borte i 10 minutter eller mer: vis innboksen, ikke e-posten som sto åpen (Tor 4.12.2026).
            // Søket og skrivevinduet beholdes; e-post åpnet fra et varsel beholdes.
            .onChange(of: scenePhase) { _, fase in
                switch fase {
                case .background:
                    iBakgrunnenFra = Date()
                case .active:
                    Task { await neste.oppdater() }
                    if let fra = iBakgrunnenFra, Date().timeIntervalSince(fra) >= Self.glemÅpenEtter,
                       notifications.openItemID == nil, Date().timeIntervalSince(varselÅpnet) > 5 {
                        path = []
                    }
                    iBakgrunnenFra = nil
                default:
                    break
                }
            }
            .sheet(item: $compose) { context in
                ComposeView(context: context)
            }
            .sheet(isPresented: $showOutbox) {
                OutboxView()
            }
            .sheet(isPresented: $showSettings) {
                SettingsView()
            }
            .sheet(item: $newFilter) { filter in
                NavigationStack { FilterEditView(filter: filter, isNew: true) }
            }
            .sheet(item: $moving) { item in
                FolderPicker(accountID: item.accountID) { folder in
                    Task { await mail.move(item, to: folder) }
                }
            }
            .onChange(of: mail.reopenCompose?.id) { _, id in
                if id != nil, let ctx = mail.reopenCompose {
                    compose = ctx
                    mail.reopenCompose = nil
                }
            }
            .overlay(alignment: .bottom) {
                VStack(spacing: 8) {
                    UndoRemovalBar()
                    TaskDoneBar()
                    UndoSendBar()
                }
            }
            // Fiken-adressen mangler: skriv den inn én gang, så sendes fakturaen (Tor 2.12.2026)
            .alert("Fiken-adressen", isPresented: Binding(get: { mail.fikenAddressPrompt != nil },
                                                           set: { if !$0 { mail.fikenAddressPrompt = nil } })) {
                TextField("navn@fiken.no", text: $fikenAddressDraft)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Lagre og send") {
                    let item = mail.fikenAddressPrompt
                    settings.fikenAddress = fikenAddressDraft.trimmingCharacters(in: .whitespaces)
                    mail.fikenAddressPrompt = nil
                    if let item, settings.fikenOn { Task { await mail.sendToFiken(item) } }
                }
                Button("Avbryt", role: .cancel) {}
            } message: {
                Text("Adressen i NLF Oslo sin Fiken som fakturaer skal videresendes til. Den lagres i Innstillinger → Fiken.")
            }
            .alert("Det gikk ikke", isPresented: Binding(
                get: { mail.actionError != nil },
                set: { if !$0 { mail.actionError = nil } })
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(mail.actionError ?? "")
            }
    }

    private var mailList: some View {
        List {
            // Søkefeltet på egen linje øverst i lista mens du søker, i full bredde (Tor 2.12.2026)
            if searchFocused || isSearchActive {
                searchField
                    .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 2, trailing: 16))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Theme.background)
            }
            // Ett gjøremål øverst, valgt for å få deg i gang (Tor 4.12.2026). Én lav linje i lista, ikke i topplinja,
            // så søkefeltet til høyre for «Innboks» får beholde plassen.
            if visNesteGjoremal, !isSearchActive, !searchFocused, !isFolderScope, mail.scope != .snoozed,
               let oppgave = neste.oppgave {
                NesteGjoremalRad(oppgave: oppgave)
                    .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 16))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Theme.background)
            }
            // Påminn meg hvis ingen svarer: det som har gått ut uten svar (Tor 2.12.2026)
            if !isSearchActive {
                ForEach(oppfolging.due) { o in
                    HStack(spacing: 10) {
                        Image(systemName: "bell.badge")
                            .font(.title3)
                            .foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Ingen svar fra \(o.to)")
                                .font(.subheadline.weight(.medium))
                                .lineLimit(1)
                            Text(o.subject.isEmpty ? "(uten emne)" : o.subject)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 6)
                        Button("Følg opp") {
                            compose = o.composeContext
                            oppfolging.snooze(o.id, until: Date().addingTimeInterval(3 * 86400))
                        }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                    }
                    .frame(minHeight: 44)
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button { oppfolging.remove(o.id) } label: { Label("Ferdig", systemImage: "checkmark") }
                            .tint(.green)
                    }
                    .swipeActions(edge: .leading, allowsFullSwipe: true) {
                        Button { oppfolging.snooze(o.id, until: Date().addingTimeInterval(2 * 86400)) } label: {
                            Label("Om 2 dager", systemImage: "clock")
                        }
                        .tint(.purple)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityHint("Sveip mot venstre for Ferdig, mot høyre for å utsette")
                }
            }
            // Utboks: e-post som venter på nett. Trykk = åpne Utboks, sveip = slett.
            // Bare det som trenger deg (feil, uten nett, planlagt) – ikke e-post som sendes helt vanlig akkurat nå.
            // Ellers dukket «Venter på å bli sendt» opp øverst et par sekunder etter Send og arkiver og skjøv
            // lista ned og opp igjen (Tor 4.12.2026).
            ForEach(mail.outbox.filter { $0.id != mail.pendingSend?.entryID && Self.visesIUtboksLinja($0) }) { entry in
                Button {
                    showOutbox = true
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "paperplane.circle")
                            .font(.title3)
                            .foregroundStyle(Theme.accent)
                        VStack(alignment: .leading, spacing: 1) {
                            Text((entry.delivered == true ? "Sendt: "
                                  : entry.scheduled == true && (entry.sendAfter ?? .distantPast) > Date()
                                  ? "Planlagt \(DateText.list(entry.sendAfter!)): " : "Venter på å bli sendt: ") + (entry.subject.isEmpty ? "(uten emne)" : entry.subject))
                                .font(.subheadline.weight(.medium))
                                .lineLimit(1)
                            Text(entry.delivered == true ? "Kopien lagres i Sendt når nettet er tilbake"
                                 : entry.lastError.map { "Ikke sendt: \($0)" }
                                 ?? (entry.attempts == 0 ? "Sendes så snart det er nett"
                                     : "Sendes av seg selv når nettet er tilbake · trykk for å se Utboks"))
                                .font(.caption)
                                .foregroundStyle(entry.lastError != nil && entry.delivered != true ? Color.red : Color.secondary)
                                .lineLimit(1)
                        }
                    }
                }
                .buttonStyle(.plain)
                .listRowInsets(EdgeInsets(top: 6, leading: 32, bottom: 6, trailing: 16))
                .listRowSeparator(.hidden)
                .listRowBackground(Theme.background)
                .swipeActions(edge: .trailing) {
                    Button(role: .destructive) { mail.removeFromOutbox(entry.id) } label: {
                        Label("Slett", systemImage: "trash")
                    }
                }
            }

            // Rolig linje, ikke rødt banner (Tor 30.11)
            ForEach(errorBanners) { banner in
                Label(banner.text, systemImage: "wifi.exclamationmark")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .listRowInsets(EdgeInsets(top: 2, leading: 32, bottom: 2, trailing: 16))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Theme.background)
            }

            if searchFocused || isSearchActive {
                // Én kompakt linje: hvor det søkes + antall treff (Tor 30.11)
                HStack(spacing: 10) {
                    Picker("Søk i", selection: $searchScope) {
                        Text(title).tag(SearchScope.current)
                        Text("Alle mapper").tag(SearchScope.all)
                    }
                    .pickerStyle(.segmented)
                    .fixedSize()
                    Spacer(minLength: 4)
                    if isSearchActive {
                        if mail.isSearching { ProgressView().controlSize(.small) }
                        Text(shortSearchStatus)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .accessibilityLabel(searchStatus)
                    }
                }
                .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                .listRowSeparator(.hidden)
                .listRowBackground(Theme.background)
            }

            if searchFocused {
                searchSuggestionRows
            }

            // Søkeresultatet: i dag, i går, denne uken … og eldre år under årstallet (Tor 2.12.2026)
            ForEach(DateSections.group(listItems, enabled: mail.scope != .snoozed, byYear: isSearchActive)) { section in
                Section {
                    ForEach(section.items) { item in
                        messageRow(item)
                    }
                } header: {
                    if let title = section.title {
                        Text(title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .textCase(nil)
                    }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .scrollDismissesKeyboard(.immediately)
        .refreshable {
            if isSearchActive {
                await mail.search(searchText, scope: searchScope, force: true)
            } else {
                await refresh()
            }
        }
        // Lista lukker seg rolig etter en rad som er sveipet eller arkivert bort
        .animation(.smooth(duration: 0.38), value: listItems.map(\.id))
        .onChange(of: searchText) { _, text in
            // Lagres bare etter oppstart, så et tomt felt ved start ikke sletter forrige søk
            if didInitialRefresh { savedSearch = text.trimmingCharacters(in: .whitespaces).isEmpty ? "" : text }
        }
        .onChange(of: searchScope) { _, scope in savedSearchScope = scope.rawValue }
        // Ny indeks når du begynner å søke, hvis den er eldre enn 20 minutter
        .onChange(of: searchFocused) { _, focused in if focused { Task { await mail.updateSearchIndex() } } }
        .task(id: "\(searchText)|\(searchScope.rawValue)|\(title)") {
            guard !searchText.trimmingCharacters(in: .whitespaces).isEmpty else {
                if path.isEmpty { mail.clearSearch() }
                return
            }
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else { return }
            await mail.search(searchText, scope: searchScope)
            // Et søk som får stå i fred en liten stund, huskes under «Nylige søk»
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { mail.rememberSearch(searchText) }
        }
        .overlay {
            // Ikke over forslagene mens du skriver
            if isSearchActive && listItems.isEmpty && !mail.isSearching && !searchFocused {
                ContentUnavailableView.search(text: searchText)
            } else if !isSearchActive && listItems.isEmpty {
                if mail.isLoading || (isFolderScope && mail.loadingFolder != nil) {
                    ProgressView("Henter e-post …")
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
                    ContentUnavailableView(emptyTitle, systemImage: "tray",
                                           description: Text("Dra ned for å oppdatere."))
                }
            }
        }
    }

    /// Utboks-linja øverst i lista: bare e-post som har feilet, venter på nett eller er planlagt.
    /// (Under en vanlig sending er e-posten også «levert» en liten stund mens kopien lagres i Sendt – den vises ikke.)
    static func visesIUtboksLinja(_ e: OutboxEntry) -> Bool {
        if e.lastError != nil || e.attempts > 0 { return true }
        if e.scheduled == true, let t = e.sendAfter, t > Date() { return true }
        return false
    }

    // MARK: Rad

    @ViewBuilder
    /// Faktura: «Send til Fiken» på raden, eller «Sendt til Fiken» når den er sendt
    private func fikenState(_ item: MailItem) -> MessageRow.FikenState {
        _ = mail.fikenSent
        if let sent = Fiken.sentDate(item) { return .sent(sent) }
        return Fiken.looksLikeInvoice(item) ? .available : .none
    }

    private func messageRow(_ item: MailItem) -> some View {
        // Usynlig lenke under raden: ingen pil til høyre, som i Mail
        MessageRow(item: item, account: accounts.account(item.accountID),
                   threadCount: members(of: item).count,
                   showAccount: showAccountDots,
                   showRecipient: showsRecipient,
                   snoozedUntil: mail.snoozeDate(for: item),
                   hasSuggestion: mail.suggestion(for: item.id).map { $0.iKalenderen == nil } ?? false,
                   task: tasks.task(for: item),
                   ruleFailure: mail.ruleFailures[item.id],
                   fiken: fikenState(item),
                   onFiken: { Task { await mail.sendToFiken(item) } },
                   vedlegg: MailItem.vedleggNavn(i: members(of: item)))
            // Første linje hentes når raden vises, også langt nede i søk og mapper (Tor 5.12.2026)
            .onAppear { mail.ensurePreview(item) }
            .background {
                if mail.scope != .folder(.drafts) && !deltVisning {
                    NavigationLink(value: item) { EmptyView() }.opacity(0)
                }
            }
            // Delt visning: trykk viser e-posten til høyre
            .simultaneousGesture(TapGesture().onEnded { path = [item] },
                                 including: deltVisning && mail.scope != .folder(.drafts) ? .all : .subviews)
            .accessibilityAddTraits(deltVisning && path.last?.id == item.id ? .isSelected : [])
            // Kladd åpnes i skrivevinduet (gjelder bare i Kladd-mappen)
            .simultaneousGesture(TapGesture().onEnded {
                Task {
                    let message = try? await mail.message(for: item)
                    compose = .fromDraft(item, message)
                }
            }, including: mail.scope == .folder(.drafts) ? .all : .subviews)
        .modifier(DirectSwipe(enabled: settings.directSwipe,
                              left: settings.swipeLeftFirst,
                              right: settings.swipeRightFirst,
                              // Luft til venstre for blå prikk og tekst, som Spark (Tor 30.11)
                              insets: EdgeInsets(top: 10, leading: 32, bottom: 10, trailing: 14),
                              leaving: mail.leaving[item.id],
                              perform: { perform($0, on: item) }))
        .swipeActions(edge: .trailing, allowsFullSwipe: settings.swipeLeftFirst != .none) {
            if !settings.directSwipe {
                swipeButton(settings.swipeLeftFirst, item)
                swipeButton(settings.swipeLeftSecond, item)
            }
        }
        .swipeActions(edge: .leading, allowsFullSwipe: settings.swipeRightFirst != .none) {
            if !settings.directSwipe {
                swipeButton(settings.swipeRightFirst, item)
                swipeButton(settings.swipeRightSecond, item)
            }
        }
        .contextMenu {
            MessageActions(item: item, compose: $compose, moving: $moving, taskCompose: $taskCompose)
        } preview: {
            MessagePeek(item: item)
                .environmentObject(mail)
        }
        .listRowBackground(deltVisning && path.last?.id == item.id
                           ? AnyView(Theme.accent.opacity(0.18)) : AnyView(Theme.background))
        .listRowSeparator(.hidden)
    }

    // MARK: Søk

    private var isSearchActive: Bool {
        !searchText.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private var listItems: [MailItem] { threaded.rows }

    /// Én rad per samtale (Innstillinger → Samle samtaler). Ikke i Kladd og Utsatt.
    private var threaded: (rows: [MailItem], members: [String: [MailItem]]) {
        var list = isSearchActive ? mail.searchResults : mail.visibleItems
        // E-post en ny regel holder på å arkivere, vises ikke
        if !mail.hiddenByRule.isEmpty { list = list.filter { !mail.hiddenByRule.contains($0.id) } }
        guard settings.groupThreads, mail.scope != .snoozed, mail.scope != .folder(.drafts) else { return (list, [:]) }
        return threadCache.collapse(list)
    }
    /// Samtalene regnes ut én gang per endring i lista, ikke for hver rad
    @State private var threadCache = ThreadCache()

    /// Alle e-postene raden står for (hele samtalen), til sveip og handlinger
    private func members(of item: MailItem) -> [MailItem] {
        threaded.members[item.id] ?? [item]
    }

    private var isFolderScopeForSearch: Bool {
        if case .folder = mail.scope { return true }
        return false
    }

    private var shortSearchStatus: String {
        let n = mail.searchResults.count
        if mail.isSearching && n == 0 { return "Søker …" }
        if n >= MailStore.searchLimit { return "\(n)+ treff" }
        return n == 1 ? "1 treff" : "\(n) treff"
    }

    private var searchStatus: String {
        let n = mail.searchResults.count
        let place = searchScope == .all ? "alle mapper" : (isFolderScopeForSearch ? title.lowercased() : "\(title.lowercased()) og arkiv")
        if mail.isSearching { return n == 0 ? "Søker i \(place) …" : "\(n) treff så langt i \(place) …" }
        if n >= MailStore.searchLimit { return "Over \(n) treff i \(place) – de nyeste vises" }
        return n == 1 ? "1 treff i \(place)" : "\(n) treff i \(place)"
    }

    /// Forslag: nylige søk med en gang, så kontakter og «eksakt frase»/«i emnet» mens du skriver (som Spark)
    @ViewBuilder
    private var searchSuggestionRows: some View {
        let typed = searchText.trimmingCharacters(in: .whitespaces)
        if typed.isEmpty {
            if !mail.recentSearches.isEmpty {
                Section("Nylige søk") {
                    ForEach(mail.recentSearches, id: \.self) { recent in
                        Label(recent, systemImage: "clock.arrow.circlepath")
                            .foregroundStyle(.primary)
                            .suggestionTap(complete: complete, recent)
                    }
                    Button("Tøm nylige søk", role: .destructive) { mail.clearRecentSearches() }
                        .font(.footnote)
                }
            }
        } else {
            let recents = mail.recentSearches.filter {
                $0.localizedCaseInsensitiveContains(typed) && $0.caseInsensitiveCompare(typed) != .orderedSame
            }.prefix(3)
            if !recents.isEmpty {
                Section("Nylige søk") {
                    ForEach(Array(recents), id: \.self) { recent in
                        Label(recent, systemImage: "clock.arrow.circlepath").suggestionTap(complete: complete, recent)
                    }
                }
            }
            let people = mail.contactSuggestions(for: searchText)
            if !people.isEmpty {
                Section("Kontakter") {
                    ForEach(people, id: \.address) { person in
                        HStack(spacing: 12) {
                            Avatar(name: person.name, key: person.address, size: 34)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(person.name).foregroundStyle(.primary).lineLimit(1)
                                Text(person.address).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        .suggestionTap(complete: complete, replacingLastWord(with: MailStore.fromToken(name: person.name, address: person.address) + " "))
                    }
                }
            }
            if !typed.contains("\"") && !typed.contains(":") {
                Section("Søk etter") {
                    Label("«\(typed)» som eksakt frase", systemImage: "quote.opening")
                        .suggestionTap(complete: complete, "\"\(typed)\" ")
                    Label("«\(typed)» i emnefeltet", systemImage: "textformat")
                        .suggestionTap(complete: complete, "emne:\"\(typed)\" ")
                    Label("E-post fra «\(typed)»", systemImage: "person")
                        .suggestionTap(complete: complete, "fra:\"\(typed)\" ")
                    Label("E-post til «\(typed)»", systemImage: "paperplane")
                        .suggestionTap(complete: complete, "til:\"\(typed)\" ")
                }
            }
        }
    }

    /// Fyller inn et forslag og søker (som et trykk på et søkeforslag i Mail)
    private func complete(_ text: String) {
        searchText = text
        if !text.hasSuffix(" ") {
            searchFocused = false
            mail.rememberSearch(text)
        }
    }

    /// Selve søkefeltet: egen linje i full bredde mens du søker
    private var searchField: some View {
        SearchTextField(text: $searchText, isFocused: $searchFocused, prompt: "Søk i \(title.lowercased())") {
            searchFocused = false
            mail.rememberSearch(searchText)
            Task { await mail.search(searchText, scope: searchScope, force: true) }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 36)
    }

    /// «Søk»-feltet i topplinjen: trykk, så kommer søkefeltet på egen linje med tastaturet oppe
    private var searchOpener: some View {
        Button {
            withAnimation(.snappy) { searchFocused = true }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                Text("Søk").lineLimit(1)
                Spacer(minLength: 0)
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .frame(width: searchFieldWidth, height: 36)
            .background(Color(.tertiarySystemFill), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Søk i \(title.lowercased())")
    }

    /// Plassen som er igjen til høyre for «Innboks ⌄» i topplinjen
    private var searchFieldWidth: CGFloat {
        let screen = listeBredde > 0 ? listeBredde : 400
        let titleWidth = CGFloat(title.count) * 11 + 30
        return max(110, min(260, screen - 44 - titleWidth - 110))
    }

    private func replacingLastWord(with token: String) -> String {
        var parts = searchText.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        if !parts.isEmpty { parts.removeLast() }
        return (parts + [token]).joined(separator: " ").trimmingCharacters(in: .init(charactersIn: " ")) + " "
    }

    // MARK: Sveip

    private func perform(_ action: SwipeAction, on item: MailItem) {
        // Sveip på en samtale gjelder hele samtalen (som i Mail)
        let all = members(of: item)
        switch action {
        case .none: break
        case .archive: Task { for m in all { await mail.archive(m) } }
        case .trash: Task { for m in all { await mail.trash(m) } }
        case .toggleRead:
            let makeSeen = !item.isSeen
            Task { for m in all where m.isSeen != makeSeen { await mail.toggleSeen(m) } }
        case .flag: Task { await mail.toggleFlag(item) }
        case .move: moving = item
        case .task: taskCompose = TaskComposeRequest(item: item, suggestion: tasks.suggestion(for: item))
        case .snooze:
            if mail.snoozeDate(for: item) != nil { mail.unsnooze(item) } else { snoozing = item }
        }
    }

    @ViewBuilder
    private func swipeButton(_ action: SwipeAction, _ item: MailItem) -> some View {
        switch action {
        case .none:
            EmptyView()
        case .archive:
            Button { perform(.archive, on: item) } label: {
                Label("Arkiver", systemImage: "archivebox.fill")
            }.tint(Theme.archive)
        case .trash:
            Button { perform(.trash, on: item) } label: {
                Label("Slett", systemImage: "trash.fill")
            }.tint(.red)
        case .toggleRead:
            Button { perform(.toggleRead, on: item) } label: {
                Label(item.isSeen ? "Ulest" : "Lest",
                      systemImage: item.isSeen ? "envelope.badge.fill" : "envelope.open.fill")
            }.tint(Theme.accent)
        case .flag:
            Button { Task { await mail.toggleFlag(item) } } label: {
                Label(item.isFlagged ? "Løsne" : "Fest",
                      systemImage: item.isFlagged ? "pin.slash.fill" : "pin.fill")
            }.tint(Theme.flag)
        case .move:
            Button { moving = item } label: {
                Label("Flytt", systemImage: "folder.fill")
            }.tint(.indigo)
        case .snooze:
            Button { perform(.snooze, on: item) } label: {
                Label("Utsett", systemImage: "clock.fill")
            }.tint(.purple)
        case .task:
            Button { taskCompose = TaskComposeRequest(item: item, suggestion: tasks.suggestion(for: item)) } label: {
                Label("Gjøremål", systemImage: "checklist")
            }.tint(.teal)
        }
    }

    // MARK: Oppdatering og varsler

    private func refresh() async {
        Task { await neste.oppdater(tving: true) }
        await mail.refresh()
        await tasks.refresh(for: mail.items, threads: await mail.loadGmailThreads(for: mail.items))
        await tasks.autoSuggest(items: mail.items, accounts: accounts) { mail.cachedText(for: $0) }
        NotificationManager.shared.updateBadge(unread: mail.items.filter { !$0.isSeen }.count,
                                               enabled: settings.badgeUnread)
    }

    /// Trykk på et e-postvarsel: gå rett til den e-posten (Tor 4.12.2026).
    /// E-posten som sto åpen fra før, lukkes med en gang, så du aldri ser en gammel e-post først.
    private func openFromNotification() async {
        guard let id = notifications.openItemID else { return }
        let messageID = notifications.openMessageID
        showCalendar = false
        path = []
        if let item = await mail.finnFraVarsel(itemID: id, messageID: messageID) {
            path = [item]
            varselÅpnet = Date()
        }
        notifications.openItemID = nil
        notifications.openMessageID = nil
    }

    // MARK: Kalendersett

    private var calendarSetMenu: some View {
        Button { showCalendars = true } label: {
            Image(systemName: "square.stack.3d.up")
        }
        .accessibilityLabel("Kalendersett: \(calendar.activeSetName)")
    }

    // MARK: Postkasser

    private var showAccountDots: Bool {
        if case .account = mail.scope { return false }
        return mail.accountFilter == nil && accounts.active.count > 1
    }

    /// ☰-menyen: alle innbokser eller én konto
    private var accountMenu: some View {
        Menu {
            Section("Innbokser") {
                accountButton(nil, "Alle innbokser", "tray.2")
                ForEach(accounts.active) { acc in
                    accountButton(acc.id, acc.label, "tray")
                }
            }
            if accounts.accounts.contains(where: \.isPaused) {
                Section("Pauset") {
                    ForEach(accounts.accounts.filter(\.isPaused)) { acc in
                        Text(acc.label)
                    }
                }
            }
            // Innstillinger ligger her, ikke som egen knapp i søylen (Tor 30.11.2026)
            Section {
                Button { showSettings = true } label: { Label("Innstillinger", systemImage: "gearshape") }
            }
        } label: {
            Image(systemName: "line.3.horizontal")
        }
        .accessibilityLabel("Velg innboks")
    }

    private func accountButton(_ id: UUID?, _ name: String, _ icon: String) -> some View {
        let count = mail.unreadInbox(id)
        return Button {
            mail.accountFilter = id
            path = []
        } label: {
            Label(count > 0 ? "\(name) (\(count))" : name,
                  systemImage: mail.accountFilter == id ? "checkmark" : icon)
        }
    }

    /// «Innboks ⌄»: Innboks, Ulest, Festet, Utsatt, Kladd, Sendt …
    private var folderMenu: some View {
        Menu {
            mailboxMenu
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 4) {
                    Text(title).font(.title3.weight(.bold))
                    Image(systemName: "chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                }
                if let id = mail.accountFilter, let acc = accounts.account(id) {
                    Text(acc.label).font(.caption).foregroundStyle(.secondary)
                }
                // Poengene i dag og dagsmålet, under tittelen (ingen egen linje)
                if let s = poeng.status {
                    HStack(spacing: 4) {
                        Text("\(s.poeng) p i dag").foregroundStyle(.green).fontWeight(.semibold)
                        Text("· \(s.lukket)/\(s.dagsmal)").foregroundStyle(.secondary)
                        if let g = poeng.gevinst {
                            Text("+\(g.poeng)").foregroundStyle(.green).fontWeight(.heavy)
                                .transition(.scale(scale: 0.4).combined(with: .opacity))
                        }
                    }
                    .font(.caption)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                }
            }
            .foregroundStyle(.primary)
            .fixedSize()
        }
        .accessibilityLabel("Postkasse: \(title)")
    }

    private var title: String {
        switch mail.scope {
        case .all: return "Innboks"
        case .unread: return "Ulest"
        case .flagged: return "Festet"
        case .snoozed: return "Utsatt"
        case .account(let id): return accounts.account(id)?.label ?? "Innboks"
        case .filter(let id): return settings.filter(id)?.name ?? "Filter"
        case .folder(let folder): return folder.title
        }
    }

    private var emptyTitle: String {
        switch mail.scope {
        case .all: return "Innboksen er tom"
        case .flagged: return "Ingen festede e-poster"
        case .snoozed: return "Ingen utsatte e-poster"
        default: return "Ingen e-post her"
        }
    }

    private var isFolderScope: Bool {
        if case .folder = mail.scope { return true }
        return false
    }

    private var showsRecipient: Bool {
        if case .folder(let folder) = mail.scope { return folder.showsRecipient }
        return false
    }

    /// Menyen bak tittelen
    @ViewBuilder
    private var mailboxMenu: some View {
        Section {
            scopeButton(.all, "Innboks", "tray")
            scopeButton(.unread, "Ulest", "envelope.badge")
            scopeButton(.flagged, "Festet", "pin")
            scopeButton(.snoozed, "Utsatt", "clock")
        }
        Section {
            ForEach([SpecialFolder.drafts, .sent, .archive, .junk, .trash], id: \.self) { folder in
                scopeButton(.folder(folder), folder.title, folder.icon)
            }
            // Utboks: det som venter på å bli sendt (Tor 1.12.2026)
            Button { showOutbox = true } label: {
                let waiting = mail.outbox.filter { $0.delivered != true }.count
                Label(waiting > 0 ? "Utboks (\(waiting))" : "Utboks", systemImage: "tray.and.arrow.up")
            }
        }
        if !settings.filters.isEmpty {
            Section("Filtre") {
                ForEach(settings.filters) { f in
                    scopeButton(.filter(f.id), f.name, f.icon)
                }
            }
        }
    }

    private func scopeButton(_ scope: MailboxScope, _ title: String, _ icon: String) -> some View {
        let count: Int = {
            if case .folder = scope { return 0 }
            if scope == .snoozed { return mail.items(in: .snoozed).count }
            return mail.unreadCount(in: scope)
        }()
        return Button {
            mail.scope = scope
            path = []
        } label: {
            Label(count > 0 ? "\(title) (\(count))" : title,
                  systemImage: mail.scope == scope ? "checkmark" : icon)
        }
    }

    private struct Banner: Identifiable {
        let id: UUID
        let text: String
    }

    private var errorBanners: [Banner] {
        mail.accountErrors
            .filter { id, _ in
                if case .account(let shown) = mail.scope { return id == shown }
                return true
            }
            .map { Banner(id: $0.key, text: "\(accounts.account($0.key)?.label ?? "Konto"): \($0.value)") }
            .sorted { $0.text < $1.text }
    }
}

/// Handlingene i menyen ved langt trykk (og i lesevisningen)
struct MessageActions: View {
    let item: MailItem
    @Binding var compose: ComposeContext?
    @Binding var moving: MailItem?
    @Binding var taskCompose: TaskComposeRequest?
    @EnvironmentObject var mail: MailStore
    @EnvironmentObject var tasks: TaskStore
    @EnvironmentObject var settings: SettingsStore

    var body: some View {
        Button {
            Task {
                let message = try? await mail.message(for: item)
                compose = .reply(item, message, all: false)
            }
        } label: { Label("Svar", systemImage: "arrowshape.turn.up.left") }
        Button {
            Task {
                let message = try? await mail.message(for: item)
                compose = .forward(item, message)
            }
        } label: { Label("Videresend", systemImage: "arrow.right") }
        Divider()
        Button { Task { await mail.toggleSeen(item) } } label: {
            Label(item.isSeen ? "Merk som ulest" : "Merk som lest",
                  systemImage: item.isSeen ? "envelope.badge" : "envelope.open")
        }
        Button { Task { await mail.toggleFlag(item) } } label: {
            Label(item.isFlagged ? "Løsne" : "Fest", systemImage: item.isFlagged ? "pin.slash" : "pin")
        }
        Button { taskCompose = TaskComposeRequest(item: item, suggestion: tasks.suggestion(for: item)) } label: {
            Label(tasks.task(for: item) == nil ? "Lag gjøremål" : "Lag nytt gjøremål", systemImage: "checklist")
        }
        Menu {
            SnoozeMenuItems(item: item)
        } label: {
            Label(mail.snoozeDate(for: item) == nil ? "Utsett" : "Utsatt", systemImage: "clock")
        }
        if Fiken.sentDate(item) == nil && item.hasAttachments {
            Button { Task { await mail.sendToFiken(item) } } label: { Label("Send til Fiken", systemImage: "doc.text") }
        }
        Button { moving = item } label: { Label("Flytt til …", systemImage: "folder") }
        Button { Task { await mail.archive(item) } } label: { Label("Arkiver", systemImage: "archivebox") }
        Button(role: .destructive) { Task { await mail.trash(item) } } label: { Label("Slett", systemImage: "trash") }
    }
}

/// Tittevisning ved langt trykk. Merker aldri e-posten som lest.
struct MessagePeek: View {
    let item: MailItem
    @EnvironmentObject var mail: MailStore
    @State private var text: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Avatar(name: item.senderName, key: item.senderAddress, size: 34)
                VStack(alignment: .leading) {
                    Text(item.senderName).font(.headline).lineLimit(1)
                    Text(DateText.list(item.date)).font(.caption).foregroundStyle(.secondary)
                }
            }
            Text(item.subject).font(.subheadline.weight(.semibold))
            Divider()
            if let text {
                Text(text).font(.callout).frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
            Spacer(minLength: 0)
        }
        .padding()
        .frame(width: 360, height: 460, alignment: .topLeading)
        .task {
            text = await mail.plainText(for: item) ?? item.preview ?? ""
        }
    }
}

/// Velg mappe å flytte til
struct FolderPicker: View {
    let accountID: UUID
    let onPick: (String) -> Void
    @EnvironmentObject var mail: MailStore
    @Environment(\.dismiss) private var dismiss
    @State private var folders: [String]?
    @State private var search = ""

    var body: some View {
        NavigationStack {
            List {
                if let folders {
                    ForEach(folders.filter { search.isEmpty || $0.localizedCaseInsensitiveContains(search) }, id: \.self) { f in
                        Button {
                            onPick(f)
                            dismiss()
                        } label: {
                            Label(f, systemImage: "folder")
                        }
                    }
                } else {
                    ProgressView()
                }
            }
            .searchable(text: $search, prompt: "Søk etter mappe")
            .navigationTitle("Flytt til")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Avbryt") { dismiss() } }
            }
            .task { folders = await mail.folders(for: accountID) }
        }
    }
}

/// Kalenderikon med dagens dato (som i Spark)
struct CalendarButtonIcon: View {
    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(Color.primary).frame(height: 4)
            Text("\(CalendarMath.day(Date()))")
                .font(.system(size: 14, weight: .bold, design: .rounded))
                .foregroundStyle(.primary)
                .frame(maxHeight: .infinity)
        }
        .frame(width: 26, height: 26)
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.primary, lineWidth: 2))
    }
}

struct MessageRow: View {
    let item: MailItem
    let account: Account?
    /// Antall e-poster i samtalen raden står for
    var threadCount: Int = 1
    var showAccount: Bool
    /// Sendt/Kladd: vis mottaker i stedet for avsender
    var showRecipient = false
    var snoozedUntil: Date?
    var hasSuggestion = false
    var task: GjorelisteAPI.LinkedTask?
    /// En regel fikk ikke arkivert/slettet/flyttet denne: rødt emne og forklaring
    var ruleFailure: String?
    enum FikenState: Equatable { case none, available, sent(Date) }
    var fiken: FikenState = .none
    var onFiken: () -> Void = {}
    /// Filnavnene på vedleggene i e-posten/samtalen
    var vedlegg: [String] = []

    private var personName: String { showRecipient ? item.recipientName : item.senderName }
    @AppStorage(Theme.fontStyleKey) private var fontStyle = Theme.FontStyle.spark.rawValue
    private var style: Theme.FontStyle { Theme.FontStyle(rawValue: fontStyle) ?? .spark }

    var body: some View {
        // Uten avatar og kontoprikk, som Spark (Tor 30.11): bare blå prikk for ulest
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(personName)
                        .font(.body.weight(item.isSeen ? style.readWeight : style.nameWeight))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if let task {
                        // Poengene gjøremålet gir (Tor 3.12.2026)
                        PoengMerke(task: task)
                    }
                    if hasSuggestion {
                        Image(systemName: "calendar.badge.plus").font(.caption).foregroundStyle(Theme.accent)
                    }
                    if item.isFlagged {
                        Image(systemName: "pin.fill").font(.caption).foregroundStyle(Theme.flag)
                    }
                    if threadCount > 1 {
                        Text("\(threadCount)")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Color(.tertiarySystemFill), in: Capsule())
                            .accessibilityLabel("\(threadCount) e-poster i samtalen")
                    }
                    if let snoozedUntil {
                        Label(SnoozeOption.describe(snoozedUntil), systemImage: "clock")
                            .font(.caption)
                            .foregroundStyle(.purple)
                    } else {
                        Text(DateText.list(item.date))
                            .font(.caption)
                            .foregroundStyle(item.isSeen ? Color.secondary : Theme.accent)
                    }
                }
                Text(item.subject)
                    .font(.subheadline.weight(item.isSeen && ruleFailure == nil ? style.readWeight : style.subjectWeight))
                    .foregroundStyle(ruleFailure != nil ? Color.red : item.isSeen ? Color.secondary : Color.primary)
                    .lineLimit(1)
                if let account, account.inboxHidden, item.folder == "INBOX" {
                    SkjultInnboksMerke(konto: account.label)
                }
                if let ruleFailure {
                    Label(ruleFailure, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                        .lineLimit(2)
                }
                Text(item.preview.flatMap { $0.isEmpty ? nil : $0 } ?? " ")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .redacted(reason: item.preview == nil ? .placeholder : [])
                if !vedlegg.isEmpty {
                    VedleggMerke(navn: vedlegg).padding(.top, 2)
                }
                switch fiken {
                case .available:
                    Button(action: onFiken) {
                        Label("Send til Fiken", systemImage: "arrow.right")
                            .font(.subheadline.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
                    .tint(.green)
                    .padding(.top, 4)
                case .sent(let date):
                    Label("Sendt til Fiken \(DateText.list(date))", systemImage: "checkmark.circle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.green)
                        .padding(.top, 2)
                case .none:
                    EmptyView()
                }
            }
        }
        .overlay(alignment: .leading) {
            if !item.isSeen {
                Circle().fill(Theme.unreadDot).frame(width: 9, height: 9).offset(x: -19)
            }
        }
        .contentShape(Rectangle())
    }
}

struct WelcomeView: View {
    @State private var editing: Account?

    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            Image(systemName: "paperplane.circle.fill")
                .font(.system(size: 84))
                .foregroundStyle(Theme.accent.gradient)
            Text("Brev").font(.largeTitle.bold())
            Text("Legg til en konto for å komme i gang.")
                .foregroundStyle(.secondary)
            VStack(spacing: 12) {
                Button { editing = .sparhell() } label: {
                    Label("Legg til sparhell.no", systemImage: "envelope").frame(maxWidth: .infinity)
                }
                Button { editing = .gmail() } label: {
                    Label("Legg til Gmail", systemImage: "envelope").frame(maxWidth: .infinity)
                }
                Button { editing = .blank() } label: {
                    Label("Annen konto", systemImage: "plus").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .padding(.horizontal, 32)
            Spacer()
        }
        .sheet(item: $editing) { account in
            NavigationStack { AccountEditView(account: account, isNew: true) }
        }
    }
}


/// «Arkivert · Angre» nederst etter arkiver/slett/flytt, som i Mail og Gmail (Tor 1.12.2026).
/// Kort tekst og Angre i ca. 5 sekunder – ikke en snackbar med annen informasjon.
struct UndoRemovalBar: View {
    @EnvironmentObject var mail: MailStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if let bubble = mail.undoBubble {
                HStack(spacing: 14) {
                    Text(bubble.text)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 12)
                    Button("Angre") {
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        withAnimation(reduceMotion ? nil : .snappy) { mail.undoRemoval() }
                    }
                    .fontWeight(.semibold)
                    .accessibilityHint("Angrer \(bubble.text.lowercased())")
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .glassEffect(.regular.interactive(), in: .capsule)
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                .onAppear {
                    UIAccessibility.post(notification: .announcement, argument: "\(bubble.text). Angre er tilgjengelig.")
                }
            }
        }
        .animation(reduceMotion ? nil : .snappy, value: mail.undoBubble)
    }
}

/// «Sendt · gjøremålet er huket av · Angre» når et svar huket av et gjøremål (Tor 1.12.2026)
/// Linja øverst i innboksen med ett gjøremål (Tor 4.12.2026): trykk = åpne i Gjøreliste, sirkelen = huk av.
/// Sveip mot venstre = Gjort, mot høyre = vis en annen. Langt trykk: tommel opp/ned for om den hjelper.
struct NesteGjoremalRad: View {
    let oppgave: GjorelisteAPI.NesteOppgave
    @ObservedObject private var neste = NesteGjoremalStore.shared
    @AppStorage(NesteGjoremalStore.visKey) private var vis = true
    @State private var hukket = false

    var body: some View {
        HStack(spacing: 6) {
            Button(action: huk) {
                Image(systemName: hukket ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(hukket ? Color.green : Theme.accent)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Huk av «\(oppgave.t)»")
            .sensoryFeedback(.success, trigger: hukket) { _, ny in ny }

            Button {
                neste.apne()
            } label: {
                VStack(alignment: .leading, spacing: 1) {
                    Text(oppgave.t)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                        .strikethrough(hukket)
                        .lineLimit(1)
                    Label(NesteGjoremalStore.undertekst(oppgave), systemImage: NesteGjoremalStore.symbol(oppgave))
                        .labelStyle(.titleAndIcon)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Gjøremål: \(oppgave.t). \(NesteGjoremalStore.undertekst(oppgave))")
            .accessibilityHint("Åpner gjøremålet i Gjøreliste")
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button(action: huk) { Label("Gjort", systemImage: "checkmark") }
                .tint(.green)
        }
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button { Task { await neste.annen() } } label: {
                Label("Vis en annen", systemImage: "arrow.triangle.2.circlepath")
            }
            .tint(.indigo)
        }
        .contextMenu {
            Button(action: huk) { Label("Gjort", systemImage: "checkmark.circle") }
            Button { neste.apne() } label: { Label("Åpne i Gjøreliste", systemImage: "checklist") }
            Button { Task { await neste.annen() } } label: { Label("Vis en annen", systemImage: "arrow.triangle.2.circlepath") }
            Section("Hjelper dette valget deg i gang?") {
                Button { neste.gi(tommel: 1) } label: {
                    Label("Ja", systemImage: neste.tommel == 1 ? "hand.thumbsup.fill" : "hand.thumbsup")
                }
                Button { neste.gi(tommel: -1) } label: {
                    Label("Nei", systemImage: neste.tommel == -1 ? "hand.thumbsdown.fill" : "hand.thumbsdown")
                }
            }
            Button { withAnimation { vis = false } } label: { Label("Skjul linja", systemImage: "eye.slash") }
        }
    }

    private func huk() {
        guard !hukket else { return }
        withAnimation(.snappy) { hukket = true }
        Task {
            // Haken og streken får vises et øyeblikk før neste gjøremål tar plassen
            try? await Task.sleep(for: .milliseconds(450))
            await neste.gjort()
            hukket = false
        }
    }
}

struct TaskDoneBar: View {
    @EnvironmentObject var tasks: TaskStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if let bubble = tasks.doneBubble {
                HStack(spacing: 14) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text(tasks.doneTekst)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 12)
                    Button("Angre") {
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        Task { await tasks.undoDone() }
                    }
                    .fontWeight(.semibold)
                    .accessibilityHint("Gjør «\(bubble.title)» uferdig igjen")
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .glassEffect(.regular.interactive(), in: .capsule)
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                .sensoryFeedback(.success, trigger: bubble.id)
                .onAppear {
                    UIAccessibility.post(notification: .announcement, argument: "Gjøremålet \(bubble.title) er huket av. Angre er tilgjengelig.")
                }
            }
        }
        .animation(reduceMotion ? nil : .snappy, value: tasks.doneBubble?.id)
    }
}

/// «Sender … Angre» nederst, som «Angre sending» i Apple Mail
struct UndoSendBar: View {
    @EnvironmentObject var mail: MailStore

    var body: some View {
        if let pending = mail.pendingSend {
            TimelineView(.periodic(from: .now, by: 0.25)) { timeline in
                let left = max(0, Int(ceil(pending.deadline.timeIntervalSince(timeline.date))))
                HStack(spacing: 14) {
                    ProgressView(value: Double(left),
                                 total: Double(max(mail.settings.undoSendSeconds, 1)))
                        .progressViewStyle(.circular)
                        .controlSize(.small)
                        .overlay { Text("\(left)").font(.caption2.monospacedDigit()) }
                    Text("Sender …")
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 12)
                    Button("Angre sending") {
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        withAnimation(.snappy) { mail.undoSend() }
                    }
                    .fontWeight(.semibold)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .glassEffect(.regular.interactive(), in: .capsule)
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
            }
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}


/// Systemets søkefelt (UISearchTextField) – samme utseende som i Mail, med forstørrelsesglass og ⓧ.
struct SearchTextField: UIViewRepresentable {
    @Binding var text: String
    @Binding var isFocused: Bool
    var prompt: String
    var onSubmit: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UISearchTextField {
        let field = UISearchTextField()
        field.delegate = context.coordinator
        field.returnKeyType = .search
        field.autocorrectionType = .no
        field.autocapitalizationType = .none
        field.clearButtonMode = .always
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .editingChanged)
        return field
    }

    func updateUIView(_ field: UISearchTextField, context: Context) {
        context.coordinator.parent = self
        if field.text != text { field.text = text }
        field.placeholder = prompt
        if !isFocused && field.isFirstResponder { field.resignFirstResponder() }
        // Søkeknappen i søylen: feltet dukker opp og tastaturet kommer med en gang
        if isFocused && !field.isFirstResponder {
            Task { @MainActor in field.becomeFirstResponder() }
        }
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: SearchTextField
        init(_ parent: SearchTextField) { self.parent = parent }

        @objc func changed(_ field: UITextField) { parent.text = field.text ?? "" }

        func textFieldDidBeginEditing(_ field: UITextField) { parent.isFocused = true }
        func textFieldDidEndEditing(_ field: UITextField) { parent.isFocused = false }

        func textFieldShouldReturn(_ field: UITextField) -> Bool {
            parent.onSubmit()
            field.resignFirstResponder()
            return true
        }

        func textFieldShouldClear(_ field: UITextField) -> Bool {
            parent.text = ""
            return true
        }
    }
}

private extension View {
    /// Gjør en forslagsrad trykkbar (erstatter .searchCompletion, som bare virker med .searchable)
    func suggestionTap(complete: @escaping (String) -> Void, _ text: String) -> some View {
        Button { complete(text) } label: { self.contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .foregroundStyle(.primary)
    }
}


/// Husker sist utregnede samtaler, så lista ikke regnes ut på nytt for hver rad
@MainActor
final class ThreadCache {
    private var key = ""
    private var value: (rows: [MailItem], members: [String: [MailItem]]) = ([], [:])

    func collapse(_ list: [MailItem]) -> (rows: [MailItem], members: [String: [MailItem]]) {
        var hasher = Hasher()
        for item in list { hasher.combine(item.id); hasher.combine(item.isSeen); hasher.combine(item.isFlagged); hasher.combine(item.preview) }
        let k = "\(list.count)-\(hasher.finalize())"
        if k != key {
            key = k
            value = MailStore.collapseThreads(list)
        }
        return value
    }
}
