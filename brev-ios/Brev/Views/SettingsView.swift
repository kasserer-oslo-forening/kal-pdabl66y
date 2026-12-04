import SwiftUI

struct SettingsView: View {
    @AppStorage(Nettleser.nokkel) private var lenkerIBrev = true
    @AppStorage(NesteGjoremalStore.visKey) private var visNesteGjoremal = true
    @EnvironmentObject var accounts: AccountStore
    @EnvironmentObject var mail: MailStore
    @EnvironmentObject var settings: SettingsStore
    @AppStorage(Theme.darkStyleKey) private var darkStyle = Theme.DarkStyle.spark.rawValue
    @AppStorage(Theme.fontStyleKey) private var fontStyle = Theme.FontStyle.spark.rawValue
    @EnvironmentObject var calendar: CalendarStore
    @Environment(\.dismiss) private var dismiss
    @State private var adding: Account?

    private func setPaused(_ acc: Account, _ paused: Bool) {
        accounts.setPaused(acc.id, paused)
        if paused {
            mail.pause(acc.id)
        } else {
            Task { await mail.refresh() }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Kontoer") {
                    ForEach(accounts.accounts) { acc in
                        NavigationLink {
                            AccountEditView(account: acc, isNew: false)
                        } label: {
                            HStack(spacing: 12) {
                                Circle().fill(acc.isPaused ? Color(.systemGray3) : acc.color).frame(width: 12, height: 12)
                                VStack(alignment: .leading) {
                                    Text(acc.label).foregroundStyle(acc.isPaused ? .secondary : .primary)
                                    Text(acc.email).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if acc.isPaused {
                                    Text("Pauset").font(.subheadline).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .swipeActions(edge: .leading) {
                            Button {
                                setPaused(acc, !acc.isPaused)
                            } label: {
                                Label(acc.isPaused ? "Fortsett" : "Pause",
                                      systemImage: acc.isPaused ? "play.fill" : "pause.fill")
                            }
                            .tint(acc.isPaused ? .green : .orange)
                        }
                    }
                    .onDelete { offsets in
                        for i in offsets {
                            let acc = accounts.accounts[i]
                            accounts.delete(acc)
                            mail.reset(acc.id)
                        }
                    }
                    .onMove { accounts.move(from: $0, to: $1) }

                    Menu {
                        Button("sparhell.no") { adding = .sparhell() }
                        Button("Gmail") { adding = .gmail() }
                        Button("Annen IMAP-konto") { adding = .blank() }
                    } label: {
                        Label("Legg til konto", systemImage: "plus.circle.fill")
                    }
                }

                Section {
                    NavigationLink {
                        SignaturesView()
                    } label: {
                        Label("Signatur", systemImage: "signature")
                    }
                    Picker(selection: $settings.undoSendSeconds) {
                        Text("Av").tag(0)
                        Text("5 sekunder").tag(5)
                        Text("10 sekunder").tag(10)
                        Text("20 sekunder").tag(20)
                        Text("30 sekunder").tag(30)
                    } label: {
                        Label("Angre sending", systemImage: "arrow.uturn.backward")
                    }
                } header: {
                    Text("Skrive")
                } footer: {
                    Text("Etter at du trykker send, holdes e-posten igjen så lenge, så du kan angre nederst på skjermen.")
                }

                Section {
                    Toggle("Merk som lest når jeg åpner", isOn: $settings.markReadOnOpen)
                    Toggle("Åpne lenker i Brev", isOn: $lenkerIBrev)
                    Picker("Etter arkiver/slett", selection: $settings.afterAction) {
                        ForEach(AfterAction.allCases) { Text($0.title).tag($0) }
                    }
                } header: {
                    Text("Lesing")
                } footer: {
                    Text("Langt trykk på en e-post lar deg titte på den uten at den blir merket som lest – uansett hva som er valgt her.")
                }

                Section {
                    Toggle("Gjør handlingen med en gang", isOn: $settings.directSwipe)
                    if settings.directSwipe {
                        swipePicker("Sveip mot venstre", $settings.swipeLeftFirst)
                        swipePicker("Sveip mot høyre", $settings.swipeRightFirst)
                    } else {
                        swipePicker("Mot venstre (helt over)", $settings.swipeLeftFirst)
                        swipePicker("Mot venstre (ekstra knapp)", $settings.swipeLeftSecond)
                        swipePicker("Mot høyre (helt over)", $settings.swipeRightFirst)
                        swipePicker("Mot høyre (ekstra knapp)", $settings.swipeRightSecond)
                    }
                } header: {
                    Text("Sveip")
                } footer: {
                    if settings.directSwipe {
                        Text("Et kort sveip holder – når fargen blir sterk, skjer handlingen idet du slipper. Ingen knapper.")
                    } else {
                        Text("Sveiper du helt over, skjer handlingen med en gang. Sveiper du litt, ser du begge knappene.")
                    }
                }

                Section {
                    Toggle("Foreslå hendelser fra e-post", isOn: $settings.suggestEvents)
                    NavigationLink {
                        CalendarSettingsView()
                    } label: {
                        Text("Kalendere")
                    }
                } header: {
                    Text("Kalender")
                } footer: {
                    Text("Brev leser e-posten på telefonen (ingenting sendes noe sted) og foreslår en kalenderhendelse når noen foreslår et møte, en avtale eller en dato.")
                }

                Section {
                    AppearancePicker()
                    if settings.appearance != "light" {
                        Picker("Mørk modus", selection: $darkStyle) {
                            ForEach(Theme.DarkStyle.allCases) { style in
                                Text(style.title).tag(style.rawValue)
                            }
                        }
                    }
                    Picker("Skrift", selection: $fontStyle) {
                        ForEach(Theme.FontStyle.allCases) { style in
                            Text(style.title)
                                .fontDesign(style.design)
                                .fontWeight(style.subjectWeight)
                                .tag(style.rawValue)
                        }
                    }
                    .pickerStyle(.navigationLink)
                } header: {
                    Text("Utseende")
                }

                Section {
                    NavigationLink {
                        NotificationSettingsView()
                    } label: {
                        Label("Varsler", systemImage: "bell.badge")
                    }
                    NavigationLink {
                        WeatherSettingsView()
                    } label: {
                        LabeledContent {
                            Text(settings.showWeather ? "Yr" : "Av")
                        } label: {
                            Label("Vær", systemImage: "cloud.sun")
                        }
                    }
                }

                Section {
                    NavigationLink {
                        GjorelisteInnloggingView()
                    } label: {
                        LabeledContent("Gjøreliste-konto", value: GjorelisteInnlogging.innloggetSom ?? "Ikke logget inn")
                    }
                    Toggle("Ett gjøremål øverst i innboksen", isOn: $visNesteGjoremal)
                    Toggle("Foreslå gjøremål fra e-post", isOn: $settings.suggestTasks)
                } header: {
                    Text("Gjøremål")
                } footer: {
                    Text("Gjøremålet øverst velges ut fra fristene dine, tiden på døgnet og hvor mye du har gjort i dag – det viktigste, en kjapp start eller mest igjen for minst tid. Trykk for å åpne det i Gjøreliste, på sirkelen for å huke det av. Forslag fra e-post er eksperimentelt. Brev leser nye e-poster på telefonen og foreslår et gjøremål når noen ber deg om noe. Forslaget lagres i gjørelista som et forslag du godkjenner, endrer eller avviser. Du kan alltid lage et gjøremål selv fra en e-post (hold inne, eller menyen i e-posten).")
                }

                Section {
                    TextField("Fiken-adressen til NLF Oslo", text: $settings.fikenAddress)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("Fiken")
                } footer: {
                    Text("Når adressen er fylt inn, får fakturaer med PDF en knapp «Send til Fiken» i innboksen og i e-posten. Brev videresender e-posten med vedleggene til denne adressen.")
                }

                Section {
                    Toggle("Samle samtaler", isOn: $settings.groupThreads)
                } footer: {
                    Text("Svar på samme e-post vises som én rad i lista, med antallet ved datoen. Sveip arkiverer eller sletter hele samtalen.")
                }

                Section {
                    Picker("Søk", selection: $settings.searchPlacement) {
                        ForEach(SearchPlacement.allCases) { Text($0.label).tag($0) }
                    }
                } header: {
                    Text("Søk")
                } footer: {
                    Text("Søkefeltet i topplinjen ved siden av «Innboks», en søkeknapp øverst i menyen til høyre, eller begge deler. Mens du skriver, får søkefeltet hele linjen.")
                }

                Section {
                    Toggle("Arkiver i alle kontoene", isOn: $settings.mirrorArchive)
                    Button {
                        Task { await mail.catchUpMirrorArchive(force: true) }
                    } label: {
                        HStack {
                            Text("Rydd opp nå")
                            Spacer()
                            if mail.mirrorRunning { ProgressView() }
                        }
                    }
                    .disabled(!settings.mirrorArchive || mail.mirrorRunning)
                    if let status = mail.mirrorStatus {
                        Text(status).font(.footnote).foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Samme e-post i flere kontoer")
                } footer: {
                    Text("tor@sparhell.no videresender til Gmail. Når du arkiverer eller sletter en e-post, arkiveres samme e-post i innboksen til de andre kontoene også. «Rydd opp nå» arkiverer det i sparhell-innboksen som du allerede har arkivert eller slettet i Gmail. E-post som ikke finnes i Gmail, røres ikke.")
                }

                Section("Sortering") {
                    NavigationLink {
                        RulesListView()
                    } label: {
                        LabeledContent("Regler", value: "\(settings.rules.filter(\.enabled).count) på")
                    }
                    NavigationLink {
                        FiltersListView()
                    } label: {
                        LabeledContent("Filtre", value: "\(settings.filters.count)")
                    }
                }

                Section {
                    LabeledContent("Versjon", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "–")
                }
            }
            .navigationTitle("Innstillinger")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Ferdig") { dismiss() } }
                ToolbarItem(placement: .topBarLeading) { EditButton() }
            }
            .sheet(item: $adding) { acc in
                NavigationStack { AccountEditView(account: acc, isNew: true) }
            }
        }
    }
    private func swipePicker(_ title: String, _ value: Binding<SwipeAction>) -> some View {
        Picker(title, selection: value) {
            ForEach(SwipeAction.allCases) { Text($0.title).tag($0) }
        }
    }
}

struct AccountEditView: View {
    @EnvironmentObject var accounts: AccountStore
    @EnvironmentObject var mail: MailStore
    @Environment(\.dismiss) private var dismiss

    @State private var account: Account
    @State private var password: String
    @State private var testing = false
    @State private var testResult: String?
    @State private var signingIn = false
    let isNew: Bool

    init(account: Account, isNew: Bool) {
        _account = State(initialValue: account)
        _password = State(initialValue: Keychain.password(for: account.id) ?? "")
        self.isNew = isNew
    }

    var body: some View {
        Form {
            Section("Konto") {
                TextField("Kort navn (f.eks. Sparhell)", text: $account.label)
                TextField("Ditt navn (avsender)", text: $account.displayName)
                TextField("E-postadresse", text: $account.email)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onChange(of: account.email) { old, new in
                        if account.username.isEmpty || account.username == old { account.username = new }
                    }
                Picker("Farge", selection: $account.colorIndex) {
                    ForEach(Theme.accountColors.indices, id: \.self) { i in
                        Image(systemName: "circle.fill").foregroundStyle(Theme.accountColors[i]).tag(i)
                    }
                }
                .pickerStyle(.segmented)
            }

            if !isNew {
                Section {
                    Toggle("Vis alt fra innboksen (av = skjul bare dubletter)", isOn: Binding(
                        get: { !account.inboxHidden },
                        set: { show in
                            account.hideInbox = show ? nil : true
                            if var saved = accounts.account(account.id) {
                                saved.hideInbox = account.hideInbox
                                accounts.upsert(saved)
                            }
                            if show { Task { await mail.refresh() } } else { mail.hideInbox(account.id) }
                        }))
                    Picker("Svar og send fra", selection: Binding(
                        get: { account.sendFromID },
                        set: { id in
                            account.sendFromID = id
                            if var saved = accounts.account(account.id) {
                                saved.sendFromID = id
                                accounts.upsert(saved)
                            }
                        })) {
                        Text("Denne kontoen").tag(UUID?.none)
                        ForEach(accounts.accounts.filter { $0.id != account.id }) { other in
                            Text(other.email).tag(UUID?.some(other.id))
                        }
                    }
                } header: {
                    Text("Innboks og sending")
                } footer: {
                    Text("Slå av «Vis innboksen» hvis e-posten til denne kontoen videresendes til en annen konto, så du ikke ser alt to ganger. Sendt og Kladd vises fortsatt, og du kan sende fra kontoen. «Svar og send fra» gjør at svar på e-post i denne kontoen sendes fra en annen adresse, for eksempel at Gmail-svar går ut fra tor@sparhell.no.")
                }

                Section {
                    Toggle("Pause kontoen", isOn: Binding(
                        get: { account.isPaused },
                        set: { paused in
                            account.paused = paused ? true : nil
                            accounts.setPaused(account.id, paused)
                            if paused { mail.pause(account.id) } else { Task { await mail.refresh() } }
                        }))
                } footer: {
                    Text("En pauset konto hentes ikke, og e-posten fra den vises ikke i Brev. Ingenting slettes på serveren, og innstillingene beholdes. Slå av pausen for å hente e-posten igjen.")
                }
            }

            if account.usesGoogleLogin {
                Section {
                    Button {
                        Task { await signInWithGoogle() }
                    } label: {
                        HStack {
                            Image(systemName: password.isEmpty ? "person.badge.key" : "checkmark.seal.fill")
                                .foregroundStyle(password.isEmpty ? Theme.accent : Theme.archive)
                            Text(password.isEmpty ? "Logg inn med Google" : "Logget inn – logg inn på nytt")
                            Spacer()
                            if signingIn { ProgressView() }
                        }
                    }
                    .disabled(signingIn)
                } header: {
                    Text("Innlogging")
                } footer: {
                    Text("Første gang sier Google at appen «ikke er bekreftet». Det er normalt for en app bare du bruker: trykk «Fortsett».")
                }
            } else {
                Section("Innlogging") {
                    TextField("Brukernavn", text: $account.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Passord", text: $password)
                }
            }

            if !account.usesGoogleLogin {
            Section("Innkommende (IMAP)") {
                TextField("Server", text: $account.imapHost)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("Port", value: $account.imapPort, format: .number.grouping(.never))
                    .keyboardType(.numberPad)
            }

            Section {
                TextField("Server", text: $account.smtpHost)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("Port", value: $account.smtpPort, format: .number.grouping(.never))
                    .keyboardType(.numberPad)
            } header: {
                Text("Utgående (SMTP)")
            } footer: {
                Text("Port 465 bruker kryptering fra start, 587 bruker STARTTLS.")
            }
            }

            Section {
                Button {
                    Task { await test() }
                } label: {
                    HStack {
                        Text("Test tilkobling")
                        Spacer()
                        if testing { ProgressView() }
                    }
                }
                .disabled(testing || !isComplete)
                if let testResult {
                    Text(testResult).font(.footnote)
                }
            }
        }
        .navigationTitle(isNew ? "Ny konto" : account.label)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if isNew {
                ToolbarItem(placement: .cancellationAction) { Button("Avbryt") { dismiss() } }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Lagre") { save(); dismiss() }.disabled(!isComplete)
            }
        }
    }

    private var isComplete: Bool {
        !account.email.isEmpty && !account.username.isEmpty && !password.isEmpty
            && !account.imapHost.isEmpty && !account.smtpHost.isEmpty
    }

    private func save() {
        if account.label.isEmpty { account.label = account.email }
        Keychain.setPassword(password, for: account.id)
        accounts.upsert(account)
        mail.reset(account.id)
        Task { await mail.refresh() }
    }

    private func signInWithGoogle() async {
        signingIn = true
        testResult = nil
        defer { signingIn = false }
        do {
            let result = try await GoogleAuth.signIn(hint: account.email)
            account.email = result.email
            account.username = result.email
            password = result.refreshToken
            Keychain.setPassword(result.refreshToken, for: account.id)
            await GoogleAuth.shared.remember(result, for: account.id)
            testResult = "✅ Logget inn som \(result.email). Trykk Lagre."
        } catch GoogleAuthError.cancelled {
            // brukeren lukket vinduet – ingen melding
        } catch {
            testResult = "❌ " + MailStore.describe(error)
        }
    }

    private func test() async {
        testing = true
        testResult = nil
        defer { testing = false }
        Keychain.setPassword(password, for: account.id)
        do {
            let count = try await MailService(account: account).testConnection()
            testResult = "✅ Virker. \(count) e-poster i innboksen, og sending er godkjent."
        } catch {
            testResult = "❌ " + MailStore.describe(error)
        }
    }
}
