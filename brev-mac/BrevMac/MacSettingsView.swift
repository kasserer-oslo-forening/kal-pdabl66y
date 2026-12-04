import SwiftUI

/// Brev → Innstillinger (⌘,), med faner som i Apple Mail
struct MacSettingsView: View {
    var body: some View {
        TabView {
            Tab("Kontoer", systemImage: "at") { AccountsPane() }
            Tab("Generelt", systemImage: "gearshape") { GeneralPane() }
            Tab("Signatur", systemImage: "signature") { SignaturePane() }
            Tab("Hurtigtaster", systemImage: "keyboard") { HurtigtasterPane() }
            Tab("Regler", systemImage: "wand.and.stars") { MacRulesPane() }
            Tab("Filtre", systemImage: "line.3.horizontal.decrease.circle") { MacFiltersPane() }
            Tab("Gjøreliste", systemImage: "checklist") { GjorelisteInnloggingView().formStyle(.grouped) }
        }
        .frame(width: 720, height: 520)
    }
}

// MARK: Generelt

private struct GeneralPane: View {
    @AppStorage(Nettleser.nokkel) private var lenkerIBrev = true
    @AppStorage(NesteGjoremalStore.visKey) private var visNesteGjoremal = true
    @EnvironmentObject var settings: SettingsStore
    @ObservedObject private var notifications = NotificationManager.shared

    var body: some View {
        Form {
            Picker("Utseende", selection: $settings.appearance) {
                Text("Automatisk").tag("system")
                Text("Lys").tag("light")
                Text("Mørk").tag("dark")
            }
            Toggle("Merk som lest når jeg velger en e-post", isOn: $settings.markReadOnOpen)
            Toggle("Åpne lenker i Brev (eget vindu, innloggingen huskes)", isOn: $lenkerIBrev)
            Toggle("Vis ett gjøremål øverst i innboksen", isOn: $visNesteGjoremal)
            Picker("Angre sending", selection: $settings.undoSendSeconds) {
                Text("Av").tag(0)
                Text("5 sekunder").tag(5)
                Text("10 sekunder").tag(10)
                Text("20 sekunder").tag(20)
                Text("30 sekunder").tag(30)
            }
            Section("Varsler") {
                Toggle("Antall uleste på ikonet i Dock", isOn: $settings.badgeUnread)
                if !notifications.authorized {
                    Button("Slå på varsler for Brev") { Task { await notifications.requestPermission() } }
                }
                Text("Varsel om ny e-post slås på per konto under Kontoer. Brev sjekker hvert 2. minutt mens appen er åpen.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                TextField("Fiken-adressen til NLF Oslo", text: $settings.fikenAddress)
                    .autocorrectionDisabled()
            } header: {
                Text("Fiken")
            } footer: {
                Text("Høyreklikk en faktura → Send til Fiken, eller trykk Fiken-knappen over e-posten. Brev videresender e-posten med vedleggene til denne adressen.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                // Samme valg som på iPhone (Tor 3.12.2026)
                Toggle("Gjør handlingen med en gang", isOn: $settings.directSwipe)
                Picker(settings.directSwipe ? "Mot venstre" : "Mot venstre (helt over)", selection: $settings.swipeLeftFirst) { swipeOptions }
                if !settings.directSwipe {
                    Picker("Mot venstre (ekstra knapp)", selection: $settings.swipeLeftSecond) { swipeOptions }
                }
                Picker(settings.directSwipe ? "Mot høyre" : "Mot høyre (helt over)", selection: $settings.swipeRightFirst) { swipeOptions }
                if !settings.directSwipe {
                    Picker("Mot høyre (ekstra knapp)", selection: $settings.swipeRightSecond) { swipeOptions }
                }
            } header: {
                Text("Sveip på styreflaten")
            } footer: {
                Text(settings.directSwipe
                     ? "Handlingen skjer idet du slipper, uten knapper i mellom."
                     : "Sveiper du helt over, skjer handlingen med en gang. Sveiper du litt, ser du begge knappene.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .task { await notifications.refreshStatus() }
    }

    @ViewBuilder private var swipeOptions: some View {
        ForEach([SwipeAction.none, .archive, .trash, .toggleRead, .flag, .snooze]) { Text($0.title).tag($0) }
    }
}

// MARK: Signatur

private struct SignaturePane: View {
    @EnvironmentObject var accounts: AccountStore

    var body: some View {
        Form {
            ForEach(accounts.accounts) { account in
                Section(account.label.isEmpty ? account.email : account.label) {
                    SignatureField(account: account)
                }
            }
            Text("Signaturen settes inn nederst i nye e-poster og over sitatet når du svarer.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
    }
}

private struct SignatureField: View {
    let account: Account
    @EnvironmentObject var accounts: AccountStore
    @State private var text = ""

    var body: some View {
        TextEditor(text: $text)
            .frame(minHeight: 70)
            .onAppear { text = account.signature ?? "" }
            .onChange(of: text) { _, new in
                guard var updated = accounts.account(account.id) else { return }
                updated.signature = new.isEmpty ? nil : new
                accounts.upsert(updated)
            }
    }
}

// MARK: Kontoer

private struct AccountsPane: View {
    @EnvironmentObject var accounts: AccountStore
    @EnvironmentObject var mail: MailStore
    @State private var selected: UUID?
    @State private var draft: Account?

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                List(selection: $selected) {
                    ForEach(accounts.accounts) { acc in
                        HStack {
                            Circle().fill(acc.isPaused ? Color.gray : acc.color).frame(width: 10, height: 10)
                            VStack(alignment: .leading) {
                                Text(acc.label)
                                Text(acc.isPaused ? "Pauset" : acc.email).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .tag(acc.id)
                    }
                }
                HStack(spacing: 0) {
                    Menu {
                        Button("sparhell.no") { add(.sparhell()) }
                        Button("Gmail") { add(.gmail()) }
                        Button("Annen IMAP-konto") { add(.blank()) }
                    } label: { Image(systemName: "plus") }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .padding(6)
                    Button {
                        if let id = selected, let acc = accounts.account(id) {
                            accounts.delete(acc)
                            mail.reset(acc.id)
                            selected = nil
                        }
                    } label: { Image(systemName: "minus") }
                    .buttonStyle(.borderless)
                    .disabled(selected == nil)
                    .padding(6)
                    Spacer()
                }
            }
            .frame(minWidth: 200, maxWidth: 240)

            Group {
                if let draft {
                    MacAccountEditor(account: draft, isNew: true) { self.draft = nil; selected = draft.id }
                        .id(draft.id)
                } else if let id = selected, let acc = accounts.account(id) {
                    MacAccountEditor(account: acc, isNew: false) {}
                        .id(acc.id)
                } else {
                    ContentUnavailableView("Velg en konto", systemImage: "at",
                                           description: Text("Eller legg til en med +."))
                }
            }
            .frame(minWidth: 420, maxWidth: .infinity)
        }
    }

    private func add(_ account: Account) {
        selected = nil
        draft = account
    }
}

private struct MacAccountEditor: View {
    @EnvironmentObject var accounts: AccountStore
    @EnvironmentObject var mail: MailStore
    @EnvironmentObject var settings: SettingsStore
    @State private var account: Account
    @State private var password: String
    @State private var status: String?
    @State private var working = false
    let isNew: Bool
    let onSaved: () -> Void

    init(account: Account, isNew: Bool, onSaved: @escaping () -> Void) {
        _account = State(initialValue: account)
        _password = State(initialValue: Keychain.password(for: account.id) ?? "")
        self.isNew = isNew
        self.onSaved = onSaved
    }

    var body: some View {
        Form {
            Section("Konto") {
                TextField("Kort navn", text: $account.label)
                TextField("Ditt navn (avsender)", text: $account.displayName)
                TextField("E-postadresse", text: $account.email)
                    .onChange(of: account.email) { old, new in
                        if account.username.isEmpty || account.username == old { account.username = new }
                    }
                Picker("Farge", selection: $account.colorIndex) {
                    ForEach(Theme.accountColors.indices, id: \.self) { i in
                        Image(systemName: "circle.fill").foregroundStyle(Theme.accountColors[i]).tag(i)
                    }
                }
            }

            if account.usesGoogleLogin {
                Section("Innlogging") {
                    HStack {
                        Text(password.isEmpty ? "Ikke logget inn" : "Logget inn")
                            .foregroundStyle(password.isEmpty ? .secondary : .primary)
                        Spacer()
                        Button(password.isEmpty ? "Logg inn med Google" : "Logg inn på nytt") {
                            Task { await signIn() }
                        }
                        .disabled(working)
                    }
                }
            } else {
                Section("Innlogging") {
                    TextField("Brukernavn", text: $account.username)
                    SecureField("Passord", text: $password)
                }
                Section("Servere") {
                    TextField("IMAP-server", text: $account.imapHost)
                    TextField("IMAP-port", value: $account.imapPort, format: .number.grouping(.never))
                    TextField("SMTP-server", text: $account.smtpHost)
                    TextField("SMTP-port", value: $account.smtpPort, format: .number.grouping(.never))
                }
            }

            Section("Innboks og sending") {
                Toggle("Vis alt fra innboksen (av = skjul bare dubletter)", isOn: Binding(
                    get: { !account.inboxHidden },
                    set: { account.hideInbox = $0 ? nil : true }))
                Picker("Svar og send fra", selection: $account.sendFromID) {
                    Text("Denne kontoen").tag(UUID?.none)
                    ForEach(accounts.accounts.filter { $0.id != account.id }) { other in
                        Text(other.email).tag(UUID?.some(other.id))
                    }
                }
                Toggle("Pause kontoen", isOn: Binding(
                    get: { account.isPaused },
                    set: { account.paused = $0 ? true : nil }))
                Toggle("Varsle om ny e-post", isOn: Binding(
                    get: { settings.notify(for: account.id).enabled },
                    set: { on in
                        var n = settings.notify(for: account.id)
                        n.enabled = on
                        settings.setNotify(n, for: account.id)
                        if on { Task { await NotificationManager.shared.requestPermission() } }
                    }))
            }

            Section {
                HStack {
                    if let status { Text(status).font(.callout) }
                    Spacer()
                    if working { ProgressView().controlSize(.small) }
                    Button("Test tilkobling") { Task { await test() } }
                        .disabled(working || !isComplete)
                    Button(isNew ? "Legg til" : "Lagre") { save() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(!isComplete)
                }
            }
        }
        .formStyle(.grouped)
    }

    private var isComplete: Bool {
        !account.email.isEmpty && !account.username.isEmpty && !password.isEmpty
            && !account.imapHost.isEmpty && !account.smtpHost.isEmpty
    }

    private func save() {
        if account.label.isEmpty { account.label = account.email }
        Keychain.setPassword(password, for: account.id)
        let wasPaused = accounts.account(account.id)?.isPaused ?? false
        accounts.upsert(account)
        mail.reset(account.id)
        if account.isPaused { mail.pause(account.id) }
        if account.inboxHidden { mail.hideInbox(account.id) }
        if !account.isPaused || wasPaused { Task { await mail.refresh() } }
        status = "Lagret."
        onSaved()
    }

    private func signIn() async {
        working = true
        defer { working = false }
        do {
            let result = try await GoogleAuth.signIn(hint: account.email)
            account.email = result.email
            account.username = result.email
            password = result.refreshToken
            Keychain.setPassword(result.refreshToken, for: account.id)
            await GoogleAuth.shared.remember(result, for: account.id)
            status = "Logget inn som \(result.email). Trykk Lagre."
        } catch GoogleAuthError.cancelled {
        } catch {
            status = MailStore.describe(error)
        }
    }

    private func test() async {
        working = true
        defer { working = false }
        Keychain.setPassword(password, for: account.id)
        do {
            let count = try await MailService(account: account).testConnection()
            status = "Virker: \(count) e-poster i innboksen, og sending er godkjent."
        } catch {
            status = MailStore.describe(error)
        }
    }
}
