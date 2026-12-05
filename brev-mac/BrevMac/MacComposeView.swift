import SwiftUI
import SwiftMail
import UniformTypeIdentifiers

/// Skrivevindu (eget vindu per e-post, som i Apple Mail)
struct MacComposeView: View {
    let windowID: UUID
    /// Svaret står under e-posten i hovedvinduet, ikke i eget vindu (Tor 3.12.2026)
    var inline = false
    @Environment(\.openWindow) private var openWindow
    /// Sendt, lukket eller flyttet til eget vindu
    @State private var ferdig = false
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
    @State private var velgerFiler = false
    @State private var showBcc: Bool
    @State private var velgTidspunkt = false
    @State private var egetTidspunkt = SendLater.defaultCustom()
    /// Sending som venter på svar om manglende vedlegg (nil = send nå)
    @State private var mangler: (Bool, Date?)?
    /// Ugyldig mottakeradresse funnet før sending (Tor 2.12.2026)
    @State private var ugyldigAdresse: String?
    @State private var slipperFil = false
    /// Kontakten du endrer navn på fra forslagene (Tor 5.12.2026)
    @State private var endrerNavn: EmailAddress?

    private enum Field { case to, cc, bcc, subject, body }

    init(windowID: UUID, initial: ComposeContext, inline: Bool = false) {
        self.windowID = windowID
        self.inline = inline
        _context = State(initialValue: initial)
        _showCc = State(initialValue: !initial.cc.isEmpty || !initial.bcc.isEmpty)
        _showBcc = State(initialValue: !initial.bcc.isEmpty)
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
            if inline {
                inlineLinje
                Divider()
            }
            field("Til:") {
                adressefelt($context.to, .to)
                if !showCc || !showBcc {
                    Button(showCc ? "Bcc" : "Kopi/Bcc") {
                        if showCc { showBcc = true; focus = .bcc } else { showCc = true; focus = .cc }
                    }
                    .buttonStyle(.link)
                }
            }
            forslagsliste(for: .to, tekst: $context.to)
            if showCc {
                field("Kopi:") { adressefelt($context.cc, .cc) }
                forslagsliste(for: .cc, tekst: $context.cc)
            }
            if showBcc {
                field("Bcc:") { adressefelt($context.bcc, .bcc) }
                forslagsliste(for: .bcc, tekst: $context.bcc)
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
            if !context.attachments.isEmpty { vedleggsliste }
            if context.richText { MacFormatBar() }
            MacBodyEditor(text: $context.body, rich: context.richText, startFokus: !context.to.isEmpty) { context.richHTML = $0 }
                .focused($focus, equals: .body)
                .frame(minHeight: inline ? 220 : nil)
            if let hode = context.sitatHode, let sitat = context.sitat {
                Divider()
                SitatBlokk(hode: hode, tekst: sitat) {
                    context.sitatHode = nil; context.sitat = nil; context.sitatHTML = nil
                }
            }
        }
        .background(.background)
        // Byttes e-posten mens du skriver, tas svaret vare på og står der når du kommer tilbake
        .onDisappear {
            if inline && !ferdig { state.composeContexts[windowID] = context }
        }
        // Dra filer inn i vinduet for å legge dem ved (Tor 2.12.2026)
        .onDrop(of: [.fileURL], isTargeted: $slipperFil) { providers in
            for p in providers {
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    Task { @MainActor in leggVed([url]) }
                }
            }
            return true
        }
        .overlay {
            if slipperFil {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(Theme.accent, style: StrokeStyle(lineWidth: 3, dash: [8]))
                    .overlay(Label("Slipp for å legge ved", systemImage: "paperclip").font(.title3).foregroundStyle(Theme.accent))
                    .padding(6)
                    .allowsHitTesting(false)
            }
        }
        .fileImporter(isPresented: $velgerFiler, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { leggVed(urls) }
        }
        .navigationTitle(context.subject.isEmpty ? "Ny e-post" : context.subject)
        .modifier(BetingetVerktøylinje(vis: !inline) { verktøy })
        .sheet(isPresented: $velgTidspunkt) {
            VStack(alignment: .leading, spacing: 16) {
                Text("Send senere").font(.headline)
                DatePicker("Tidspunkt", selection: $egetTidspunkt, in: Date()...)
                    .datePickerStyle(.graphical)
                HStack {
                    Spacer()
                    Button("Avbryt", role: .cancel) { velgTidspunkt = false }.keyboardShortcut(.cancelAction)
                    Button("Send da") {
                        velgTidspunkt = false
                        send(at: egetTidspunkt)
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }
            .padding(20)
            .frame(width: 360)
        }
        .alert("Feil i adressen", isPresented: Binding(get: { ugyldigAdresse != nil }, set: { if !$0 { ugyldigAdresse = nil } }),
               presenting: ugyldigAdresse) { feil in
            if let riktig = AdresseSjekk.forslag(feil) {
                Button("Bruk \(riktig)") {
                    context.to = context.to.replacingOccurrences(of: feil, with: riktig)
                    context.cc = context.cc.replacingOccurrences(of: feil, with: riktig)
                    context.bcc = context.bcc.replacingOccurrences(of: feil, with: riktig)
                }
            }
            Button("Rett selv", role: .cancel) {}
        } message: { feil in
            Text(AdresseSjekk.forklaring(feil) + " E-posten er ikke sendt.")
        }
        .confirmationDialog("Du skriver om et vedlegg, men ingenting er lagt ved.",
                            isPresented: Binding(get: { mangler != nil }, set: { if !$0 { mangler = nil } }),
                            titleVisibility: .visible) {
            Button("Legg ved fil …") { mangler = nil; velgerFiler = true }
            Button("Send likevel") {
                let tid = mangler?.1
                mangler = nil
                send(at: tid, sjekket: true)
            }
            Button("Avbryt", role: .cancel) { mangler = nil }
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
        .sheet(item: $endrerNavn) { a in
            EndreNavnArk(adresse: a.address, navnNå: a.name)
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
                    .overlay(alignment: .trailing) {
                        // Synlig vei til «Endre navn», som på iPhone (Tor 5.12.2026)
                        Button {
                            endrerNavn = EmailAddress(name: kontakt.name.isEmpty ? nil : kontakt.name, address: kontakt.address)
                        } label: {
                            Image(systemName: "info.circle").foregroundStyle(Theme.accent)
                        }
                        .buttonStyle(.borderless)
                        .help("Endre navn")
                        .padding(.trailing, 16)
                    }
                    .contextMenu {
                        Button("Endre navn …") {
                            endrerNavn = EmailAddress(name: kontakt.name.isEmpty ? nil : kontakt.name, address: kontakt.address)
                        }
                        Button("Kopier adressen") { Utklipp.kopier(kontakt.address) }
                    }
                }
            }
            .padding(.vertical, 4)
            .padding(.leading, 70)
            .background(.background.secondary)
            Divider()
        }
    }

    /// Adressene som bobler, som på iPhone (Tor 4.12.2026). Retur og Tab velger det første forslaget.
    private func adressefelt(_ tekst: Binding<String>, _ felt: Field) -> some View {
        MottakerFelt(tekst: tekst, aktiv: focus == felt, fokuser: { focus = felt }) { utkast in
            TextField("", text: utkast)
                .focused($focus, equals: felt)
                .onSubmit {
                    if let første = forslag(for: tekst.wrappedValue).first {
                        tekst.wrappedValue = ContactDirectory.complete(tekst.wrappedValue, with: første)
                    } else {
                        tekst.wrappedValue = MottakerFelt<EmptyView>.normalisert(tekst.wrappedValue, ferdigstill: true)
                    }
                    focus = felt
                }
                .tabVelgerForslag(tekst, forslag: { forslag(for: $0) })
        }
    }

    private func forslag(for text: String) -> [ContactDirectory.Contact] {
        let already = Set((context.to + "," + context.cc + "," + context.bcc).split(whereSeparator: { ",; \n".contains($0) })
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
            bccRecipients: ComposeView.addresses(context.bcc).map { EmailAddress(address: $0) },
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

    private func send(at tid: Date? = nil, sjekket: Bool = false) {
        // Sjekk adressene før e-posten går i utboksen (Tor 2.12.2026)
        if let feil = AdresseSjekk.ugyldige(ComposeView.addresses(context.to + "," + context.cc + "," + context.bcc)).first {
            ugyldigAdresse = feil
            return
        }
        guard let account, let email = buildEmail(account) else { return }
        // Står det «vedlagt» uten vedlegg? Spør først (som på iPhone)
        if !sjekket, context.attachments.isEmpty,
           AttachmentHint.mentions(subject: context.subject, body: context.body, signature: context.insertedSignature) {
            mangler = (true, tid)
            return
        }
        mail.queueSend(email, from: account.id, context: context, at: tid)
        finish()
    }

    @ToolbarContentBuilder
    private var verktøy: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Button { close() } label: { Label("Lukk", systemImage: "xmark") }
                .keyboardShortcut("w")
                .help("Lukk (⌘W)")
        }
        // Send senere: serveren sender til valgt tid, også når Macen er av (som på iPhone)
        ToolbarItem(placement: .primaryAction) { sendSenereMeny }
        ToolbarItem(placement: .primaryAction) { formatValg }
        ToolbarItem(placement: .primaryAction) { vedleggKnapp }
        ToolbarSpacer(.fixed)
        if context.replyItem != nil {
            ToolbarItem(placement: .primaryAction) { sendOgArkiverKnapp }
        }
        ToolbarItem(placement: .primaryAction) { sendKnapp }
    }

    /// Svar inne i e-posten, under samtalen, som i Gmail (Tor 3.12.2026): knappene står i en linje øverst i svaret
    private var inlineLinje: some View {
        HStack(spacing: 10) {
            Button { close() } label: { Label("Lukk", systemImage: "xmark") }
                .labelStyle(.iconOnly)
                .help("Lukk svaret")
            Text(context.subject.isEmpty ? "Svar" : context.subject)
                .font(.headline)
                .lineLimit(1)
            Spacer()
            Button { popUt() } label: { Label("Åpne i eget vindu", systemImage: "arrow.up.forward.square") }
                .labelStyle(.iconOnly)
                .help("Åpne svaret i eget vindu")
            sendSenereMeny.labelStyle(.iconOnly).fixedSize()
            formatValg.labelStyle(.iconOnly)
            vedleggKnapp.labelStyle(.iconOnly)
            if context.replyItem != nil { sendOgArkiverKnapp }
            sendKnapp
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private var sendSenereMeny: some View {
        Menu {
            Section("Send senere") {
                ForEach(SendLater.choices(), id: \.date) { valg in
                    Button { send(at: valg.date) } label: { Label(valg.title, systemImage: valg.icon) }
                }
                Button("Velg tidspunkt …") { velgTidspunkt = true }
            }
            // Påminn meg hvis ingen svarer (Tor 2.12.2026). Velges før du sender.
            Section("Påminn meg hvis ingen svarer") {
                ForEach(OppfolgingStore.choices(), id: \.date) { valg in
                    Toggle(valg.title, isOn: Binding(
                        get: { context.followUp.map { Calendar.current.isDate($0, inSameDayAs: valg.date) } ?? false },
                        set: { context.followUp = $0 ? valg.date : nil }))
                }
            }
            if context.replyItem != nil {
                Section {
                    Button("Send og arkiver") {
                        context.archiveAfterSend = true
                        send()
                    }
                }
            }
        } label: {
            Label("Send senere", systemImage: context.followUp != nil ? "bell.badge" : "clock")
        }
        .disabled(!canSend)
        .help("Send senere")
    }

    private var formatValg: some View {
        Toggle(isOn: Binding(get: { context.richText }, set: {
            context.richText = $0
            if !$0 { context.richHTML = nil }
        })) {
            Label("Formatering", systemImage: "textformat")
        }
        .toggleStyle(.button)
        .help("Formatering: fet, kursiv og understreket (⌘B, ⌘I, ⌘U). Av = ren tekst.")
    }

    private var vedleggKnapp: some View {
        Button { velgerFiler = true } label: { Label("Legg ved", systemImage: "paperclip") }
            .keyboardShortcut("a", modifiers: [.command, .shift])
            .help("Legg ved filer (⇧⌘A) – eller dra dem inn i vinduet")
    }

    /// Send og arkiver som egen, stor knapp ved siden av Send når du svarer (Tor 3.12.2026)
    private var sendOgArkiverKnapp: some View {
        Button {
            context.archiveAfterSend = true
            send()
        } label: {
            Label("Send og arkiver", systemImage: "archivebox.fill")
                .labelStyle(.titleAndIcon)
                .padding(.horizontal, 6)
        }
        .buttonStyle(.glassProminent)
        .tint(Theme.archive)
        .keyboardShortcut(.return, modifiers: [.command, .option])
        .disabled(!canSend)
        .help("Send og arkiver e-posten du svarer på (⌥⌘↩)")
    }

    private var sendKnapp: some View {
        // Send helt til høyre, tydelig og i appens farge (Tor 2.12.2026)
        Button { send() } label: {
            Label("Send", systemImage: "paperplane.fill")
                .labelStyle(.titleAndIcon)
                .padding(.horizontal, 6)
        }
        .buttonStyle(.glassProminent)
        .tint(Theme.accent)
        .keyboardShortcut(.return, modifiers: [.command, .shift])
        .disabled(!canSend)
        .help("Send (⇧⌘↩)")
    }

    private func close() {
        if hasContent { confirmClose = true } else { finish() }
    }

    /// Flytter svaret fra hovedvinduet til eget skrivevindu, med det du har skrevet
    private func popUt() {
        ferdig = true
        state.composeContexts[windowID] = context
        if state.inlineSvar?.id == windowID { state.inlineSvar = nil }
        openWindow(id: "compose", value: windowID)
    }

    private func finish() {
        ferdig = true
        // Sendt, slettet eller lagret: kladden på Macen trengs ikke lenger (lagret kladd ligger i køen til den er på serveren)
        if !keepLocal { LocalDrafts.remove(context.draftKey) }
        // Lukk vinduet først. Før ble innholdet fjernet først, og da sto et tomt vindu igjen (Tor 2.12.2026).
        if inline {
            if state.inlineSvar?.id == windowID {
                withAnimation(.snappy) { state.inlineSvar = nil }
            }
        } else {
            dismissWindow(id: "compose", value: windowID)
        }
        let id = windowID
        let state = state
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(300))
            state.composeContexts[id] = nil
        }
    }

    private var vedleggsliste: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(context.attachments.enumerated()), id: \.offset) { index, fil in
                    HStack(spacing: 6) {
                        Image(systemName: "doc")
                        Text(fil.filename).lineLimit(1)
                        Text(ByteCountFormatter.string(fromByteCount: Int64(fil.data.count), countStyle: .file))
                            .foregroundStyle(.secondary)
                        Button {
                            context.attachments.remove(at: index)
                        } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.borderless)
                        .help("Fjern vedlegget")
                    }
                    .font(.callout)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(.quaternary, in: Capsule())
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .overlay(alignment: .bottom) { Divider() }
    }

    private func leggVed(_ urls: [URL]) {
        for url in urls {
            let tilgang = url.startAccessingSecurityScopedResource()
            defer { if tilgang { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else { continue }
            let type = UTType(filenameExtension: url.pathExtension)
            context.attachments.append(Attachment(filename: url.lastPathComponent,
                                                  mimeType: type?.preferredMIMEType ?? "application/octet-stream",
                                                  data: data))
        }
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


private extension View {
    /// Tab velger det øverste forslaget fra kontaktene, som i Mail (Tor 3.12.2026).
    /// Uten forslag går Tab videre til neste felt som vanlig.
    func tabVelgerForslag(_ tekst: Binding<String>, forslag: @escaping (String) -> [ContactDirectory.Contact]) -> some View {
        onKeyPress(.tab) {
            guard let første = forslag(tekst.wrappedValue).first else { return .ignored }
            tekst.wrappedValue = ContactDirectory.complete(tekst.wrappedValue, with: første)
            return .handled
        }
    }
}
