import SwiftUI
import SwiftMail

/// Det som skal stå i skrivevinduet når det åpnes (ny, svar eller videresend).
struct ComposeContext: Identifiable {
    let id = UUID()
    var accountID: UUID?
    var to = ""
    var cc = ""
    var subject = ""
    var body = ""
    var inReplyTo: MessageID?
    var references: [MessageID] = []
    /// Kladden dette skrivevinduet er åpnet fra (slettes når e-posten sendes eller lagres på nytt)
    var draft: MailItem?
    /// Signaturen som står i teksten nå (nil = ikke satt inn ennå)
    var insertedSignature: String?
    /// «Fra» er allerede valgt (ikke bytt til «send fra»-kontoen igjen)
    var accountResolved = false

    /// Åpner en lagret kladd for videre redigering
    static func fromDraft(_ item: MailItem, _ message: Message?) -> ComposeContext {
        var c = ComposeContext(accountID: item.accountID)
        c.to = MailItem.all(item.info.toAddresses).map(\.address).joined(separator: ", ")
        c.cc = MailItem.all(item.info.ccAddresses).map(\.address).joined(separator: ", ")
        c.subject = item.info.subject ?? ""
        c.body = bodyText(message)
        c.draft = item
        c.insertedSignature = ""
        c.accountResolved = true
        return c
    }

    static func new(accountID: UUID?) -> ComposeContext {
        ComposeContext(accountID: accountID)
    }

    static func reply(_ item: MailItem, _ message: Message?, all: Bool) -> ComposeContext {
        var c = ComposeContext(accountID: item.accountID)
        c.to = item.replyAddress?.address ?? item.senderAddress
        if all {
            let others = (MailItem.all(item.info.toAddresses) + MailItem.all(item.info.ccAddresses))
                .map(\.address)
                .filter { $0.caseInsensitiveCompare(c.to) != .orderedSame }
            c.cc = others.joined(separator: ", ")
        }
        c.subject = prefixed("Sv: ", item.subject, skip: ["sv:", "re:", "svar:"])
        c.body = "\n\n" + quote(item, message)
        c.inReplyTo = item.info.messageId
        c.references = (item.info.references ?? []) + [item.info.messageId].compactMap { $0 }
        return c
    }

    static func forward(_ item: MailItem, _ message: Message?) -> ComposeContext {
        var c = ComposeContext(accountID: item.accountID)
        c.subject = prefixed("Vs: ", item.subject, skip: ["vs:", "fw:", "fwd:"])
        c.body = """


        ---------- Videresendt e-post ----------
        Fra: \(item.senderName) <\(item.senderAddress)>
        Dato: \(DateText.long.string(from: item.date))
        Emne: \(item.subject)

        \(bodyText(message))
        """
        return c
    }

    private static func prefixed(_ prefix: String, _ subject: String, skip: [String]) -> String {
        let lower = subject.lowercased()
        return skip.contains(where: { lower.hasPrefix($0) }) ? subject : prefix + subject
    }

    private static func bodyText(_ message: Message?) -> String {
        guard let message else { return "" }
        return message.textBody ?? message.htmlBody.map(HTMLText.plain) ?? ""
    }

    private static func quote(_ item: MailItem, _ message: Message?) -> String {
        let intro = "\(DateText.long.string(from: item.date)) skrev \(item.senderName):"
        let quoted = bodyText(message)
            .components(separatedBy: .newlines)
            .map { "> " + $0 }
            .joined(separator: "\n")
        return intro + "\n" + quoted
    }
}

struct ComposeView: View {
    @EnvironmentObject var mail: MailStore
    @EnvironmentObject var accounts: AccountStore
    @Environment(\.dismiss) private var dismiss

    @State private var context: ComposeContext
    @State private var showCc = false
    @State private var error: String?
    @State private var confirmCancel = false
    @FocusState private var focus: Field?

    private enum Field { case to, subject, body }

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
                if showCc {
                    field("Kopi") {
                        TextField("", text: $context.cc)
                            .keyboardType(.emailAddress)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                }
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
                            dismiss()
                        }
                        Button("Lagre kladd") {
                            if let account, let email = buildEmail(account) {
                                let old = context.draft
                                Task { await mail.saveDraft(email, from: account.id, replacing: old) }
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

    static func addresses(_ text: String) -> [String] {
        text.split(whereSeparator: { $0 == "," || $0 == ";" || $0 == " " || $0 == "\n" })
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "<> ")) }
            .filter { $0.contains("@") }
    }
}
