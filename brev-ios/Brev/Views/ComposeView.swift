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
    @FocusState private var focus: Field?
    @State private var bodySelection: TextSelection?

    private enum Field { case to, cc, subject, body }
    @ObservedObject private var directory = ContactDirectory.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Toppen (Til/Kopi/Fra/Emne) foldes sammen når du skriver i teksten, så du ser mer tekst
    @State private var headerOpen = false
    @State private var pickingPhotos = false
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var pickingFiles = false
    @State private var history: [(name: String, address: String)] = []
    /// Bryteren for gjøremålet er satt (ikke sett den på igjen hvis du slo den av)
    @State private var askedTask = false

    init(context: ComposeContext) {
        _context = State(initialValue: context)
        _showCc = State(initialValue: !context.cc.isEmpty)
    }

    private var account: Account? {
        context.accountID.flatMap { accounts.account($0) } ?? accounts.active.first
    }

    private var canSend: Bool {
        account != nil && !Self.addresses(context.to).isEmpty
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
                let collapsed = focus == .body && !headerOpen
                if collapsed {
                    collapsedHeader
                } else {
                    field("Til") {
                        TextField("", text: $context.to)
                            .keyboardType(.emailAddress)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .focused($focus, equals: .to)
                        if !showCc {
                            Button("Kopi") { showCc = true }.font(.caption)
                        }
                    }
                }
                // Feltene står alltid på samme plass i visningen. Flyttes et felt mens du skriver i det,
                // mister det fokus, tastaturet lukkes og appen kan henge seg opp (krasj 01.12.2026).
                let toHits = !collapsed && focus == .to ? suggestions(for: context.to) : []
                let ccHits = !collapsed && focus == .cc ? suggestions(for: context.cc) : []
                if !toHits.isEmpty {
                    suggestionList(toHits) { context.to = $0 }
                } else {
                    if !collapsed && showCc { ccField }
                    if !ccHits.isEmpty {
                        suggestionList(ccHits) { context.cc = $0 }
                    } else {
                    if !collapsed {
                        if accounts.active.count > 1 {
                            field("Fra") {
                                Picker("Fra", selection: Binding(
                                    get: { account?.id ?? UUID() },
                                    set: { context.accountID = $0 })
                                ) {
                                    ForEach(accounts.active) { acc in
                                        Text(acc.email).tag(acc.id)
                                    }
                                }
                                .labelsHidden()
                                Spacer()
                            }
                        }
                        field("Emne") {
                            TextField("", text: $context.subject)
                                .focused($focus, equals: .subject)
                        }
                        if let task = context.replyItem.flatMap({ tasks.replyTask(for: $0) }) {
                            taskRow(task)
                        }
                    }
                    if !context.attachments.isEmpty { attachmentStrip }
                    TextEditor(text: $context.body, selection: $bodySelection)
                        .focused($focus, equals: .body)
                        .padding(.horizontal, 12)
                        .scrollContentBackground(.hidden)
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
                ToolbarItem(placement: .cancellationAction) {
                    Button("Avbryt") {
                        if hasContent { confirmCancel = true } else { dismiss() }
                    }
                    // Som i Apple Mail: slett eller lagre kladden
                    .confirmationDialog("", isPresented: $confirmCancel, titleVisibility: .hidden) {
                        Button(context.draft == nil ? "Slett kladd" : "Slett kladden", role: .destructive) {
                            if let old = context.draft { Task { await mail.deleteDraft(old) } }
                            LocalDrafts.remove(context.draftKey)
                            dismiss()
                        }
                        Button("Lagre kladd") {
                            if let account, let email = buildEmail(account) {
                                let old = context.draft
                                let key = context.draftKey
                                LocalDrafts.save(LocalDraft(context))
                                keepLocal = true
                                Task { await mail.saveDraft(email, from: account.id, replacing: old, localKey: key) }
                            }
                            dismiss()
                        }
                        Button("Fortsett å skrive", role: .cancel) {}
                    }
                }
                // Ved Send-knappen: legg ved og minimer (Tor 30.11.2026)
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Menu {
                        Button { pickingPhotos = true } label: { Label("Bilder", systemImage: "photo.on.rectangle") }
                        Button { pickingFiles = true } label: { Label("Filer", systemImage: "folder") }
                    } label: {
                        Label("Legg ved", systemImage: "paperclip")
                    }
                    Button { minimize() } label: {
                        Label("Minimer", systemImage: "arrow.down.right.and.arrow.up.left")
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button { send() } label: {
                        Image(systemName: "arrow.up.circle.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!canSend)
                    .accessibilityLabel("Send")
                }
            }
            .onAppear {
                if !context.accountResolved {
                    // Gmail-svar kan sendes fra tor@sparhell.no («Svar og send fra» på kontoen)
                    context.accountID = accounts.sendingAccount(for: context.accountID)?.id
                    context.accountResolved = true
                }
                if context.insertedSignature == nil { applySignature() }
                focus = context.to.isEmpty ? .to : .body
                // Svar og videresending: markøren øverst, over sitatet (Tor 1.12.2026)
                if context.draft == nil, !context.body.isEmpty {
                    bodySelection = TextSelection(insertionPoint: context.body.startIndex)
                }
            }
            .onChange(of: context.accountID) { _, _ in applySignature() }
            .onChange(of: focus) { _, new in if new != .body { headerOpen = false } }
            .animation(reduceMotion ? nil : .snappy, value: focus == .body && !headerOpen)
            .photosPicker(isPresented: $pickingPhotos, selection: $photoItems, maxSelectionCount: 10, matching: .images)
            .onChange(of: photoItems) { _, items in
                guard !items.isEmpty else { return }
                Task { await addPhotos(items) }
            }
            .fileImporter(isPresented: $pickingFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
                if case .success(let urls) = result { addFiles(urls) }
            }
            // Lagrer kladden på telefonen 1,5 sekunder etter at du sluttet å skrive
            .task(id: "\(context.to)|\(context.cc)|\(context.subject)|\(context.body)|\(context.accountID?.uuidString ?? "")") {
                try? await Task.sleep(for: .seconds(1.5))
                guard !Task.isCancelled, hasContent else { return }
                LocalDrafts.save(LocalDraft(context))
            }
            .onDisappear {
                // Sendt, slettet eller lukket: kladden på telefonen trengs ikke lenger
                if !keepLocal { LocalDrafts.remove(context.draftKey) }
            }
            .alert("Ikke sendt", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(error ?? "")
            }
            .interactiveDismissDisabled(!context.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    private var ccField: some View {
        field("Kopi") {
            TextField("", text: $context.cc)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($focus, equals: .cc)
        }
    }

    /// Legger utkastet til side (vises som knapp i søylen) så du kan lese andre e-poster
    private func minimize() {
        LocalDrafts.save(LocalDraft(context))
        keepLocal = true
        mail.minimize(context)
        dismiss()
    }

    /// Én linje i stedet for Til/Kopi/Fra/Emne mens du skriver; trykk for å se alt igjen
    private var collapsedHeader: some View {
        Button {
            headerOpen = true
        } label: {
            HStack(spacing: 6) {
                Text(Self.addresses(context.to).first.map { "Til: \($0)" } ?? "Til: –")
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if Self.addresses(context.to + "," + context.cc).count > 1 {
                    Text("+\(Self.addresses(context.to + "," + context.cc).count - 1)").foregroundStyle(.secondary)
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
            .padding(.horizontal, 16)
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
            HStack(spacing: 8) {
                Text(label + ":").foregroundStyle(.secondary).frame(width: 52, alignment: .leading)
                content()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
            Divider().padding(.leading, 16)
        }
    }

    private func buildEmail(_ account: Account) -> Email? {
        var email = Email(
            sender: EmailAddress(name: account.displayName.isEmpty ? nil : account.displayName,
                                 address: account.email),
            recipients: Self.addresses(context.to).map { EmailAddress(address: $0) },
            ccRecipients: Self.addresses(context.cc).map { EmailAddress(address: $0) },
            subject: context.subject,
            textBody: context.body,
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

    private func send() {
        guard let account, let email = buildEmail(account) else { return }
        mail.queueSend(email, from: account.id, context: context)
        dismiss()
    }

    // MARK: Adresseforslag (som Spark)

    private func suggestions(for text: String) -> [ContactDirectory.Contact] {
        let already = Set(Self.addresses(context.to + "," + context.cc).map { $0.lowercased() })
        return directory.suggestions(for: text, history: history, exclude: already)
    }

    private func suggestionList(_ list: [ContactDirectory.Contact], apply: @escaping (String) -> Void) -> some View {
        List(list, id: \.address) { contact in
            Button {
                let current = focus == .cc ? context.cc : context.to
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
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    static func addresses(_ text: String) -> [String] {
        text.split(whereSeparator: { $0 == "," || $0 == ";" || $0 == " " || $0 == "\n" })
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "<> ")) }
            .filter { $0.contains("@") }
    }
}
