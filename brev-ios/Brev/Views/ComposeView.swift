import SwiftUI
import SwiftMail
import PhotosUI
import UniformTypeIdentifiers

struct ComposeView: View {
    @EnvironmentObject var mail: MailStore
    @EnvironmentObject var accounts: AccountStore
    @EnvironmentObject var tasks: TaskStore
    @Environment(\.dismiss) private var dismiss

    @State private var context: ComposeContext
    @State private var showCc = false
    @State private var error: String?
    @State private var confirmCancel = false
    /// «Lagre kladd» er trykket: kladden på telefonen skal ikke slettes når vinduet lukkes
    @State private var keepLocal = false
    /// Lukket med en knapp (sendt, avbrutt, lagret, minimert). Ellers er vinduet dratt ned: da minimeres det.
    @State private var lukketMedKnapp = false
    @FocusState private var focus: Field?
    /// Teksten har fokus (UITextView, ikke FocusState)
    @State private var bodyFocused = false

    private enum Field { case to, cc, bcc, subject, body }
    @ObservedObject private var directory = ContactDirectory.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Toppen (Til/Kopi/Fra/Emne) foldes sammen når du skriver i teksten, så du ser mer tekst
    @State private var headerOpen = false
    /// Toppen er foldet sammen fordi du rullet i teksten eller trykket på emnet (også uten tastatur)
    @State private var scrolledAway = false
    @State private var pickingPhotos = false
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var pickingFiles = false
    @State private var history: [(name: String, address: String)] = []
    /// Bryteren for gjøremålet er satt (ikke sett den på igjen hvis du slo den av)
    @State private var askedTask = false
    /// «Send senere» → «Velg tidspunkt …»
    @State private var pickingSendTime = false
    @State private var visSendSenere = false
    @State private var chosenSendTime = SendLater.defaultCustom()
    /// Advarselen om manglende vedlegg (med tidspunktet hvis det var Send senere)
    @State private var missingAttachmentFor: PendingSendChoice?
    /// Ugyldig mottakeradresse funnet før sending (Tor 2.12.2026)
    @State private var ugyldigAdresse: String?
    /// Kontakten du endrer navn på fra forslagene (Tor 5.12.2026)
    @State private var endrerNavn: EmailAddress?
    struct PendingSendChoice: Identifiable { let id = UUID(); let date: Date? }

    init(context: ComposeContext) {
        _context = State(initialValue: context)
        _showCc = State(initialValue: !context.cc.isEmpty || !context.bcc.isEmpty)
    }

    private var account: Account? {
        context.accountID.flatMap { accounts.account($0) } ?? accounts.active.first
    }

    private var canSend: Bool {
        account != nil && !Self.addresses(context.to + "," + context.cc + "," + context.bcc).isEmpty
    }

    /// Noe er skrevet (utover signaturen)
    private var hasContent: Bool {
        let body = context.body.replacingOccurrences(of: context.insertedSignature ?? "", with: "")
        return !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !context.subject.isEmpty || !context.to.isEmpty
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Mens du skriver i teksten foldes Til/Kopi/Fra/Emne sammen til én linje (Tor 30.11.2026)
                let collapsed = !headerOpen && (bodyFocused || scrolledAway)
                if collapsed {
                    collapsedHeader
                } else {
                    field("Til") {
                        adressefelt($context.to, .to)
                        if !showCc {
                            // Kopi og blindkopi kommer fram, og du skriver rett i Kopi (Tor 1.12.2026)
                            Button("Kopi/Bcc") {
                                showCc = true
                                Task { @MainActor in focus = .cc }
                            }
                            .font(.footnote)
                            .frame(minHeight: 30)
                        }
                    }
                }
                // Feltene står alltid på samme plass i visningen. Flyttes et felt mens du skriver i det,
                // mister det fokus, tastaturet lukkes og appen kan henge seg opp (krasj 01.12.2026).
                let toHits = !collapsed && focus == .to ? suggestions(for: context.to) : []
                let ccHits = !collapsed && focus == .cc ? suggestions(for: context.cc) : []
                let bccHits = !collapsed && focus == .bcc ? suggestions(for: context.bcc) : []
                if !toHits.isEmpty {
                    suggestionList(toHits) { context.to = $0 }
                } else {
                    if !collapsed && showCc { ccField }
                    if !ccHits.isEmpty {
                        suggestionList(ccHits) { context.cc = $0 }
                    } else {
                    if !collapsed && showCc { bccField }
                    if !bccHits.isEmpty {
                        suggestionList(bccHits) { context.bcc = $0 }
                    } else {
                    if !collapsed {
                        if accounts.active.count > 1 {
                            field("Fra") {
                                // Lav linje: bare adressen, som i Spark (Tor 1.12.2026)
                                Menu {
                                    ForEach(accounts.active) { acc in
                                        Button { context.accountID = acc.id } label: {
                                            if acc.id == account?.id { Label(acc.email, systemImage: "checkmark") }
                                            else { Text(acc.email) }
                                        }
                                    }
                                } label: {
                                    HStack(spacing: 4) {
                                        Text(account?.email ?? "").lineLimit(1)
                                        Image(systemName: "chevron.up.chevron.down").font(.caption2)
                                    }
                                    .foregroundStyle(.secondary)
                                    .frame(minHeight: 30)
                                }
                                Spacer()
                            }
                        }
                        // Emnet står stort, uten etikett, som i Spark (Tor 1.12.2026)
                        VStack(spacing: 0) {
                            TextField("Emne", text: $context.subject)
                                .font(.title3.weight(.semibold))
                                .focused($focus, equals: .subject)
                                .submitLabel(.next)
                                .onSubmit { focus = nil; bodyFocused = true }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 14)
                            Divider().padding(.leading, 16)
                        }
                        if let task = context.replyItem.flatMap({ tasks.replyTask(for: $0) }) {
                            taskRow(task)
                        }
                    }
                    if !context.attachments.isEmpty { attachmentStrip }
                    // Svar og videresending: markøren øverst, over sitatet (Tor 1.12.2026)
                    bodyEditor
                    }
                    }
                }
            }
            .background(Theme.background)
            .task {
                // Svar på e-post med et «Svar …»-gjøremål: huk det av når svaret er sendt, på som standard
                if let item = context.replyItem, context.completeTaskID == nil, !askedTask,
                   let task = tasks.replyTask(for: item), task.isReplyTask {
                    context.completeTaskID = task.id
                }
                askedTask = true
                // Videresend: hent vedleggene hvis e-posten ikke var lastet ennå
                if let source = context.forwardSource, !context.forwardAttachmentsLoaded {
                    context.forwardAttachmentsLoaded = true
                    if let message = try? await mail.message(for: source) {
                        let files = ComposeContext.forwardAttachments(message)
                        let have = Set(context.attachments.map(\.filename))
                        context.attachments += files.filter { !have.contains($0.filename) }
                    }
                }
                history = mail.peopleHistory()
                await directory.refresh(accounts: accounts.active)
            }
            .navigationTitle(context.subject.isEmpty ? "Ny e-post" : context.subject)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // Trykk på emnet øverst: åpne eller fold sammen toppen (Tor 1.12.2026)
                ToolbarItem(placement: .principal) {
                    Button { toggleHeader() } label: {
                        Text(context.subject.isEmpty ? "Ny e-post" : context.subject)
                            .font(.headline)
                            .lineLimit(1)
                            .foregroundStyle(.primary)
                            .frame(minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(!headerOpen && (bodyFocused || scrolledAway) ? "Viser mottakere og emne" : "Skjuler mottakere og emne")
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button("Avbryt") {
                        if hasContent { confirmCancel = true } else { lukk() }
                    }
                    // Som i Apple Mail: slett eller lagre kladden
                    .confirmationDialog("", isPresented: $confirmCancel, titleVisibility: .hidden) {
                        Button(context.serverDraft == nil ? "Slett kladd" : "Slett kladden", role: .destructive) {
                            if let old = context.serverDraft { Task { await mail.deleteDraft(old) } }
                            LocalDrafts.remove(context.draftKey)
                            lukk()
                        }
                        Button("Lagre kladd") {
                            if let account, let email = buildEmail(account) {
                                let old = context.serverDraft
                                let key = context.draftKey
                                LocalDrafts.save(LocalDraft(context))
                                keepLocal = true
                                Task { await mail.saveDraft(email, from: account.id, replacing: old, localKey: key) }
                            }
                            lukk()
                        }
                        Button("Fortsett å skrive", role: .cancel) {}
                    }
                }
                // Send står først, så den aldri havner i «…» når det blir trangt
                // (innkommende samtale gjorde verktøylinjen lavere og skjøv Send ut, Tor 1.12.2026)
                ToolbarItem(placement: .topBarTrailing) {
                    Button { send() } label: {
                        Image(systemName: "arrow.up.circle.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!canSend)
                    .accessibilityLabel("Send")
                }
                // Med tastaturet oppe er søylen så kort (særlig med en Live Activity) at alt havnet i «…»,
                // også Send. Da står bare Send i søylen; de andre knappene flytter ned i linja «Til: …»
                // over teksten (Tor 4.12.2026: «Send-knappen må alltid være synlig, uansett»).
                if !tastaturOppe {
                    // Send senere: egen klokkeknapp rett under Send, som i Spark (Tor 2.12.2026)
                    ToolbarItem(placement: .topBarTrailing) {
                        sendLaterMenu
                    }
                    // Ved Send-knappen: legg ved og minimer (Tor 30.11.2026)
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        attachButtons
                    }
                }
            }
            .onAppear {
                if !context.accountResolved {
                    // Gmail-svar kan sendes fra tor@sparhell.no («Svar og send fra» på kontoen)
                    context.accountID = accounts.sendingAccount(for: context.accountID)?.id
                    context.accountResolved = true
                }
                if context.insertedSignature == nil { applySignature() }
                if context.to.isEmpty { focus = .to } else { bodyFocused = true }
            }
            .onChange(of: context.accountID) { _, _ in applySignature() }
            .onChange(of: focus) { _, new in
                if new != nil { headerOpen = false; bodyFocused = false }
                if new != nil && new != .body { scrolledAway = false }   // du skriver i Til/Kopi/Emne
            }
            .animation(reduceMotion ? nil : .snappy, value: !headerOpen && (bodyFocused || scrolledAway))
            .photosPicker(isPresented: $pickingPhotos, selection: $photoItems, maxSelectionCount: 10, matching: .images)
            .onChange(of: photoItems) { _, items in
                guard !items.isEmpty else { return }
                Task { await addPhotos(items) }
            }
            .fileImporter(isPresented: $pickingFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
                if case .success(let urls) = result { addFiles(urls) }
            }
            // Lagrer kladden på telefonen 1,5 sekunder etter at du sluttet å skrive
            .task(id: "\(context.to)|\(context.cc)|\(context.bcc)|\(context.subject)|\(context.body)|\(context.accountID?.uuidString ?? "")") {
                try? await Task.sleep(for: .seconds(1.5))
                guard !Task.isCancelled, hasContent else { return }
                LocalDrafts.save(LocalDraft(context))
            }
            .onDisappear {
                // Dratt ned fra toppen: minimeres, som med Minimer-knappen (Tor 4.12.2026)
                if !lukketMedKnapp && hasContent {
                    LocalDrafts.save(LocalDraft(context))
                    mail.minimize(context)
                    return
                }
                // Sendt, slettet eller lukket: kladden på telefonen trengs ikke lenger
                if !keepLocal { LocalDrafts.remove(context.draftKey) }
            }
            .alert("Feil i adressen", isPresented: Binding(get: { ugyldigAdresse != nil }, set: { if !$0 { ugyldigAdresse = nil } }),
                   presenting: ugyldigAdresse) { feil in
                if let riktig = AdresseSjekk.forslag(feil) {
                    Button("Bruk \(riktig)") { rettAdresse(feil, til: riktig) }
                }
                Button("Rett selv", role: .cancel) { focus = .to }
            } message: { feil in
                Text(AdresseSjekk.forklaring(feil) + " E-posten er ikke sendt.")
            }
            .alert("Ikke sendt", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(error ?? "")
            }
            .confirmationDialog("Ingen vedlegg", isPresented: Binding(get: { missingAttachmentFor != nil },
                                                                         set: { if !$0 { missingAttachmentFor = nil } }),
                                titleVisibility: .visible, presenting: missingAttachmentFor) { choice in
                Button("Legg ved bilder") { pickingPhotos = true }
                Button("Legg ved filer") { pickingFiles = true }
                Button(choice.date == nil ? "Send uten vedlegg" : "Planlegg uten vedlegg") { send(at: choice.date, checked: true) }
                Button("Avbryt", role: .cancel) {}
            } message: { _ in
                Text("Du skriver at noe er vedlagt, men e-posten har ingen vedlegg.")
            }
            .sheet(isPresented: $pickingSendTime) {
                NavigationStack {
                    Form {
                        DatePicker("Send", selection: $chosenSendTime, in: Date().addingTimeInterval(60)...,
                                   displayedComponents: [.date, .hourAndMinute])
                            .datePickerStyle(.graphical)
                    }
                    .navigationTitle("Send senere")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Avbryt") { pickingSendTime = false } }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Planlegg") {
                                pickingSendTime = false
                                send(at: chosenSendTime)
                            }
                        }
                    }
                }
                .presentationDetents([.large])
            }
            // Endre navn fra forslagene (Tor 5.12.2026). Her, ikke på lista, for lista forsvinner når feltet mister fokus.
            .sheet(item: $endrerNavn) { a in
                EndreNavnArk(adresse: a.address, navnNå: a.name)
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
            }
        }
    }

    private var ccField: some View {
        field("Kopi") { adressefelt($context.cc, .cc) }
    }

    /// Adressene som bobler; trykk i linja setter markøren bakerst (Tor 4.12.2026)
    private func adressefelt(_ tekst: Binding<String>, _ felt: Field) -> some View {
        MottakerFelt(tekst: tekst, aktiv: focus == felt, fokuser: { focus = felt }) { utkast in
            TextField("", text: utkast)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($focus, equals: felt)
                .submitLabel(.next)
                .onSubmit {
                    tekst.wrappedValue = MottakerFelt<EmptyView>.normalisert(tekst.wrappedValue, ferdigstill: true)
                    focus = felt
                }
        }
    }

    private var bccField: some View {
        field("Bcc") { adressefelt($context.bcc, .bcc) }
    }

    /// Emnet øverst: åpne toppen, eller fold den sammen og skriv videre i teksten
    private func toggleHeader() {
        withAnimation(reduceMotion ? nil : .snappy) {
            if !headerOpen && (bodyFocused || scrolledAway) {
                headerOpen = true
            } else {
                headerOpen = false
                scrolledAway = true
                if focus != nil || bodyFocused { focus = nil; bodyFocused = true }
            }
        }
    }

    /// Lukker vinduet med en knapp (ikke dratt ned)
    private func lukk() {
        lukketMedKnapp = true
        dismiss()
    }

    /// Legger utkastet til side (vises som knapp i søylen) så du kan lese andre e-poster
    private func minimize() {
        LocalDrafts.save(LocalDraft(context))
        keepLocal = true
        mail.minimize(context)
        lukk()
    }

    /// Én linje i stedet for Til/Kopi/Fra/Emne mens du skriver; trykk for å se alt igjen
    private var collapsedHeader: some View {
        HStack(spacing: 0) {
            collapsedHeaderButton
            // Tastaturet oppe: knappene som ellers står i søylen, står her (Tor 4.12.2026)
            if tastaturOppe {
                Menu {
                    Button { pickingPhotos = true } label: { Label("Bilder", systemImage: "photo.on.rectangle") }
                    Button { pickingFiles = true } label: { Label("Filer", systemImage: "folder") }
                } label: {
                    Image(systemName: "paperclip").frame(width: 44, height: 44)
                }
                .accessibilityLabel("Legg ved")
                sendLaterMenu
                    .labelStyle(.iconOnly)
                    .frame(width: 44, height: 44)
                Menu {
                    Button {
                        context.richText.toggle()
                        if !context.richText { context.richHTML = nil }
                    } label: {
                        Label(context.richText ? "Ren tekst" : "Formatering",
                              systemImage: context.richText ? "textformat.alt" : "textformat")
                    }
                    Button { minimize() } label: {
                        Label("Minimer", systemImage: "arrow.down.right.and.arrow.up.left")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle").frame(width: 44, height: 44)
                }
                .accessibilityLabel("Mer")
                .padding(.trailing, 8)
            }
        }
    }

    /// Tastaturet er oppe (teksten eller et av feltene har fokus)
    private var tastaturOppe: Bool { bodyFocused || focus != nil }

    private var collapsedHeaderButton: some View {
        Button {
            headerOpen = true
        } label: {
            HStack(spacing: 6) {
                Text(Self.addresses(context.to).first.map { "Til: \($0)" } ?? "Til: –")
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                let everyone = Self.addresses(context.to + "," + context.cc + "," + context.bcc).count
                if everyone > 1 {
                    Text("+\(everyone - 1)").foregroundStyle(.secondary)
                }
                if !context.attachments.isEmpty {
                    Label("\(context.attachments.count)", systemImage: "paperclip")
                        .labelStyle(.titleAndIcon)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.down").font(.footnote).foregroundStyle(.tertiary)
            }
            .font(.subheadline)
            .padding(.leading, 16)
            .padding(.trailing, tastaturOppe ? 4 : 16)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Vis mottakere og emne")
    }

    // MARK: Vedlegg

    private var attachmentStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(context.attachments.enumerated()), id: \.offset) { index, file in
                    HStack(spacing: 6) {
                        Image(systemName: file.mimeType.hasPrefix("image/") ? "photo" : "doc")
                            .foregroundStyle(Theme.accent)
                        Text(file.filename).font(.subheadline).lineLimit(1)
                        Text(ByteCountFormatter.string(fromByteCount: Int64(file.data.count), countStyle: .file))
                            .font(.caption).foregroundStyle(.secondary)
                        Button {
                            context.attachments.remove(at: index)
                        } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Fjern \(file.filename)")
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Color(.tertiarySystemFill), in: Capsule())
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
        }
    }

    private func addPhotos(_ items: [PhotosPickerItem]) async {
        for item in items {
            guard let data = try? await item.loadTransferable(type: Data.self) else { continue }
            let type = item.supportedContentTypes.first ?? .jpeg
            let ext = type.preferredFilenameExtension ?? "jpg"
            let name = "Bilde \(context.attachments.count + 1).\(ext)"
            context.attachments.append(Attachment(filename: name, mimeType: type.preferredMIMEType ?? "image/jpeg", data: data))
        }
        photoItems = []
    }

    private func addFiles(_ urls: [URL]) {
        for url in urls {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else { continue }
            let type = UTType(filenameExtension: url.pathExtension)
            context.attachments.append(Attachment(filename: url.lastPathComponent,
                                                  mimeType: type?.preferredMIMEType ?? "application/octet-stream",
                                                  data: data))
        }
    }

    /// Setter inn (eller bytter) signaturen over sitatet
    private func applySignature() {
        let text = account?.signature?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let block = text.isEmpty ? "" : "\n\n-- \n" + text
        if let old = context.insertedSignature, !old.isEmpty, let range = context.body.range(of: old) {
            context.body.replaceSubrange(range, with: block)
        } else if context.insertedSignature == nil {
            context.body = block + context.body
        } else if context.insertedSignature == "", context.draft == nil {
            context.body = block + context.body
        }
        context.insertedSignature = block
    }

    private func field<Content: View>(_ label: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 0) {
            // Lave linjer med litt mindre skrift, som i Spark (Tor 1.12.2026)
            HStack(spacing: 8) {
                Text(label + ":").foregroundStyle(.secondary).frame(width: 44, alignment: .leading)
                content()
            }
            .font(.subheadline)
            .padding(.horizontal, 16)
            .padding(.vertical, 7)
            Divider().padding(.leading, 16)
        }
    }

    private func buildEmail(_ account: Account) -> Email? {
        var email = Email(
            sender: EmailAddress(name: account.displayName.isEmpty ? nil : account.displayName,
                                 address: account.email),
            recipients: Self.addresses(context.to).map { EmailAddress(address: $0) },
            ccRecipients: Self.addresses(context.cc).map { EmailAddress(address: $0) },
            bccRecipients: Self.addresses(context.bcc).map { EmailAddress(address: $0) },
            subject: context.subject,
            textBody: context.fulltekst,
            htmlBody: context.epostHTML,
            attachments: context.attachments.isEmpty ? nil : context.attachments
        )
        var headers: [String: String] = [:]
        if let reply = context.inReplyTo { headers["In-Reply-To"] = reply.description }
        if !context.references.isEmpty {
            headers["References"] = context.references.map(\.description).joined(separator: " ")
        }
        if !headers.isEmpty { email.additionalHeaders = headers }
        return email
    }

    /// Lukker vinduet med en gang; e-posten sendes etter angre-tiden (Innstillinger → Angre sending)
    /// «Huk av gjøremålet når du sender» (Tor 1.12.2026)
    private func taskRow(_ task: GjorelisteAPI.LinkedTask) -> some View {
        Toggle(isOn: Binding(get: { context.completeTaskID == task.id },
                             set: { context.completeTaskID = $0 ? task.id : nil })) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Huk av gjøremålet når du sender")
                    .font(.subheadline.weight(.semibold))
                Text(task.t)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .tint(.green)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color(.secondarySystemBackground).opacity(0.6))
    }

    /// Sender (eller planlegger). Står det «vedlagt» i teksten uten vedlegg, spør Brev først (Tor 1.12.2026).
    private func send(at date: Date? = nil, checked: Bool = false) {
        if !checked, context.attachments.isEmpty,
           AttachmentHint.mentions(subject: context.subject, body: context.body, signature: context.insertedSignature) {
            missingAttachmentFor = .init(date: date)
            return
        }
        // Sjekk adressene før e-posten går i utboksen, så den ikke blir liggende uten at du vet hvorfor
        if let feil = AdresseSjekk.ugyldige(Self.addresses(context.to + "," + context.cc + "," + context.bcc)).first {
            ugyldigAdresse = feil
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            return
        }
        guard let account, let email = buildEmail(account) else { return }
        mail.queueSend(email, from: account.id, context: context, at: date)
        if date != nil { UINotificationFeedbackGenerator().notificationOccurred(.success) }
        lukk()
    }

    private func rettAdresse(_ feil: String, til riktig: String) {
        context.to = context.to.replacingOccurrences(of: feil, with: riktig)
        context.cc = context.cc.replacingOccurrences(of: feil, with: riktig)
        context.bcc = context.bcc.replacingOccurrences(of: feil, with: riktig)
    }

    // MARK: Adresseforslag (som Spark)

    private func suggestions(for text: String) -> [ContactDirectory.Contact] {
        let already = Set(Self.addresses(context.to + "," + context.cc + "," + context.bcc).map { $0.lowercased() })
        return directory.suggestions(for: text, history: history, exclude: already)
    }

    private func suggestionList(_ list: [ContactDirectory.Contact], apply: @escaping (String) -> Void) -> some View {
        List(list, id: \.address) { contact in
            HStack(spacing: 4) {
            Button {
                let current = focus == .cc ? context.cc : focus == .bcc ? context.bcc : context.to
                apply(ContactDirectory.complete(current, with: contact))
            } label: {
                HStack(spacing: 12) {
                    Avatar(name: contact.name.isEmpty ? contact.address : contact.name, key: contact.address, size: 34)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(contact.name.isEmpty ? contact.address : contact.name)
                            .font(.body.weight(.semibold))
                            .lineLimit(1)
                        if !contact.name.isEmpty {
                            Text(contact.address).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            // Synlig vei til «Endre navn» (Tor 5.12.2026): ⓘ til høyre, som i Apples apper
            Button { endreNavn(contact) } label: {
                Image(systemName: "info.circle")
                    .font(.title3)
                    .foregroundStyle(Theme.accent)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Endre navn på \(contact.name.isEmpty ? contact.address : contact.name)")
            }
            // Endre navn og velg hvor det synkes (Tor 5.12.2026): ⓘ, langt trykk eller sveip
            .contextMenu {
                Button { endreNavn(contact) } label: { Label("Endre navn …", systemImage: "pencil") }
                Button { Utklipp.kopier(contact.address) } label: { Label("Kopier adressen", systemImage: "doc.on.doc") }
            }
            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                Button { endreNavn(contact) } label: { Label("Endre navn", systemImage: "pencil") }
                    .tint(Theme.accent)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    private func endreNavn(_ contact: ContactDirectory.Contact) {
        endrerNavn = EmailAddress(name: contact.name.isEmpty ? nil : contact.name, address: contact.address)
    }

    private var bodyEditor: some View {
        VStack(spacing: 0) {
        BodyTextView(text: $context.body, isFocused: $bodyFocused,
                     cursorAtStart: context.draft == nil && !context.body.isEmpty,
                     onUserScroll: {
                         // Ruller du i teksten, foldes toppen sammen igjen
                         let open = headerOpen || !(bodyFocused || scrolledAway)
                         if open {
                             withAnimation(reduceMotion ? nil : .snappy) {
                                 headerOpen = false
                                 scrolledAway = true
                             }
                         }
                     },
                     rich: context.richText,
                     onRichHTML: { context.richHTML = $0 })
            .padding(.horizontal, 4)
            // Sitatet med grønn strek under teksten, ikke «>»-linjer (Tor 2.12.2026)
            if let hode = context.sitatHode, let sitat = context.sitat {
                Divider()
                SitatBlokk(hode: hode, tekst: sitat, linjer: 1) {
                    context.sitatHode = nil; context.sitat = nil; context.sitatHTML = nil
                }
            }
        }
    }

    // Utskilt fra body, så kompilatoren klarer typesjekken (2.12.2026)
    // Ark i stedet for meny (Tor 4.12.2026): menyen ble klemt mellom toppen og tastaturet og viste bare én linje
    private var sendLaterMenu: some View {
        Button { visSendSenere = true } label: {
            Label("Send senere", systemImage: context.followUp != nil ? "bell.badge" : "clock")
        }
        .disabled(!canSend)
        .sheet(isPresented: $visSendSenere) { sendSenereArk }
    }

    private var sendSenereArk: some View {
        NavigationStack {
            List {
                Section("Send senere") {
                    ForEach(SendLater.choices(), id: \.date) { choice in
                        Button {
                            visSendSenere = false
                            send(at: choice.date)
                        } label: {
                            Label(choice.title, systemImage: choice.icon)
                        }
                    }
                    Button {
                        visSendSenere = false
                        // Vent til arket er lukket før datovelgeren åpnes
                        Task { try? await Task.sleep(for: .milliseconds(450)); pickingSendTime = true }
                    } label: {
                        Label("Velg tidspunkt …", systemImage: "calendar.badge.clock")
                    }
                }
                // Påminnelse hvis ingen svarer (Tor 2.12.2026). Velges før du sender.
                Section("Påminn meg hvis ingen svarer") {
                    ForEach(OppfolgingStore.choices(), id: \.date) { valg in
                        Button {
                            context.followUp = valg.date
                        } label: {
                            Label(valg.title, systemImage: Self.sameDay(context.followUp, valg.date) ? "checkmark" : "bell")
                        }
                    }
                    if context.followUp != nil {
                        Button { context.followUp = nil } label: { Label("Ingen påminnelse", systemImage: "bell.slash") }
                    }
                }
                if context.replyItem != nil {
                    Section {
                        Button {
                            visSendSenere = false
                            context.archiveAfterSend = true
                            send()
                        } label: { Label("Send og arkiver", systemImage: "archivebox") }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Send senere")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Ferdig") { visSendSenere = false } }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .sensoryFeedback(.selection, trigger: context.followUp)
    }

    @ViewBuilder
    private var attachButtons: some View {
        Menu {
            Button { pickingPhotos = true } label: { Label("Bilder", systemImage: "photo.on.rectangle") }
            Button { pickingFiles = true } label: { Label("Filer", systemImage: "folder") }
        } label: {
            Label("Legg ved", systemImage: "paperclip")
        }
        // Formatering (fet, kursiv …) – av som standard, ren tekst (Tor 2.12.2026)
        Button {
            context.richText.toggle()
            if !context.richText { context.richHTML = nil }
        } label: {
            Label(context.richText ? "Ren tekst" : "Formatering",
                  systemImage: context.richText ? "textformat.alt" : "textformat")
        }
        .accessibilityHint(context.richText ? "Slår av formatering" : "Fet, kursiv og understreket")
        Button { minimize() } label: {
            Label("Minimer", systemImage: "arrow.down.right.and.arrow.up.left")
        }
    }

    static func sameDay(_ a: Date?, _ b: Date) -> Bool {
        guard let a else { return false }
        return Calendar.current.isDate(a, inSameDayAs: b)
    }

    static func addresses(_ text: String) -> [String] {
        text.split(whereSeparator: { $0 == "," || $0 == ";" || $0 == " " || $0 == "\n" })
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "<> ")) }
            .filter { $0.contains("@") }
    }
}
