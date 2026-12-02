import SwiftUI
import SwiftMail

/// Skrivevindu (eget vindu per e-post, som i Apple Mail)
struct MacComposeView: View {
    let windowID: UUID
    @EnvironmentObject var mail: MailStore
    @EnvironmentObject var accounts: AccountStore
    @EnvironmentObject var state: MacState
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var context: ComposeContext
    @State private var showCc: Bool
    @State private var confirmClose = false
    /// «Lagre kladd» er trykket: kladden på Macen skal ikke slettes når vinduet lukkes
    @State private var keepLocal = false
    @FocusState private var focus: Field?
    /// Adresseforslag mens du skriver, som på iPhone (Tor 2.12.2026)
    @ObservedObject private var directory = ContactDirectory.shared
    @State private var history: [(name: String, address: String)] = []

    private enum Field { case to, cc, subject, body }

    init(windowID: UUID, initial: ComposeContext) {
        self.windowID = windowID
        _context = State(initialValue: initial)
        _showCc = State(initialValue: !initial.cc.isEmpty)
    }

    private var account: Account? {
        context.accountID.flatMap { accounts.account($0) } ?? accounts.active.first
    }

    private var canSend: Bool {
        account != nil && !ComposeView.addresses(context.to).isEmpty
    }

    private var hasContent: Bool {
        let body = context.body.replacingOccurrences(of: context.insertedSignature ?? "", with: "")
        return !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !context.subject.isEmpty || !context.to.isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            field("Til:") {
                TextField("", text: $context.to).focused($focus, equals: .to)
                    .onSubmit {
                        // Retur velger det første forslaget
                        if let første = forslag(for: context.to).first {
                            context.to = ContactDirectory.complete(context.to, with: første)
                        }
                    }
                if !showCc { Button("Kopi") { showCc = true }.buttonStyle(.link) }
            }
            forslagsliste(for: .to, tekst: $context.to)
            if showCc {
                field("Kopi:") { TextField("", text: $context.cc).focused($focus, equals: .cc) }
                forslagsliste(for: .cc, tekst: $context.cc)
            }
            field("Emne:") { TextField("", text: $context.subject).focused($focus, equals: .subject) }
            if accounts.active.count > 1 {
                field("Fra:") {
                    Picker("", selection: Binding(
                        get: { account?.id ?? UUID() },
                        set: { context.accountID = $0; applySignature() })
                    ) {
                        ForEach(accounts.active) { acc in
                            Text("\(acc.displayName) <\(acc.email)>").tag(acc.id)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                    Spacer()
                }
            }
            TextEditor(text: $context.body)
                .font(.body)
                .focused($focus, equals: .body)
                .scrollContentBackground(.hidden)
                .padding(12)
        }
        .background(.background)
        .navigationTitle(context.subject.isEmpty ? "Ny e-post" : context.subject)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button { send() } label: {
                    Label("Send", systemImage: "paperplane.fill")
                }
                .keyboardShortcut(.return, modifiers: [.command, .shift])
                .disabled(!canSend)
                .help("Send (⇧⌘↩)")
            }
            ToolbarItem(placement: .cancellationAction) {
                Button { close() } label: { Label("Lukk", systemImage: "xmark") }
                    .keyboardShortcut("w")
                    .help("Lukk (⌘W)")
            }
        }
        .confirmationDialog("Vil du lagre kladden?", isPresented: $confirmClose) {
            Button("Lagre kladd") {
                if let account, let email = buildEmail(account) {
                    let old = context.serverDraft
                    let key = context.draftKey
                    LocalDrafts.save(LocalDraft(context))
                    keepLocal = true
                    Task { await mail.saveDraft(email, from: account.id, replacing: old, localKey: key) }
                }
                finish()
            }
            Button("Slett", role: .destructive) {
                if let old = context.serverDraft { Task { await mail.deleteDraft(old) } }
                finish()
            }
            Button("Fortsett å skrive", role: .cancel) {}
        }
        // Kladden lagres på Macen 1,5 sekunder etter at du sluttet å skrive (som på iPhone, fra 0.7).
        // Lukkes Brev eller krasjer Macen, åpnes skrivevinduet igjen neste gang.
        .task(id: "\(context.to)|\(context.cc)|\(context.subject)|\(context.body)|\(context.accountID?.uuidString ?? "")") {
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled, hasContent else { return }
            LocalDrafts.save(LocalDraft(context))
        }
        .onAppear {
            if !context.accountResolved {
                context.accountID = accounts.sendingAccount(for: context.accountID)?.id
                context.accountResolved = true
            }
            if context.insertedSignature == nil { applySignature() }
            focus = context.to.isEmpty ? .to : .body
        }
        .task {
            history = mail.peopleHistory()
            await directory.refresh(accounts: accounts.active)
        }
    }

    @ViewBuilder
    private func forslagsliste(for felt: Field, tekst: Binding<String>) -> some View {
        let treff = focus == felt ? forslag(for: tekst.wrappedValue) : []
        if !treff.isEmpty {
            VStack(spacing: 0) {
                ForEach(treff.prefix(6), id: \.address) { kontakt in
                    Button {
                        tekst.wrappedValue = ContactDirectory.complete(tekst.wrappedValue, with: kontakt)
                    } label: {
                        HStack(spacing: 10) {
                            Avatar(name: kontakt.name.isEmpty ? kontakt.address : kontakt.name, key: kontakt.address, size: 26)
                            Text(kontakt.name.isEmpty ? kontakt.address : kontakt.name).fontWeight(.medium)
                            if !kontakt.name.isEmpty { Text(kontakt.address).foregroundStyle(.secondary) }
                            Spacer()
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 5)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 4)
            .padding(.leading, 70)
            .background(.background.secondary)
            Divider()
        }
    }

    private func forslag(for text: String) -> [ContactDirectory.Contact] {
        let already = Set((context.to + "," + context.cc).split(whereSeparator: { ",; \n".contains($0) })
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "<> ")).lowercased() }
            .filter { $0.contains("@") })
        return directory.suggestions(for: text, history: history, exclude: already)
    }

    private func field<Content: View>(_ label: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(label).foregroundStyle(.secondary).frame(width: 46, alignment: .trailing)
                content().textFieldStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            Divider()
        }
    }

    private func applySignature() {
        let text = account?.signature?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let block = text.isEmpty ? "" : "\n\n-- \n" + text
        if let old = context.insertedSignature, !old.isEmpty, let range = context.body.range(of: old) {
            context.body.replaceSubrange(range, with: block)
        } else if context.insertedSignature == nil || (context.insertedSignature == "" && context.draft == nil) {
            context.body = block + context.body
        }
        context.insertedSignature = block
    }

    private func buildEmail(_ account: Account) -> Email? {
        var email = Email(
            sender: EmailAddress(name: account.displayName.isEmpty ? nil : account.displayName, address: account.email),
            recipients: ComposeView.addresses(context.to).map { EmailAddress(address: $0) },
            ccRecipients: ComposeView.addresses(context.cc).map { EmailAddress(address: $0) },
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

    private func send() {
        guard let account, let email = buildEmail(account) else { return }
        mail.queueSend(email, from: account.id, context: context)
        finish()
    }

    private func close() {
        if hasContent { confirmClose = true } else { finish() }
    }

    private func finish() {
        // Sendt, slettet eller lagret: kladden på Macen trengs ikke lenger (lagret kladd ligger i køen til den er på serveren)
        if !keepLocal { LocalDrafts.remove(context.draftKey) }
        state.composeContexts[windowID] = nil
        dismissWindow()
    }
}

/// Adresser skrevet med komma, semikolon eller mellomrom
enum ComposeView {
    static func addresses(_ text: String) -> [String] {
        text.split(whereSeparator: { $0 == "," || $0 == ";" || $0 == " " || $0 == "\n" })
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "<> ")) }
            .filter { $0.contains("@") }
    }
}
