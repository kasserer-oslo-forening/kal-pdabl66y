import SwiftUI
import SwiftMail

struct ComposeView: View {
    @EnvironmentObject var mail: MailStore
    @EnvironmentObject var accounts: AccountStore
    @Environment(\.dismiss) private var dismiss

    @State private var context: ComposeContext
    @State private var showCc = false
    @State private var error: String?
    @State private var confirmCancel = false
    /// «Lagre kladd» er trykket: kladden på telefonen skal ikke slettes når vinduet lukkes
    @State private var keepLocal = false
    @FocusState private var focus: Field?

    private enum Field { case to, cc, subject, body }
    @ObservedObject private var directory = ContactDirectory.shared
    @State private var history: [(name: String, address: String)] = []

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
                if focus == .to, !suggestions(for: context.to).isEmpty {
                    suggestionList(suggestions(for: context.to)) { context.to = $0 }
                } else {
                if showCc {
                    field("Kopi") {
                        TextField("", text: $context.cc)
                            .keyboardType(.emailAddress)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .focused($focus, equals: .cc)
                    }
                }
                if focus == .cc, !suggestions(for: context.cc).isEmpty {
                    suggestionList(suggestions(for: context.cc)) { context.cc = $0 }
                } else {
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
                TextEditor(text: $context.body)
                    .focused($focus, equals: .body)
                    .padding(.horizontal, 12)
                    .scrollContentBackground(.hidden)
                }
                }
            }
            .background(Theme.background)
            .task {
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
            }
            .onChange(of: context.accountID) { _, _ in applySignature() }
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
            textBody: context.body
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
