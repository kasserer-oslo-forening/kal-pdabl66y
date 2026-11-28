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
    @State private var sending = false
    @State private var error: String?
    /// Signaturen som står i teksten nå (så den kan byttes når «Fra» endres)
    @State private var insertedSignature: String?
    @FocusState private var focus: Field?

    private enum Field { case to, subject, body }

    init(context: ComposeContext) {
        _context = State(initialValue: context)
        _showCc = State(initialValue: !context.cc.isEmpty)
    }

    private var account: Account? {
        context.accountID.flatMap { accounts.account($0) } ?? accounts.accounts.first
    }

    private var canSend: Bool {
        account != nil && !Self.addresses(context.to).isEmpty && !sending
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
                if accounts.accounts.count > 1 {
                    field("Fra") {
                        Picker("Fra", selection: Binding(
                            get: { account?.id ?? UUID() },
                            set: { context.accountID = $0 })
                        ) {
                            ForEach(accounts.accounts) { acc in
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
                    Button("Avbryt") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if sending {
                        ProgressView()
                    } else {
                        Button { Task { await send() } } label: {
                            Image(systemName: "paperplane.fill")
                        }
                        .disabled(!canSend)
                    }
                }
            }
            .onAppear {
                if insertedSignature == nil { applySignature() }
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
        if let old = insertedSignature, !old.isEmpty, let range = context.body.range(of: old) {
            context.body.replaceSubrange(range, with: block)
        } else if insertedSignature == nil || insertedSignature == "" {
            context.body = block + context.body
        }
        insertedSignature = block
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

    private func send() async {
        guard let account else { return }
        sending = true
        defer { sending = false }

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

        do {
            try await mail.send(email, from: account.id)
            dismiss()
        } catch {
            self.error = MailStore.describe(error)
        }
    }

    static func addresses(_ text: String) -> [String] {
        text.split(whereSeparator: { $0 == "," || $0 == ";" || $0 == " " || $0 == "\n" })
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "<> ")) }
            .filter { $0.contains("@") }
    }
}
