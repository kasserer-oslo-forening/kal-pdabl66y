import SwiftUI

// MARK: Utseende

/// Velg lys, mørk eller automatisk – med små forhåndsvisninger som i Fantastical
struct AppearancePicker: View {
    @EnvironmentObject var settings: SettingsStore

    private let options: [(key: String, title: String)] = [("system", "Automatisk"), ("light", "Lys"), ("dark", "Mørk")]

    var body: some View {
        HStack(spacing: 14) {
            ForEach(options, id: \.key) { option in
                let selected = settings.appearance == option.key
                Button {
                    settings.appearance = option.key
                } label: {
                    VStack(spacing: 8) {
                        PhonePreview(style: option.key)
                            .padding(6)
                            .background(selected ? Theme.accent : Color(.tertiarySystemFill),
                                        in: RoundedRectangle(cornerRadius: 14))
                        Text(option.title)
                            .font(.subheadline.weight(selected ? .semibold : .regular))
                            .foregroundStyle(selected ? Color.primary : Color.secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 6)
    }
}

private struct PhonePreview: View {
    let style: String

    var body: some View {
        let top: Color = style == "dark" ? Color(white: 0.18) : .white
        let bottom: Color = style == "light" ? .white : Color(white: 0.12)
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                RoundedRectangle(cornerRadius: 2).fill(.red).frame(width: 18, height: 4)
                HStack(spacing: 5) {
                    Circle().stroke(Theme.accent, lineWidth: 2).frame(width: 8, height: 8)
                    ForEach(0..<3, id: \.self) { _ in Circle().fill(.gray.opacity(0.5)).frame(width: 5, height: 5) }
                }
            }
            .padding(7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(top)
            VStack(alignment: .leading, spacing: 5) {
                ForEach([Color.yellow, .cyan, .purple, .orange, .green], id: \.self) { c in
                    HStack(spacing: 4) {
                        Circle().fill(c).frame(width: 5, height: 5)
                        RoundedRectangle(cornerRadius: 1).fill(.gray.opacity(0.5)).frame(width: 26, height: 3)
                    }
                }
            }
            .padding(7)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(bottom)
        }
        .frame(width: 62, height: 104)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(.black, lineWidth: 2.5))
    }
}

// MARK: Varsler

struct NotificationSettingsView: View {
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var accounts: AccountStore
    @EnvironmentObject var calendar: CalendarStore
    @EnvironmentObject var mail: MailStore
    @ObservedObject private var manager = NotificationManager.shared
    @ObservedObject private var push = EktePush.shared

    var body: some View {
        Form {
            if !manager.authorized {
                Section {
                    Button("Slå på varsler for Brev") {
                        Task { await manager.requestPermission() }
                    }
                } footer: {
                    Text("iOS spør om lov første gang. Har du sagt nei før, slår du det på i Innstillinger-appen → Brev → Varslinger.")
                }
            }

            ForEach(accounts.accounts) { account in
                Section(account.label) {
                    Toggle("Varsle om ny e-post", isOn: binding(account, \.enabled))
                    if settings.notify(for: account.id).enabled {
                        Toggle("Lyd", isOn: binding(account, \.sound))
                        Toggle("Vis emne og innhold", isOn: binding(account, \.showPreview))
                    }
                }
            }

            Section {
                Toggle("Ekte push", isOn: Binding(
                    get: { push.aktiv },
                    set: { på in Task { if på { await push.slaPa(accounts: accounts, settings: settings) } else { await push.slaAv() } } }
                ))
                .disabled(push.arbeider)
                ForEach(push.status.filter { $0.feil != nil }) { konto in
                    Label("\(konto.etikett): \(konto.feil ?? "")", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                }
                if let feil = push.feil {
                    Text(feil).foregroundStyle(.red)
                }
            } header: {
                Text("Varsel med en gang")
            } footer: {
                Text("En server sjekker innboksene hvert minutt og varsler selv om Brev er lukket. Passordet og Google-innloggingen lagres kryptert i Supabase. E-post som en regel rydder bort, varsles ikke.")
            }

            Section {
                Toggle("Antall uleste på app-ikonet", isOn: $settings.badgeUnread)
                    .onChange(of: settings.badgeUnread) { _, on in
                        if on { Task { await manager.requestPermission() } }
                        manager.updateBadge(unread: mail.items.filter { !$0.isSeen }.count, enabled: on)
                    }
            } footer: {
                Text("Brev sjekker e-posten i bakgrunnen når iOS tillater det – som regel hvert 15.–60. minutt, oftere jo mer du bruker appen. Varsler kan derfor komme litt etter at e-posten kom.")
            }

            Section {
                Toggle("Varsle om hendelser", isOn: $settings.eventAlerts)
                    .onChange(of: settings.eventAlerts) { _, on in
                        Task {
                            if on { await manager.requestPermission() }
                            await calendar.scheduleAlerts()
                        }
                    }
                if settings.eventAlerts {
                    Picker("Varsle", selection: $settings.eventAlertMinutes) {
                        Text("Når den starter").tag(0)
                        Text("5 min før").tag(5)
                        Text("10 min før").tag(10)
                        Text("15 min før").tag(15)
                        Text("30 min før").tag(30)
                        Text("1 time før").tag(60)
                        Text("2 timer før").tag(120)
                    }
                    .onChange(of: settings.eventAlertMinutes) { _, _ in Task { await calendar.scheduleAlerts() } }
                }
            } header: {
                Text("Kalender")
            } footer: {
                Text("Gjelder kalenderne i settet som vises. Heldagshendelser varsles kl. 09:00.")
            }
        }
        .navigationTitle("Varsler")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await manager.refreshStatus()
            await push.hentStatus()
        }
        .onDisappear {
            // Endrede varselvalg gjelder også push-serveren
            Task { await push.oppstart(accounts: accounts, settings: settings, tving: true) }
        }
    }

    private func binding(_ account: Account, _ key: WritableKeyPath<AccountNotify, Bool>) -> Binding<Bool> {
        Binding(
            get: { settings.notify(for: account.id)[keyPath: key] },
            set: { value in
                var n = settings.notify(for: account.id)
                n[keyPath: key] = value
                settings.setNotify(n, for: account.id)
                if value { Task { await manager.requestPermission() } }
            })
    }
}

// MARK: Vær

struct WeatherSettingsView: View {
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var weather: WeatherStore
    @State private var search = ""
    @State private var results: [WeatherPlace] = []
    @State private var changing = false

    var body: some View {
        Form {
            Section {
                Toggle("Vis vær", isOn: $settings.showWeather)
                    .onChange(of: settings.showWeather) { _, on in
                        if on { Task { await weather.refreshIfNeeded(force: true) } }
                    }
            }

            if settings.showWeather {
                Section {
                    LabeledContent("Sted") {
                        Text(settings.weatherPlace?.name
                             ?? "Nåværende posisjon" + (weather.placeName.map { " (\($0))" } ?? ""))
                    }
                    if changing {
                        TextField("Søk etter sted", text: $search)
                            .onSubmit { Task { results = await WeatherStore.search(search) } }
                        ForEach(results, id: \.self) { place in
                            Button(place.name) {
                                settings.weatherPlace = place
                                changing = false
                                results = []
                                Task { await weather.refreshIfNeeded(force: true) }
                            }
                        }
                        if settings.weatherPlace != nil {
                            Button("Bruk nåværende posisjon") {
                                settings.weatherPlace = nil
                                changing = false
                                Task { await weather.refreshIfNeeded(force: true) }
                            }
                        }
                    } else {
                        Button("Endre sted") { changing = true }
                    }
                } footer: {
                    Text("Brev bruker posisjonen din, eller stedet du velger, til å vise været for de neste dagene i kalenderen.")
                }

                if let error = weather.error {
                    Text(error).font(.footnote).foregroundStyle(.red)
                }

                Section {
                    VStack(spacing: 4) {
                        Text("yr").font(.system(size: 40, weight: .heavy, design: .rounded))
                            .foregroundStyle(Color(red: 0, green: 0.48, blue: 0.75))
                        Text("Værdata fra Yr, levert av NRK og Meteorologisk institutt")
                            .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                }
            }
        }
        .navigationTitle("Vær")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: Signatur

/// Én signatur per konto, som i Apple Mail (Innstillinger → Mail → Signatur)
struct SignaturesView: View {
    @EnvironmentObject var accounts: AccountStore

    var body: some View {
        Form {
            ForEach(accounts.accounts) { account in
                Section {
                    SignatureEditor(account: account)
                } header: {
                    Text(account.label.isEmpty ? account.email : account.label)
                }
            }
            Section {
            } footer: {
                Text("Signaturen settes inn nederst i nye e-poster og over sitatet når du svarer eller videresender. Bytter du «Fra», byttes signaturen også.")
            }
        }
        .navigationTitle("Signatur")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct SignatureEditor: View {
    let account: Account
    @EnvironmentObject var accounts: AccountStore
    @State private var text = ""

    var body: some View {
        TextEditor(text: $text)
            .frame(minHeight: 90)
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text("Ingen signatur").foregroundStyle(.tertiary).padding(.top, 8).padding(.leading, 5)
                        .allowsHitTesting(false)
                }
            }
            .onAppear { text = account.signature ?? "" }
            .onChange(of: text) { _, new in
                guard var updated = accounts.account(account.id) else { return }
                updated.signature = new.isEmpty ? nil : new
                accounts.upsert(updated)
            }
    }
}
