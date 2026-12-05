import SwiftUI
import WebKit
import QuickLook
import SwiftMail

/// Lesevisningen, som i Spark: emnet øverst og hver e-post i samtalen som et kort.
/// Eldre e-poster er foldet sammen (avsender, dato og to linjer), den nyeste er åpen.
struct MessageDetailView: View {
    let itemID: String
    /// E-posten slik den var da den ble åpnet: brukes hvis den er ute av lista et øyeblikk
    /// (f.eks. mens innboksen oppdateres etter et varsel), så skjermen aldri står tom
    var start: MailItem? = nil
    @Binding var compose: ComposeContext?
    @Binding var path: [MailItem]
    @EnvironmentObject var mail: MailStore
    @EnvironmentObject var kalenderen: CalendarStore
    @EnvironmentObject var accounts: AccountStore
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var tasks: TaskStore
    @Environment(\.dismiss) private var dismiss

    @State private var item: MailItem?
    @State private var thread: [MailItem] = []
    @State private var messages: [String: Message] = [:]
    @State private var errors: [String: String] = [:]
    @State private var expanded: Set<String> = []
    @State private var moving: MailItem?
    @State private var addingEvent: EventDraft?
    @State private var previewURL: URL?
    @State private var composingTask: TaskComposeRequest?
    @State private var makingRule: MailItem?
    @State private var showingCalendar = false
    /// Gjøremål-arket fra knappen i søylen (Tor 3.12.2026)
    @State private var visGjoremal = false

    /// Den nyeste e-posten i samtalen (svar går til den)
    private var latest: MailItem? { thread.last ?? item }
    private var message: Message? { latest.flatMap { messages[$0.id] } }

    /// Minimerte utkast som svarer på en e-post i denne samtalen
    private var utkastISamtalen: [ComposeContext] {
        let ids = Set(thread.map(\.id))
        let mids = Set(thread.compactMap { $0.info.messageId?.description })
        return mail.minimizedDrafts.filter { d in
            if let r = d.replyItem, ids.contains(r.id) { return true }
            if let r = d.inReplyTo { return mids.contains(r.description) }
            return false
        }
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if let item {
                        Text(item.subject)
                            .font(.title2.weight(.bold))
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 4)
                            .padding(.bottom, 4)

                        if !thread.contains(where: { del in messages[del.id].map { m in Invitation.finnes(i: m) } ?? false }),
                           let suggestion = mail.suggestion(for: item.id) {
                            // Ikke når e-posten har en invitasjon – den har sitt eget kort (Tor 4.12.2026)
                            // Én boble: forslaget, «Samme dag: …», og uka bak «Vis uka» (Tor 3.12.2026)
                            SuggestionBanner(suggestion: suggestion,
                                             altIKalenderen: suggestion.iKalenderen ?? kalenderen.samme(som: suggestion)?.title,
                                             sammeDag: sammeDag(suggestion),
                                             uke: AnyView(InvitationWeek(event: ProposedEvent(title: suggestion.title, start: suggestion.start,
                                                                                            end: suggestion.end, allDay: suggestion.allDay)) {
                                                 addingEvent = suggestion.draft(from: item.id, subject: item.subject, sender: item.senderName)
                                                 return nil
                                             })) {
                                addingEvent = suggestion.draft(from: item.id, subject: item.subject, sender: item.senderName)
                            } onDismiss: {
                                mail.dismissSuggestion(item.id)
                            }
                        }
                        // Gjøremålet ligger bak knappen i søylen (Tor 3.12.2026)

                        ForEach(thread) { mailItem in
                            MessageCard(item: mailItem,
                                        message: messages[mailItem.id],
                                        error: errors[mailItem.id],
                                        isExpanded: expanded.contains(mailItem.id),
                                        hideHistory: thread.count > 1,
                                        compose: $compose,
                                        addingEvent: $addingEvent,
                                        previewURL: $previewURL) {
                                toggle(mailItem)
                            }
                            .id(mailItem.id)
                        }
                        // Svaret ditt nederst med en gang, mens det sendes og etterpå (som Spark, Tor 2.12.2026)
                        let ids = Set(thread.compactMap { $0.info.messageId?.description })
                        ForEach(mail.outgoing(inThreadWith: ids, except: ids)) { entry in
                            OutgoingCard(entry: entry)
                                .id(entry.id.uuidString)
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                        // Minimert svar i samtalen: nederst som et utkast med «Fortsett» (Tor 4.12.2026)
                        ForEach(utkastISamtalen) { utkast in
                            UtkastKort(utkast: utkast) { compose = mail.restoreMinimized(utkast.id) }
                                .id(utkast.id.uuidString)
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
            .background(Theme.readerBackground)
            .task { await load(proxy) }
            // Nytt svar i samtalen: rull ned til det
            .onChange(of: mail.outbox.map(\.id)) { old, new in
                if let added = new.first(where: { !old.contains($0) }) {
                    withAnimation(.snappy) { proxy.scrollTo(added.uuidString, anchor: .bottom) }
                }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .quickLookPreview($previewURL)
        .sheet(isPresented: $visGjoremal) {
            if let item {
                GjoremalArk(item: item, composing: $composingTask) {
                    visGjoremal = false
                    // Hele samtalen arkiveres, som med Arkiver-knappen; gjøremålet blir gjort
                    let inInbox = thread.filter { $0.folder == "INBOX" }
                    let targets = inInbox.isEmpty ? [item] : inInbox
                    act(on: item, leaving: .archive, items: targets) {
                        for t in targets { await mail.archive(t) }
                    }
                }
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
            }
        }
        .sheet(item: $composingTask) { request in
            TaskComposerView(item: request.item, suggestion: request.suggestion)
        }
        .sheet(item: $makingRule) { target in
            RuleBuilderView(item: target) { leaves in
                // Regelen tar denne e-posten: rett tilbake til innboksen
                if leaves {
                    if !path.isEmpty { path = [] } else { dismiss() }
                }
            }
        }
        .sheet(isPresented: $showingCalendar) {
            // Med invitasjon: måneden med møtet, og forslaget i tydelig farge (Tor 1.12.2026)
            let invitation = threadInvitation
            CalendarSheet(focus: invitation?.start,
                          proposal: invitation.flatMap { $0.isCancelled ? nil : $0.proposal })
        }
        .sheet(item: $addingEvent) { draft in
            EventEditorView(draft: draft)
        }
        .sheet(item: $moving) { target in
            FolderPicker(accountID: target.accountID) { folder in
                act(on: target, leaving: .move) { await mail.move(target, to: folder) }
            }
        }
        .onReceive(mail.$items) { items in
            if let fresh = items.first(where: { $0.id == itemID }) { item = fresh }
        }
    }

    // MARK: Lasting

    private func load(_ proxy: ScrollViewProxy) async {
        guard item == nil, let current = mail.item(itemID) ?? start else { return }
        item = current
        thread = mail.thread(for: current)
        let newest = thread.last ?? current
        expanded = [newest.id, current.id]
        await loadMessage(current)
        if newest.id != current.id { await loadMessage(newest) }
        if thread.count > 1 { proxy.scrollTo(newest.id, anchor: .top) }
        // De andre e-postene i samtalen hentes også (fra telefonen hvis de er lagret), så de
        // sammenfoldede kortene kan si hva de er (Tor 2.12.2026)
        for t in thread where messages[t.id] == nil { await loadMessage(t) }

        if settings.markReadOnOpen {
            for t in thread where !t.isSeen && t.folder == "INBOX" { await mail.markSeen(t) }
        }
        // Egne svar ligger i Sendt – hent den i bakgrunnen og bygg samtalen på nytt
        await mail.preloadSentIfNeeded()
        let fuller = mail.thread(for: current)
        if fuller.count != thread.count {
            withAnimation(.snappy) { thread = fuller }
            if let last = fuller.last, last.id != newest.id {
                expanded.insert(last.id)
                await loadMessage(last)
            }
        }
    }

    private func loadMessage(_ target: MailItem) async {
        guard messages[target.id] == nil else { return }
        do {
            let loaded = try await mail.message(for: target)
            messages[target.id] = loaded
            await mail.scanIfNeeded(target, loaded)
        } catch {
            errors[target.id] = MailStore.describe(error)
        }
    }

    private func toggle(_ target: MailItem) {
        guard thread.count > 1 else { return }
        withAnimation(.snappy) {
            if expanded.contains(target.id) { expanded.remove(target.id) } else { expanded.insert(target.id) }
        }
        Task { await loadMessage(target) }
    }

    /// Arkiver/slett/flytt, og gå så til neste e-post eller tilbake til lista (som valgt i innstillingene)
    /// Går tilbake (eller til neste) med en gang, og gjør jobben mot serveren etterpå (Tor 30.11.2026).
    /// E-posten forsvinner fra lista med en gang; uten nett legges handlingen i køen.
    private func act(on item: MailItem, leaving kind: SwipeAction? = nil, items: [MailItem]? = nil,
                     _ action: @escaping () async -> Void) {
        let next = settings.afterAction == .next ? mail.neighbor(after: item) : nil
        if let next {
            path = [next]
            Task { await action() }
            return
        } else if !path.isEmpty {
            // Tom sti = tilbake til lista (og tom høyreside i delt visning)
            path = []
        } else {
            dismiss()
        }
        guard let kind else {
            Task { await action() }
            return
        }
        // Raden glir ut i lista (som et sveip) før den forsvinner, så du ser hvor e-posten ble av
        let ids = (items ?? [item]).map(\.id)
        for id in ids { mail.leaving[id] = kind }
        Task {
            try? await Task.sleep(for: .seconds(MailStore.leaveDelay + MailStore.leaveDuration))
            await action()
            for id in ids { mail.leaving[id] = nil }
        }
    }

    /// Invitasjonen i samtalen som er åpen (til kalenderknappen)
    private var threadInvitation: Invitation? {
        guard let shown = mail.shownInvitation,
              shown.itemID == item?.id || thread.contains(where: { $0.id == shown.itemID }) else { return nil }
        return shown.invitation
    }


    /// Arkiver (eller «Til innboks» for arkivert e-post) – øverst i søylen, rett under tilbake-pila (Tor 1.12.2026)
    @ViewBuilder
    private func archiveButton(_ item: MailItem) -> some View {
        if MailStore.isArchived(item) {
            // Arkivert: ta den ut av arkivet og tilbake til innboksen (Tor 30.11.2026)
            Button {
                act(on: item) { await mail.moveToInbox(item) }
            } label: {
                Label("Til innboks", systemImage: "tray.and.arrow.up")
            }
        } else {
            Button {
                // Hele samtalen arkiveres (som Spark), ikke bare e-posten du åpnet
                let inInbox = thread.filter { $0.folder == "INBOX" }
                let targets = inInbox.isEmpty ? [item] : inInbox
                act(on: item, leaving: .archive, items: targets) {
                    for t in targets { await mail.archive(t) }
                }
            } label: { Label("Arkiver", systemImage: "archivebox") }
        }
    }

    // MARK: Verktøylinje

    /// Det som ellers står i kalenderen den dagen, på én linje
    private func sammeDag(_ s: EventSuggestion) -> String? {
        let andre = kalenderen.events(on: s.start).filter { kalenderen.isOwn($0.calendarKey) && $0.title != s.title }
        guard !andre.isEmpty else { return nil }
        return andre.prefix(3).map(\.title).joined(separator: " · ")
    }

    /// Tilbake øverst (gir systemet) med Arkiver rett under; svar, videresend og «…» nederst, der tommelen er.
    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            if let item { archiveButton(item) }
        }
        // Minimerte utkast: trykk for å åpne igjen med en gang (Tor 30.11.2026)
        // Utkast i denne samtalen står nederst i samtalen i stedet (UtkastKort)
        let andreUtkast = mail.minimizedDrafts.filter { d in !utkastISamtalen.contains { $0.id == d.id } }
        if !andreUtkast.isEmpty {
            ToolbarItemGroup(placement: .topBarTrailing) {
                ForEach(andreUtkast) { draft in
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
        // Gjøremålet til e-posten (eller Claudes forslag): knapp i søylen, oransje med poengene (Tor 3.12.2026)
        ToolbarItem(placement: .topBarTrailing) {
            if let item, tasks.task(for: item) != nil || tasks.suggestion(for: item) != nil {
                let t = tasks.task(for: item)
                Button { visGjoremal = true } label: {
                    Label(t.map { $0.isOpen ? "Gjøremål +\($0.pts ?? 10)" : "Gjøremål (gjort)" } ?? "Forslag til gjøremål",
                          systemImage: t?.done == true ? "checklist.checked" : "checklist")
                }
                .tint(t?.isOpen == true ? .orange : Theme.accent)
                .accessibilityLabel(t.map { $0.isOpen ? "Gjøremål: \($0.t), \($0.pts ?? 10) poeng" : "Gjøremålet er gjort" } ?? "Forslag til gjøremål")
            }
        }
        // Lag regel fra denne e-posten (som «Filtrer meldinger som dette» i Gmail), Claude foreslår mønster
        ToolbarItem(placement: .topBarTrailing) {
            if let item {
                Button { makingRule = item } label: {
                    Label("Lag regel", systemImage: "line.3.horizontal.decrease.circle.fill")
                }
            }
        }
        // Åpne kalenderen herfra (Tor 1.12.2026)
        ToolbarItem(placement: .topBarTrailing) {
            Button { showingCalendar = true } label: {
                Label("Kalender", systemImage: "calendar")
            }
        }
        ToolbarItemGroup(placement: .bottomBar) {
            if let item, let target = latest {
                ReplyButton(item: target, message: message, compose: $compose) {
                    Image(systemName: "arrowshape.turn.up.left")
                }

                // Videresend som egen knapp ved siden av Svar (Tor 30.11.2026)
                Button { compose = .forward(target, message) } label: {
                    Label("Videresend", systemImage: "arrow.right")
                }

                Menu {
                    if !target.andreMottakere.isEmpty {   // bare når andre også fikk den (Tor 2.12.2026)
                        Section {
                            Button { compose = .reply(target, message, all: true) } label: {
                                Label("Svar alle", systemImage: "arrowshape.turn.up.left.2")
                            }
                        }
                    }
                    Section {
                        Button {
                            Task { await mail.toggleFlag(item) }
                        } label: {
                            Label(item.isFlagged ? "Løsne" : "Fest", systemImage: item.isFlagged ? "pin.slash" : "pin")
                        }
                        Button {
                            Task { await mail.toggleSeen(item) }
                        } label: {
                            Label(item.isSeen ? "Merk som ulest" : "Merk som lest",
                                  systemImage: item.isSeen ? "envelope.badge" : "envelope.open")
                        }
                        Menu {
                            SnoozeMenuItems(item: item) { if !path.isEmpty { path.removeLast() } }
                        } label: {
                            Label("Utsett", systemImage: "clock")
                        }
                        Button { composingTask = TaskComposeRequest(item: item, suggestion: tasks.suggestion(for: item)) } label: {
                            Label("Lag gjøremål", systemImage: "checklist")
                        }
                    }
                    Section {
                        // Skriv ut, eller lagre som PDF fra utskriftsvinduet (Del → Arkiver i Filer) (Tor 2.12.2026)
                        Button {
                            let c = UIPrintInteractionController.shared
                            let info = UIPrintInfo.printInfo()
                            info.jobName = item.subject
                            info.outputType = .general
                            c.printInfo = info
                            c.printFormatter = UIMarkupTextPrintFormatter(markupText: Utskrift.html(item, message))
                            c.present(animated: true)
                        } label: { Label("Skriv ut / lagre som PDF", systemImage: "printer") }
                    }
                    Section {
                        Button { moving = item } label: { Label("Flytt til mappe", systemImage: "folder") }
                        Button(role: .destructive) {
                            act(on: item, leaving: .trash) { await mail.trash(item) }
                        } label: { Label("Slett", systemImage: "trash") }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                }
                .accessibilityLabel("Flere valg")
            }
        }
    }
}

// MARK: - Ett kort i samtalen

private struct MessageCard: View {
    let item: MailItem
    let message: Message?
    let error: String?
    let isExpanded: Bool
    /// I en samtale skjules sitert tekst fra tidligere e-poster («Vis historikk»), som i Spark
    let hideHistory: Bool
    @Binding var compose: ComposeContext?
    @Binding var addingEvent: EventDraft?
    @Binding var previewURL: URL?
    let onToggle: () -> Void

    @EnvironmentObject var accounts: AccountStore
    @EnvironmentObject var calendar: CalendarStore
    @EnvironmentObject var mail: MailStore
    @EnvironmentObject var settings: SettingsStore
    @Environment(\.colorScheme) private var scheme
    @State private var showDetails = false
    @State private var showHistory = false
    /// Avmeldingslenke trykket i e-posten: spør først og vis hvordan det gikk (Tor 3.12.2026)
    @State private var avmeldLenke: URL?
    @State private var showRelated = false
    @State private var webHeight: CGFloat = 120
    @State private var heightRestored = false
    @State private var editingName: EmailAddress?
    @State private var namesVersion = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .contentShape(Rectangle())
                .onTapGesture(perform: onToggle)  // overskriften har egne knapper inni, så den kan ikke være én Button
                .accessibilityAddTraits(.isButton)
                .accessibilityAction(named: isExpanded ? "Lukk" : "Åpne", onToggle)
            if isExpanded {
                if showDetails { details }
                expandedBody
            }
        }
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .id(namesVersion)   // tegnes på nytt når du gir en adresse nytt navn
        .onReceive(NotificationCenter.default.publisher(for: .brevNavnEndret)) { _ in namesVersion += 1 }
    }

    // MARK: Topp: avsender, dato, «Til:» i blått (som Spark)

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            Avatar(name: item.senderName, key: item.senderAddress, size: 38)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(item.senderName)
                        .font(.headline)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if let acc = accounts.account(item.accountID), accounts.accounts.count > 1 {
                        Circle().fill(acc.color).frame(width: 7, height: 7)
                            .accessibilityLabel(acc.label)
                    }
                    Text(isExpanded ? DateText.long.string(from: item.date) : DateText.list(item.date))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if isExpanded {
                    HStack(spacing: 8) {
                        Button {
                            withAnimation(.snappy) { showDetails.toggle() }
                        } label: {
                            Text(recipientsLine)
                                .font(.subheadline)
                                .foregroundStyle(Theme.accent)
                                .lineLimit(1)
                        }
                        .buttonStyle(.plain)
                        Spacer(minLength: 4)
                        Menu {
                            Button { compose = .reply(item, message, all: false) } label: {
                                Label("Svar", systemImage: "arrowshape.turn.up.left")
                            }
                            if !item.andreMottakere.isEmpty {
                                Button { compose = .reply(item, message, all: true) } label: {
                                    Label("Svar alle", systemImage: "arrowshape.turn.up.left.2")
                                }
                            }
                            Button { compose = .forward(item, message) } label: {
                                Label("Videresend", systemImage: "arrow.right")
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                                .foregroundStyle(.secondary)
                                .frame(width: 44, height: 28)
                        }
                        .accessibilityLabel("Valg for denne e-posten")
                    }
                } else {
                    HStack(alignment: .top, spacing: 4) {
                        // Sammenfoldet: si rett ut hva e-posten er – ditt svar på invitasjonen, en videresending,
                        // eller begynnelsen av teksten (Tor 2.12.2026)
                        collapsedSummary
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                        if !item.vedleggNavn.isEmpty {
                            // Tydelig, ikke en liten grå binders (Tor 5.12.2026)
                            Label("\(item.vedleggNavn.count)", systemImage: "paperclip")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Theme.accent)
                                .accessibilityLabel("\(item.vedleggNavn.count) vedlegg")
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 14)
        .padding(.bottom, isExpanded ? 6 : 14)
    }

    private var isFromMe: Bool {
        let mine = Set(accounts.accounts.map { $0.email.lowercased() })
        return mine.contains(item.senderAddress.lowercased())
    }

    private var firstRecipient: String {
        guard let first = (MailItem.all(item.info.toAddresses) + MailItem.all(item.info.ccAddresses)).first else { return "" }
        return NameBook.display(first)
    }

    @ViewBuilder
    private var collapsedSummary: some View {
        let subject = item.subject.trimmingCharacters(in: .whitespaces)
        let lower = subject.lowercased()
        let rsvp: (String, String, Color)? = {
            if ["godtatt:", "accepted:", "akseptert:"].contains(where: lower.hasPrefix) { return ("Svar på invitasjonen: Ja", "checkmark.circle.fill", .green) }
            if ["avslått:", "declined:", "avslo:"].contains(where: lower.hasPrefix) { return ("Svar på invitasjonen: Nei", "xmark.circle.fill", .red) }
            if ["kanskje:", "tentative:", "foreløpig godtatt:", "tentatively accepted:"].contains(where: lower.hasPrefix) {
                return ("Svar på invitasjonen: Kanskje", "questionmark.circle.fill", .orange)
            }
            if ["oppdatert invitasjon", "updated invitation"].contains(where: lower.hasPrefix) { return ("Invitasjonen er endret", "calendar.badge.exclamationmark", .orange) }
            if ["invitasjon:", "invitation:"].contains(where: lower.hasPrefix) { return ("Invitasjon", "calendar", Theme.accent) }
            return nil
        }()
        let who = isFromMe ? "Du" : item.senderName
        let text = message.map(MailStore.preview(of:)) ?? item.preview ?? ""
        if let rsvp {
            Label {
                Text(isFromMe ? "Ditt " + rsvp.0.prefix(1).lowercased() + rsvp.0.dropFirst() : "\(who): " + rsvp.0.lowercased())
            } icon: {
                Image(systemName: rsvp.1).foregroundStyle(rsvp.2)
            }
        } else if MailStore.isForward(subject) {
            Label(isFromMe ? "Du videresendte til \(firstRecipient)" : "Videresendt", systemImage: "arrow.right")
        } else if isFromMe, !firstRecipient.isEmpty {
            Text("Du til \(firstRecipient): ").fontWeight(.medium) + Text(text)
        } else {
            Text(text.isEmpty ? " " : text)
        }
    }

    private var recipientsLine: String {
        let to = MailItem.all(item.info.toAddresses) + MailItem.all(item.info.ccAddresses)
        guard let first = to.first else { return "Til: (ingen)" }
        let name = NameBook.display(first)
        return to.count > 1 ? "Til: \(name) +\(to.count - 1)" : "Til: \(name)"
    }

    /// Hver person er en knapp: trykk for å se hvor navnet kommer fra og gi adressen ditt eget navn (Tor 1.12.2026)
    private var details: some View {
        VStack(alignment: .leading, spacing: 2) {
            // Navnene som bobler, som i skrivevinduet – adressen ligger bak trykk og langt trykk (Tor 4.12.2026)
            if let from = item.sender { personRow("Fra", [from]) }
            let til = MailItem.all(item.info.toAddresses)
            if !til.isEmpty { personRow("Til", til) }
            let kopi = MailItem.all(item.info.ccAddresses)
            if !kopi.isEmpty { personRow("Kopi", kopi) }
            if let acc = accounts.account(item.accountID) {
                Text("Konto: \(acc.label)").frame(minHeight: 28)
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 14)
        .padding(.bottom, 6)
        .sheet(item: $editingName) { a in
            // Endre navn og velg hvor det synkes (Tor 5.12.2026)
            EndreNavnArk(adresse: a.address, navnNå: NameBook.headerName(a))
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
    }

    private func personRow(_ label: String, _ adresser: [EmailAddress]) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("\(label):")
            MottakerLayout {
                ForEach(Array(adresser.enumerated()), id: \.offset) { _, a in personBoble(a) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 3)
    }

    private func personBoble(_ a: EmailAddress) -> some View {
        Button { editingName = a } label: {
            Text(NameBook.display(a))
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(Theme.accent)
                .padding(.horizontal, 9)
                .padding(.vertical, 3)
                .background(Theme.accent.opacity(0.15), in: Capsule())
                .frame(minHeight: 28)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(NameBook.display(a))
        .accessibilityHint("Viser adressen og hvor navnet kommer fra. Hold for å kopiere adressen eller legge personen i Kontakter.")
        // Langt trykk: kopier adressen, ny e-post, legg til i Kontakter (Tor 2.12.2026, som på Mac)
        .contextMenu {
            PersonMeny(adresse: a) { adresse in
                var c = ComposeContext.new(accountID: item.accountID)
                c.to = adresse
                compose = c
            }
        }
    }

    // MARK: Innhold

    @ViewBuilder
    private var expandedBody: some View {
        if let message {
            VStack(alignment: .leading, spacing: 10) {
                UnsubscribeStatusRow(item: item)
                // Navnet stemmer ikke med signaturen (Tor 5.12.2026)
                SignaturVarsel(item: item) { message.textBody ?? message.htmlBody.map(HTMLText.plain) ?? "" }
                    .padding(.horizontal, 14)
                // Vises også før Fiken-adressen er lagt inn; «Send til Fiken» spør da om den (Tor 2.12.2026)
                if Fiken.sentDate(item) != nil || Fiken.looksLikeInvoice(item) {
                    FikenCard(item: item, files: attachments(message))
                        .padding(.horizontal, 14)
                }
                if let invitation {
                    InvitationCard(invitation: invitation, onRespond: { response in
                        try await InvitationReply.send(invitation, response: response, item: item, accounts: accounts)
                        // Ja/Kanskje legger møtet i kalenderen med en gang, Nei tar det bort igjen
                        do {
                            switch try await calendar.applyInvitation(invitation, response: response, sourceItemID: item.id,
                                                                  accountID: item.accountID,
                                                                  attendee: InvitationReply.attendee(for: invitation, item: item, accounts: accounts)) {
                            case .added(let name): return "Lagt i kalenderen «\(name)»."
                            case .alreadyThere(let name): return "Står allerede i kalenderen «\(name)»."
                            case .removed(let name): return "Tatt ut av kalenderen «\(name)»."
                            case .nothing: return nil
                            }
                        } catch {
                            return "Svaret er sendt, men møtet kom ikke i kalenderen: " + MailStore.describe(error)
                        }
                    })
                    .padding(.horizontal, 14)
                    .onAppear { mail.shownInvitation = (item.id, invitation) }

                    // Uka møtet er i, fra kalenderen din, så du ser om du er ledig (Tor 1.12.2026)
                    if !invitation.isCancelled {
                        InvitationWeek(invitation: invitation) {
                            // Liten «Legg til» ved uka: legger møtet rett inn, uten skjema (Tor 2.12.2026)
                            do {
                                switch try await calendar.applyInvitation(invitation, response: .accepted, sourceItemID: item.id,
                                                                      accountID: item.accountID,
                                                                      attendee: InvitationReply.attendee(for: invitation, item: item, accounts: accounts)) {
                                case .added(let name): return "Lagt i «\(name)»"
                                case .alreadyThere(let name): return "Står alt i «\(name)»"
                                default: return nil
                                }
                            } catch {
                                return "Kom ikke i kalenderen: " + MailStore.describe(error)
                            }
                        }
                            .padding(.horizontal, 14)
                    }
                }

                // Invitasjon: selve meldingen bak en knapp, som Spark (Tor 1.12.2026)
                // Står teksten i e-posten allerede i invitasjonskortet, trengs ikke knappen (Tor 2.12.2026)
                if let invitation, Self.hasText(message), !Self.textIsInInvitation(message, invitation) {
                    Button {
                        withAnimation(.snappy) { showRelated.toggle() }
                    } label: {
                        Label(showRelated ? "Skjul tilhørende melding" : "Åpne tilhørende melding",
                              systemImage: showRelated ? "envelope.open" : "envelope")
                            .font(.subheadline.weight(.medium))
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .padding(.horizontal, 12)
                            .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.accent)
                    .padding(.horizontal, 14)
                }

                if invitation != nil && !showRelated {
                    EmptyView()
                } else if let html = message.htmlBody {
                    // Lagret versjon med bildene inni brukes når den finnes (ser riktig ut uten dekning)
                    HTMLView(html: Self.inlineImages(BodyDisk.inlinedHTML(item.id) ?? html, message), dark: scheme == .dark,
                             hideHistory: hideHistory && !showHistory, cacheKey: item.id,
                             onLink: { url in
                                 // Avmeldingslenker gjøres i bakgrunnen i stedet for i Safari (Tor 1.12.2026)
                                 guard Unsubscriber.isUnsubscribe(url, info: message.header) else { return false }
                                 // Spør først og vis hvordan det gikk, ellers skjer det usynlig (Tor 3.12.2026)
                                 avmeldLenke = url
                                 return true
                             },
                             height: $webHeight)
                        .frame(height: webHeight)
                        .modifier(AvmeldDialog(item: item, header: message.header, lenke: $avmeldLenke))
                        .onAppear {
                            if !heightRestored, let h = HTMLHeightCache.get(item.id) { webHeight = h }
                            heightRestored = true
                        }
                } else {
                    let parts = Self.splitQuote(message.textBody ?? "")
                    Text(RenTekst.lenket(hideHistory && !showHistory ? parts.main : (message.textBody ?? "")))
                        .environment(\.openURL, OpenURLAction { url in
                            guard Nettleser.skalApnesIBrev(url) else { return .systemAction }
                            NettleserIOS.apne(url)
                            return .handled
                        })
                        .font(.body)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14)
                        .padding(.top, 4)
                }

                if hideHistory && !showHistory && hasHistory(message) && (invitation == nil || showRelated) {
                    Button("Vis historikk") { withAnimation(.snappy) { showHistory = true } }
                        .font(.subheadline)
                        .padding(.horizontal, 14)
                }

                let files = attachments(message)
                if !files.isEmpty {
                    VStack(spacing: 8) {
                        ForEach(Array(files.enumerated()), id: \.offset) { _, part in
                            AttachmentRow(part: part) { open(part) }
                        }
                    }
                    .padding(.horizontal, 12)
                }

                HStack(spacing: 4) {
                    Spacer()
                    ReplyButton(item: item, message: message, compose: $compose) {
                        Image(systemName: "arrowshape.turn.up.left").frame(width: 44, height: 44)
                    }
                    Button { compose = .forward(item, message) } label: {
                        Image(systemName: "arrow.right").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Videresend")
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
            }
            .padding(.bottom, 6)
        } else if let error {
            Label(error, systemImage: "exclamationmark.triangle")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(14)
        } else {
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(24)
        }
    }

    /// Har meldingen tekst (ikke bare tomme linjer, som mange Outlook-invitasjoner)?
    /// E-posten sier ikke mer enn beskrivelsen som alt vises i invitasjonskortet
    static func textIsInInvitation(_ message: Message, _ invitation: Invitation) -> Bool {
        func norm(_ s: String) -> String {
            s.lowercased().components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
        }
        let notes = norm(invitation.notes ?? "")
        guard notes.count >= 3 else { return false }
        let body = norm(message.textBody ?? message.htmlBody.map(HTMLText.plain) ?? "")
        return body.contains(notes)
    }

    static func hasText(_ message: Message) -> Bool {
        if let text = message.textBody, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return true }
        guard let html = message.htmlBody else { return false }
        let stripped = html
            .replacingOccurrences(of: "<style[^>]*>[\\s\\S]*?</style>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "&nbsp;", with: " ")
        return !stripped.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var invitation: Invitation? {
        guard let message else { return nil }
        let part = message.attachments.first { Self.isCalendar($0) }
        guard let data = part?.decodedData(), let text = String(data: data, encoding: .utf8) else { return nil }
        return Invitation.parse(text)
    }

    /// Kalenderfiler vises som invitasjonskortet, ikke som vedlegg
    private func attachments(_ message: Message) -> [MessagePart] {
        message.attachments.filter { !Self.isCalendar($0) || invitation == nil }
    }

    private static func isCalendar(_ part: MessagePart) -> Bool {
        part.contentType.lowercased().hasPrefix("text/calendar") || part.suggestedFilename.lowercased().hasSuffix(".ics")
    }

    private func hasHistory(_ message: Message) -> Bool {
        if let html = message.htmlBody { return Historikk.finnes(i: html) }
        return Self.splitQuote(message.textBody ?? "").hasQuote
    }

    /// Lagrer vedlegget midlertidig og åpner det i forhåndsvisning (der det også kan deles/lagres).
    private func open(_ part: MessagePart) {
        guard let data = part.decodedData() else { return }
        BodyDisk.keep(item.id)   // åpnet vedlegg: behold e-posten med vedlegg på telefonen i ett år
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(part.suggestedFilename)
        if (try? data.write(to: url, options: .atomic)) != nil { previewURL = url }
    }

    /// Bilder som ligger i selve e-posten (cid:) gjøres om til data-adresser så de vises
    static func inlineImages(_ html: String, _ message: Message) -> String {
        guard html.contains("cid:") else { return html }
        var out = html
        for part in message.cids {
            guard let rawID = part.contentId, let data = part.decodedData() else { continue }
            let id = rawID.trimmingCharacters(in: CharacterSet(charactersIn: "<> "))
            let type = part.contentType.split(separator: ";").first.map(String.init) ?? "image/png"
            out = out.replacingOccurrences(of: "cid:" + id, with: "data:\(type);base64," + data.base64EncodedString())
        }
        return out
    }

    /// Deler ren tekst i det nye og den siterte historikken («> …», «Den … skrev:», «On … wrote:»)
    static func splitQuote(_ text: String) -> (main: String, hasQuote: Bool) {
        let lines = text.components(separatedBy: .newlines)
        let markers = ["-----original message-----", "-----opprinnelig melding-----", "________________________________"]
        for (i, line) in lines.enumerated() {
            let t = line.trimmingCharacters(in: .whitespaces)
            let lower = t.lowercased()
            let wrote = (lower.hasPrefix("on ") && lower.hasSuffix("wrote:"))
                || (lower.hasPrefix("den ") && lower.hasSuffix("skrev:"))
                || (lower.hasSuffix(" skrev:") && t.count < 200)
            if wrote || t.hasPrefix(">") || markers.contains(lower) || (lower.hasPrefix("fra:") && i > 0 && lines[i - 1].trimmingCharacters(in: .whitespaces).isEmpty) {
                let main = lines[..<i].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                return main.isEmpty ? (text, false) : (main, true)
            }
        }
        return (text, false)
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

// MARK: - Møteinvitasjon

private struct InvitationCard: View {
    let invitation: Invitation
    /// Sender svaret og legger møtet i kalenderen; gir tilbake en melding om hva som skjedde med kalenderen
    let onRespond: (Invitation.Response) async throws -> String?
    @State private var calendarNote: String?
    @State private var showAllGuests = false
    @EnvironmentObject var calendar: CalendarStore
    @State private var showAllNotes = false

    @State private var response: Invitation.Response?
    @State private var sending: Invitation.Response?
    @State private var error: String?

    private static let day: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "nb_NO"); f.dateFormat = "EEEE d. MMMM"; return f
    }()
    private static let time: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "nb_NO"); f.dateFormat = "HH:mm"; return f
    }()

    /// Dag (og år hvis det ikke er i år) og klokkeslett. Året manglet før, så et møte neste år så ut som i år.
    private var pastText: String {
        let days = CalendarMath.cal.dateComponents([.day], from: CalendarMath.cal.startOfDay(for: invitation.end),
                                                   to: CalendarMath.cal.startOfDay(for: Date())).day ?? 0
        switch days {
        case ..<1: return "Møtet har vært (i dag)"
        case 1: return "Møtet var i går"
        default: return "Møtet var for \(days) dager siden"
        }
    }

    private var when: String {
        // Året står alltid med, så du ser om møtet er i år, i fjor eller neste år (Tor 2.12.2026)
        let day = Self.day.string(from: invitation.start).capitalizedFirst
            + " \(CalendarMath.cal.component(.year, from: invitation.start))"
        if invitation.allDay {
            let last = max(invitation.start, invitation.end.addingTimeInterval(-1))
            if CalendarMath.cal.isDate(last, inSameDayAs: invitation.start) { return day + " · hele dagen" }
            return day + " – " + Self.day.string(from: last) + " · hele dagen"
        }
        return "\(day) · \(Self.time.string(from: invitation.start))–\(Self.time.string(from: invitation.end))"
    }

    private func color(_ choice: Invitation.Response) -> Color {
        switch choice {
        case .accepted: return .green
        case .tentative: return .orange
        case .declined: return .red
        }
    }

    private func respond(_ choice: Invitation.Response) {
        guard choice != response else { return }
        sending = choice
        error = nil
        Task {
            do {
                let note = try await onRespond(choice)
                withAnimation(.snappy) {
                    calendarNote = note
                    response = choice
                }
            } catch {
                self.error = "Svaret ble ikke sendt: " + MailStore.describe(error)
            }
            sending = nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Som Spark: datoflis, tid, sted, arrangør og deltakere (Tor 1.12.2026)
            HStack(alignment: .top, spacing: 14) {
                InvitationDateTile(date: invitation.start, cancelled: invitation.isCancelled)
                VStack(alignment: .leading, spacing: 4) {
                    Text(invitation.isCancelled ? "Avlyst: \(invitation.title)" : invitation.title)
                        .font(.headline)
                        .strikethrough(invitation.isCancelled)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(when).font(.subheadline.weight(.medium))
                    if invitation.end < Date() && !invitation.isCancelled {
                        // Møtet har vært: si det tydelig
                        Label(pastText, systemImage: "clock.arrow.circlepath")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.orange)
                    }
                    if let location = invitation.location {
                        Label(location, systemImage: "mappin.and.ellipse")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    if let organizer = invitation.organizer {
                        Label("Fra \(organizer)", systemImage: "person")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !invitation.attendeeNames.isEmpty {
                // Deltakerne er skjult bak én linje til du trykker (Tor 2.12.2026)
                let names = invitation.attendeeNames
                Button {
                    withAnimation(.snappy) { showAllGuests.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Label(names.count == 1 ? "1 deltaker" : "\(names.count) deltakere", systemImage: "person.2")
                        Image(systemName: showAllGuests ? "chevron.up" : "chevron.down").font(.caption)
                        Spacer(minLength: 0)
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(minHeight: 32)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(showAllGuests ? "Skjul deltakerne" : "Vis \(names.count) deltakere")
                if showAllGuests {
                    Text(names.joined(separator: ", "))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, 30)
                }
            }
            if let notes = invitation.notes?.trimmingCharacters(in: .whitespacesAndNewlines), !notes.isEmpty {
                Text(notes)
                    .font(.subheadline)
                    .lineLimit(showAllNotes ? nil : 4)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if notes.count > 180 {
                    Button(showAllNotes ? "Vis mindre" : "Vis mer") {
                        withAnimation(.snappy) { showAllNotes.toggle() }
                    }
                    .font(.subheadline)
                }
            }
            if invitation.canReply {
                // Svar arrangøren (som Mail/Spark): Ja / Kanskje / Nei
                HStack(spacing: 8) {
                    ForEach(Invitation.Response.allCases, id: \.self) { choice in
                        Button {
                            respond(choice)
                        } label: {
                            ZStack {
                                Text(choice.title)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.75)
                                    .opacity(sending == choice ? 0 : 1)
                                if sending == choice { ProgressView() }
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                        .tint(response == choice ? color(choice) : .secondary)
                        .overlay {
                            if response == choice {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .stroke(color(choice), lineWidth: 2)
                            }
                        }
                        .disabled(sending != nil)
                        .accessibilityLabel("Svar \(choice.title)")
                        .accessibilityAddTraits(response == choice ? .isSelected : [])
                    }
                }
                if let response {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("Du har svart \(response.title.lowercased()). Arrangøren har fått beskjed.",
                              systemImage: "checkmark.circle.fill")
                        if let calendarNote {
                            Label(calendarNote, systemImage: response == .declined ? "calendar.badge.minus" : "calendar.badge.checkmark")
                        }
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(color(response))
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(color(response).opacity(0.15), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }
        }
        .onAppear { response = invitation.savedResponse }
        .sensoryFeedback(.success, trigger: response)
        .padding(12)
        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

// MARK: - Vedlegg

private struct AttachmentRow: View {
    let part: MessagePart
    let onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.title3)
                    .foregroundStyle(color)
                    .frame(width: 44, height: 44)
                    .background(color.opacity(0.15), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(part.suggestedFilename)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    if let size = part.size, size > 0 {
                        Text(ByteCountFormatter.string(fromByteCount: Int64(Double(size) * (part.encoding?.lowercased() == "base64" ? 0.75 : 1)),
                                                       countStyle: .file))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(10)
            .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Vedlegg: \(part.suggestedFilename)")
    }

    private var ext: String { (part.suggestedFilename as NSString).pathExtension.lowercased() }

    private var symbol: String {
        switch ext {
        case "pdf": return "doc.richtext.fill"
        case "doc", "docx", "odt", "rtf", "pages": return "doc.text.fill"
        case "xls", "xlsx", "csv", "numbers", "ods": return "tablecells.fill"
        case "ppt", "pptx", "key": return "rectangle.on.rectangle.angled.fill"
        case "jpg", "jpeg", "png", "gif", "heic", "webp": return "photo.fill"
        case "zip", "rar", "7z": return "doc.zipper"
        case "ics": return "calendar"
        case "mp3", "m4a", "wav": return "waveform"
        case "mp4", "mov": return "film.fill"
        default: return "doc.fill"
        }
    }

    private var color: Color {
        switch ext {
        case "pdf": return .red
        case "doc", "docx", "odt", "rtf", "pages": return .blue
        case "xls", "xlsx", "csv", "numbers", "ods": return .green
        case "ppt", "pptx", "key": return .orange
        case "jpg", "jpeg", "png", "gif", "heic", "webp": return .purple
        default: return .gray
        }
    }
}

// MARK: - HTML

/// Viser HTML-e-post i full høyde inne i kortet. Lenker åpnes i Safari.
/// I mørk modus snus fargene (som Spark): hvit bakgrunn blir kortets grå og svart tekst blir lys,
/// mens bilder snus tilbake så de ser normale ut. E-poster som allerede er mørke, vises som de er.
/// Siste målte høyde per e-post, så kortet åpnes i full høyde neste gang (ingen «lavt kort» som vokser)
enum HTMLHeightCache {
    private static let key = "brev.html.hoyde"
    private static var memory: [String: Double] = UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:]

    static func get(_ id: String) -> CGFloat? { memory[id].map { CGFloat($0) } }

    static func set(_ id: String, _ h: CGFloat) {
        memory[id] = Double(h)
        if memory.count > 800 { memory = Dictionary(uniqueKeysWithValues: memory.suffix(600).map { ($0.key, $0.value) }) }
        UserDefaults.standard.set(memory, forKey: key)
    }
}

struct HTMLView: UIViewRepresentable {
    let html: String
    var dark: Bool = false
    var hideHistory: Bool = false
    /// E-postens id: høyden huskes til neste gang
    var cacheKey: String? = nil
    /// Lenker du trykker på; svarer true når appen tar seg av lenken selv (avmelding)
    var onLink: ((URL) -> Bool)? = nil
    @Binding var height: CGFloat

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    /// Kjøres i appens egen JS-verden (skript i selve e-posten er fortsatt av): sender ny høyde hver gang
    /// e-posten endrer størrelse, også når bilder lastes sent på dårlig dekning (Tor 1.12.2026).
    private static let observer = """
    (function () {
      var last = 0, queued = false;
      function send() {
        queued = false;
        var b = document.body; if (!b) return;
        var h = Math.ceil(b.getBoundingClientRect().bottom);
        if (Math.abs(h - last) > 1) { last = h; window.webkit.messageHandlers.brevHoyde.postMessage(h); }
      }
      function soon() { if (!queued) { queued = true; requestAnimationFrame(send); } }
      if (window.ResizeObserver) {
        var ro = new ResizeObserver(soon);
        ro.observe(document.documentElement);
        if (document.body) ro.observe(document.body);
      }
      document.addEventListener('load', soon, true);
      window.addEventListener('load', soon);
      soon();
    })();
    """

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(source: Self.observer, injectionTime: .atDocumentEnd,
                                              forMainFrameOnly: true, in: .defaultClient))
        controller.add(WeakScriptHandler(context.coordinator), contentWorld: .defaultClient, name: "brevHoyde")
        config.userContentController = controller
        config.dataDetectorTypes = [.link, .phoneNumber, .address, .calendarEvent]
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 320, height: 100), configuration: config)
        view.navigationDelegate = context.coordinator
        view.isOpaque = false
        view.backgroundColor = .clear
        view.scrollView.backgroundColor = .clear
        view.scrollView.isScrollEnabled = false
        view.scrollView.bounces = false
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        context.coordinator.parent = self
        let key = "\(dark)|\(hideHistory)|\(html.count)|\(html.hashValue)"
        guard context.coordinator.loaded != key else { return }
        context.coordinator.loaded = key
        view.loadHTMLString(wrap(), baseURL: nil)
    }

    /// Hvor mye fargene snus, så hvit havner på nøyaktig kortets grå (og bildene snus tilbake)
    private static var invertLevel: (p: Double, contrast: Double) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        Theme.uiCard.resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark)).getRed(&r, green: &g, blue: &b, alpha: &a)
        let p = max(0.75, min(1, 1 - Double(r + g + b) / 3))
        return (p, 1 / (2 * p - 1))
    }

    private func wrap() -> String {
        let level = Self.invertLevel
        let p = String(format: "%.3f", level.p)
        let c = String(format: "%.3f", level.contrast)
        let quotes = hideHistory ? Historikk.skjulCSS : ""
        return """
        <!doctype html><html class="\(dark ? "brev-dark" : "")"><head>
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <style>
          :root { color-scheme: light; }
          html { background: #fff; }
          body { font: -apple-system-body; margin: 6px 14px 10px; word-wrap: break-word; background: transparent; }
          img { max-width: 100% !important; height: auto !important; }
          blockquote { border-left: 3px solid #ccd; margin-left: 0; padding-left: 10px; color: #556; }
          html.brev-dark { filter: invert(\(p)) hue-rotate(180deg); }
          html.brev-dark img:not([style*="background-image"] img), html.brev-dark video, html.brev-dark picture img,
          html.brev-dark [style*="background-image"], html.brev-dark [background] {
            filter: invert(1) contrast(\(c)) hue-rotate(180deg);
          }
          \(quotes)
        </style></head><body>\(html)</body></html>
        """
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        var parent: HTMLView
        var loaded: String?
        private var zoomTimer: Task<Void, Never>?

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let number = message.body as? NSNumber, let web = message.webView else { return }
            // Ny høyde: skaler brede nyhetsbrev på nytt (bildene kan ha gjort dem bredere) og mål igjen
            zoomTimer?.cancel()
            zoomTimer = Task { @MainActor [weak self, weak web] in
                try? await Task.sleep(for: .milliseconds(60))
                guard !Task.isCancelled, let web else { return }
                web.evaluateJavaScript(Self.script, in: nil, in: .defaultClient) { result in self?.apply(result) }
            }
            _ = number
        }

        init(_ parent: HTMLView) { self.parent = parent }

        /// Etter lasting: slå av snuingen hvis e-posten selv er mørk, skaler brede nyhetsbrev ned til
        /// bredden (som Mail) og mål høyden så kortet blir akkurat høyt nok. (Kjøres i appens egen
        /// JS-verden; skript i selve e-posten er fortsatt slått av.)
        private static let script = """
        (function () {
          var d = document.documentElement, b = document.body; if (!b) return 0;
          function lum(c) {
            var m = (c || '').match(/[\\d.]+/g); if (!m || m.length < 3) return -1;
            if (m.length > 3 && +m[3] < 0.5) return -1;
            return (0.299 * m[0] + 0.587 * m[1] + 0.114 * m[2]) / 255;
          }
          if (d.classList.contains('brev-dark')) {
            var els = [b].concat(Array.prototype.slice.call(b.querySelectorAll('table,div,center')).slice(0, 8));
            for (var i = 0; i < els.length; i++) {
              var l = lum(getComputedStyle(els[i]).backgroundColor);
              if (l >= 0) { if (l < 0.35) d.classList.remove('brev-dark'); break; }
            }
          }
          b.style.zoom = 1;
          var w = window.innerWidth;
          var sw = Math.max(d.scrollWidth, b.scrollWidth);
          if (sw > w + 2) { b.style.zoom = (w / sw).toFixed(4); }
          return \(Historikk.målJS);
        })();
        """

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            webView.evaluateJavaScript(Self.script, in: nil, in: .defaultClient) { [weak self] result in
                self?.apply(result)
            }
            // Bilder som lastes sent kan gjøre e-posten høyere
            Task { @MainActor [weak self, weak webView] in
                for delay in [0.4, 0.8, 1.8] {
                    try? await Task.sleep(for: .seconds(delay))
                    webView?.evaluateJavaScript(Self.script, in: nil, in: .defaultClient) { result in
                        self?.apply(result)
                    }
                }
            }
        }

        private func apply(_ result: Result<Any, Error>) {
            guard case .success(let value) = result, let number = value as? NSNumber else { return }
            let h = max(40, CGFloat(truncating: number))
            if abs(h - parent.height) > 1 { parent.height = h }
            if let key = parent.cacheKey { HTMLHeightCache.set(key, h) }
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if action.navigationType == .linkActivated, let url = action.request.url {
                if parent.onLink?(url) != true { NettleserIOS.apne(url) }
                decisionHandler(.cancel)
            } else {
                decisionHandler(.allow)
            }
        }
    }
}


/// Datoflis som i Spark og Apples Kalender: ukedag i farget topp, måned og stort dagstall, året under når det ikke er i år
struct InvitationDateTile: View {
    let date: Date
    var cancelled = false

    private static func format(_ f: String) -> DateFormatter {
        let d = DateFormatter(); d.locale = Locale(identifier: "nb_NO"); d.dateFormat = f; return d
    }
    private static let weekday = format("EEE")
    private static let month = format("MMMM")

    var body: some View {
        let color = cancelled ? Color.red : Theme.accent
        let otherYear = !CalendarMath.cal.isDate(date, equalTo: Date(), toGranularity: .year)
        let showYear = true   // året står alltid (Tor 2.12.2026); rødt når det ikke er i år
        VStack(spacing: 0) {
            Text(Self.weekday.string(from: date).replacingOccurrences(of: ".", with: "").uppercased())
                .font(.caption2.weight(.bold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 3)
                .background(color)
            Text(Self.month.string(from: date))
                .font(.caption.weight(.semibold))
                .padding(.top, 3)
            Text("\(CalendarMath.day(date))")
                .font(.title.weight(.bold))
                .monospacedDigit()
            if showYear {
                Text(String(CalendarMath.cal.component(.year, from: date)))
                    .font(.caption.weight(.bold))
                    .foregroundStyle(otherYear ? Color.red : Color.secondary)
                    .padding(.bottom, 3)
            }
        }
        .frame(width: 72)
        .background(Color(.secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color(.separator).opacity(0.6), lineWidth: 0.5)
        }
        .accessibilityElement(children: .combine)
    }
}


/// «Dette ser ut som en faktura · Send til Fiken» øverst i e-posten (Tor 1.12.2026)
struct FikenCard: View {
    let item: MailItem
    let files: [MessagePart]
    @EnvironmentObject var mail: MailStore
    @EnvironmentObject var settings: SettingsStore
    @State private var sending = false
    /// Svar rett i kortet, der du trykket (Tor 4.12.2026: ingen respons på «Send til Fiken»)
    @State private var feil: String?
    @State private var spørAdresse = false
    @State private var adresse = ""

    private static let time: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "nb_NO"); f.dateFormat = "d. MMM 'kl.' HH:mm"; return f
    }()

    var body: some View {
        let _ = mail.fikenSent
        Group {
            innhold
        }
    }

    @ViewBuilder
    private var innhold: some View {
        if let sent = Fiken.sentDate(item) {
            Label("Sendt til Fiken \(Self.time.string(from: sent))", systemImage: "checkmark.circle.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.green)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .padding(.horizontal, 12)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        } else if !Fiken.isDismissed(item) {
            VStack(alignment: .leading, spacing: 10) {
                Label("Dette ser ut som en faktura", systemImage: "doc.text")
                    .font(.subheadline.weight(.semibold))
                let names = files.map(\.suggestedFilename)
                if !names.isEmpty {
                    Text("Sendes: " + names.joined(separator: ", "))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                HStack(spacing: 8) {
                    Button {
                        send()
                    } label: {
                        Label(sending ? "Sender …" : "Send til Fiken", systemImage: "arrow.right")
                            .frame(maxWidth: .infinity, minHeight: 30)
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .tint(.green)
                    .disabled(sending)
                    Button("Ikke faktura") { mail.dismissFiken(item) }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                }
                if sending {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Henter vedleggene og sender …").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                if let feil {
                    Label(feil, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .alert("Fiken-adressen", isPresented: $spørAdresse) {
                TextField("navn@fiken.no", text: $adresse)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Lagre og send") {
                    settings.fikenAddress = adresse.trimmingCharacters(in: .whitespaces)
                    if settings.fikenOn { send() }
                }
                Button("Avbryt", role: .cancel) {}
            } message: {
                Text("Adressen i NLF Oslo sin Fiken som fakturaer skal videresendes til. Den lagres i Innstillinger → Fiken.")
            }
            .sensoryFeedback(.error, trigger: feil)
            .padding(12)
            .background(Color.green.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.green.opacity(0.4), lineWidth: 0.5)
            }
            .sensoryFeedback(.success, trigger: Fiken.sentDate(item) != nil)
        }
    }

    /// Sender, og viser hvordan det gikk her i kortet i stedet for i innboksen bak
    private func send() {
        feil = nil
        guard settings.fikenOn else {
            adresse = settings.fikenAddress
            spørAdresse = true
            return
        }
        sending = true
        Task {
            await mail.sendToFiken(item)
            sending = false
            if Fiken.sentDate(item) == nil {
                feil = mail.actionError ?? "Fakturaen ble ikke sendt."
                mail.actionError = nil
            }
            mail.fikenAddressPrompt = nil
        }
    }
}


/// WKUserContentController holder på håndtereren; denne hindrer at web-visningen aldri frigjøres
final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ target: WKScriptMessageHandler) { self.target = target }
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}

/// Svar-knappen: er e-posten sendt til flere, spør den om Svar eller Svar alle (Tor 1.12.2026)
struct ReplyButton<Label: View>: View {
    let item: MailItem
    let message: Message?
    @Binding var compose: ComposeContext?
    @ViewBuilder let label: () -> Label
    @EnvironmentObject var accounts: AccountStore

    /// Andre mottakere enn avsenderen og deg selv
    private var others: [String] {
        let mine = Set(accounts.accounts.map { $0.email.lowercased() })
        let sender = (item.replyAddress?.address ?? item.senderAddress).lowercased()
        return (MailItem.all(item.info.toAddresses) + MailItem.all(item.info.ccAddresses))
            .map { $0.address.lowercased() }
            .filter { $0 != sender && !mine.contains($0) }
    }

    var body: some View {
        if others.isEmpty {
            Button { compose = .reply(item, message, all: false) } label: { label() }
                .accessibilityLabel("Svar")
        } else {
            Menu {
                Button { compose = .reply(item, message, all: true) } label: {
                    SwiftUI.Label("Svar alle (\(others.count + 1))", systemImage: "arrowshape.turn.up.left.2")
                }
                Button { compose = .reply(item, message, all: false) } label: {
                    SwiftUI.Label("Svar \(item.senderName)", systemImage: "arrowshape.turn.up.left")
                }
            } label: { label() }
            .accessibilityLabel("Svar eller svar alle")
        }
    }
}


/// Svaret du nettopp skrev, nederst i samtalen: «Sender …» / «Sendes om 4 s» / «Sendt»
struct OutgoingCard: View {
    let entry: OutboxEntry
    @EnvironmentObject var mail: MailStore

    /// Det du skrev selv (uten sitatet under)
    private var ownText: String {
        var text = entry.textBody
        for marker in ["\n> ", "---------- Videresendt e-post ----------"] {
            if let r = text.range(of: marker) { text = String(text[..<r.lowerBound]) }
        }
        if let r = text.range(of: #"\n[^\n]* skrev [^\n]*:\n"#, options: .regularExpression) {
            text = String(text[..<r.lowerBound])
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Du").font(.headline)
                Spacer(minLength: 4)
                status.font(.footnote)
            }
            let to = (entry.recipients + entry.cc).map { NameBook.display($0) }
            if !to.isEmpty {
                Text("Til: " + to.joined(separator: ", "))
                    .font(.subheadline)
                    .foregroundStyle(Theme.accent)
                    .lineLimit(1)
            }
            Text(ownText)
                .font(.body)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var status: some View {
        if entry.delivered == true {
            Label("Sendt", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        } else if let error = entry.lastError {
            Label("Ikke sendt: \(error)", systemImage: "exclamationmark.circle.fill").foregroundStyle(.red).lineLimit(1)
        } else if entry.scheduled == true, let at = entry.sendAfter {
            Label(at.formatted(.dateTime.weekday().hour().minute()), systemImage: "clock").foregroundStyle(Theme.accent)
        } else if let after = entry.sendAfter, after > Date() {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                Label("Sendes om \(max(0, Int(after.timeIntervalSince(context.date).rounded(.up)))) s", systemImage: "clock")
                    .foregroundStyle(.secondary)
            }
        } else {
            Label("Sender …", systemImage: "paperplane").foregroundStyle(.secondary)
        }
    }
}


/// Minimert svar nederst i samtalen (Tor 4.12.2026): ser ut som de andre e-postene, merket «Utkast»,
/// med det du har skrevet og «Fortsett». Trykk hvor som helst på kortet for å skrive videre.
struct UtkastKort: View {
    let utkast: ComposeContext
    var fortsett: () -> Void

    private var tekst: String {
        let egen = utkast.body.replacingOccurrences(of: utkast.insertedSignature ?? "", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return egen
    }

    var body: some View {
        Button(action: fortsett) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("Du").font(.headline)
                    Spacer(minLength: 4)
                    Label("Utkast", systemImage: "pencil").font(.footnote.weight(.semibold)).foregroundStyle(.orange)
                }
                let til = ComposeView.addresses(utkast.to + "," + utkast.cc).map { ContactDirectory.shared.navn(for: $0) ?? $0 }
                if !til.isEmpty {
                    Text("Til: " + til.joined(separator: ", "))
                        .font(.subheadline)
                        .foregroundStyle(Theme.accent)
                        .lineLimit(1)
                }
                Text(tekst.isEmpty ? "Ingen tekst ennå" : tekst)
                    .font(.body)
                    .foregroundStyle(tekst.isEmpty ? .secondary : .primary)
                    .lineLimit(4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack {
                    Spacer()
                    Text("Fortsett")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 36)
                        .background(Theme.accent, in: Capsule())
                }
            }
            .padding(14)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.6), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])))
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Utkast til svar: \(tekst)")
        .accessibilityHint("Fortsett å skrive")
    }
}

/// «Meld deg av …?» når du trykker på en avmeldingslenke i e-posten, og hvordan det gikk etterpå (Tor 3.12.2026)
private struct AvmeldDialog: ViewModifier {
    let item: MailItem
    let header: MessageInfo
    @Binding var lenke: URL?
    @State private var visResultat = false
    @ObservedObject private var avmelder = Unsubscriber.shared

    func body(content: Content) -> some View {
        content
            .confirmationDialog("Meld deg av e-poster fra \(item.senderName)?",
                                isPresented: Binding(get: { lenke != nil }, set: { if !$0 { lenke = nil } }),
                                titleVisibility: .visible) {
                Button("Meld av", role: .destructive) {
                    let url = lenke
                    lenke = nil
                    Task {
                        await avmelder.unsubscribe(item, info: header, clicked: url)
                        visResultat = true
                    }
                }
                Button("Åpne avmeldingssiden") {
                    if let url = lenke { NettleserIOS.apne(url) }
                    lenke = nil
                }
                Button("Avbryt", role: .cancel) { lenke = nil }
            } message: {
                Text("Brev melder deg av i bakgrunnen, uten å åpne nettsiden.")
            }
            .alert(tittel, isPresented: $visResultat) {
                if case .needsPage(let side) = avmelder.status[item.id] {
                    Button("Åpne siden") { NettleserIOS.apne(side) }
                }
                Button("OK", role: .cancel) {}
            } message: {
                Text(tekst)
            }
    }

    private var tittel: String {
        switch avmelder.status[item.id] {
        case .done: return "Meldt av"
        case .needsPage: return "Siden må bekreftes"
        case .failed: return "Kunne ikke melde av"
        default: return "Melder av …"
        }
    }

    private var tekst: String {
        switch avmelder.status[item.id] {
        case .done(let t): return t
        case .needsPage: return "Avsenderen vil at du bekrefter på nettsiden deres."
        case .failed(let t): return t
        default: return ""
        }
    }
}
