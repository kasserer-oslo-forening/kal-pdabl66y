import SwiftUI

@main
struct AlmanakkApp: App {
    @StateObject private var accounts: AccountStore
    @StateObject private var settings: SettingsStore
    @StateObject private var calendar: CalendarStore
    @StateObject private var weather: WeatherStore

    init() {
        Krasjrapport.start(app: "almanakk")
        let store = AccountStore()
        let prefs = SettingsStore()
        _accounts = StateObject(wrappedValue: store)
        _settings = StateObject(wrappedValue: prefs)
        _calendar = StateObject(wrappedValue: CalendarStore(accounts: store, settings: prefs))
        _weather = StateObject(wrappedValue: WeatherStore(settings: prefs))
        _ = NotificationManager.shared
        AlmanakkSynk.shared.start(settings: prefs, accounts: store)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(accounts)
                .environmentObject(settings)
                .environmentObject(calendar)
                .environmentObject(weather)
                .tint(Theme.accent)
                .preferredColorScheme(colorScheme)
        }
    }

    private var colorScheme: ColorScheme? {
        switch settings.appearance {
        case "light": return .light
        case "dark": return .dark
        default: return nil
        }
    }
}

struct RootView: View {
    @EnvironmentObject var accounts: AccountStore
    @EnvironmentObject var calendar: CalendarStore
    @EnvironmentObject var settings: SettingsStore
    @Environment(\.scenePhase) private var scenePhase

    @State private var newEvent: EventDraft?
    @State private var showSets = false
    @State private var showSearch = false
    /// Dagen i panelet på den indre skjermen; «+» lager hendelsen der
    @State private var valgtDag = CalendarMath.cal.startOfDay(for: Date())
    @Environment(\.horizontalSizeClass) private var bredde

    var body: some View {
        Group {
            if accounts.accounts.isEmpty {
                WelcomeView()
            } else {
                NavigationStack {
                    CalendarMonthView(newEvent: $newEvent, valgtDag: $valgtDag)
                        .navigationTitle("")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            // Søylen på iPhone Duo (Tor 30.11.2026, se almanakk-ios/DESIGN.md):
                            // søk øverst, Kalendere og «+» nederst der tommelen hviler. Innstillinger ligger i Kalendere-arket.
                            ToolbarItem(placement: .topBarTrailing) {
                                Button { showSearch = true } label: { Image(systemName: "magnifyingglass") }
                                    .accessibilityLabel("Søk")
                            }
                            ToolbarItemGroup(placement: .bottomBar) {
                                Button { NotificationCenter.default.post(name: .almanakkIDag, object: nil) } label: { Text("I dag") }
                                    .accessibilityLabel("Gå til i dag")
                                Button { showSets = true } label: { Image(systemName: "square.stack.3d.up") }
                                    .accessibilityLabel("Kalendere: \(calendar.activeSetName)")
                                Spacer()
                                Button { newEvent = EventDraft.at(bredde == .regular ? valgtDag : Date()) } label: { Image(systemName: "plus") }
                                    .accessibilityLabel("Ny hendelse")
                                    .buttonStyle(.borderedProminent)
                            }
                        }
                        .sheet(isPresented: $showSearch) {
                            NavigationStack { EventSearchView() }
                                .presentationDetents([.large])
                        }
                        .sheet(isPresented: $showSets) { CalendarsSheet() }
                }
                // Fra widgeten: «+» åpner ny hendelse
                .onOpenURL { url in
                    if url.host == "new" { newEvent = EventDraft.at(Date()) }
                }
            }
        }
        .task {
            await NotificationManager.shared.refreshStatus()
        }
        // Lagring skjer i bakgrunnen (2.12.2026): avviser Google en endring, sies det her
        .alert("Kalender", isPresented: Binding(get: { calendar.error != nil }, set: { if !$0 { calendar.error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(calendar.error ?? "")
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, !accounts.accounts.isEmpty {
                Task {
                    await calendar.reload(around: Date())
                    await AlmanakkSynk.shared.synk()   // innstillinger og kalendersett fra Mac (2.12.2026)
                }
            }
        }
    }
}

/// Første skjerm: logg inn med Google.
struct WelcomeView: View {
    @EnvironmentObject var accounts: AccountStore
    @EnvironmentObject var calendar: CalendarStore
    @State private var error: String?
    @State private var working = false

    var body: some View {
        VStack(spacing: 20) {
            Spacer()
            Image(systemName: "calendar")
                .font(.system(size: 72, weight: .light))
                .foregroundStyle(Theme.accent)
            Text("Almanakk").font(.largeTitle.bold())
            Text("Logg inn med Google-kontoen din for å se kalenderne. Du kan legge til flere kontoer senere.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 32)
            Button {
                Task { await signIn() }
            } label: {
                HStack {
                    if working { ProgressView().tint(.white) }
                    Text("Logg inn med Google").bold()
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .padding(.horizontal, 32)
            .disabled(working)
            if let error { Text(error).font(.footnote).foregroundStyle(.red).padding(.horizontal) }
            Spacer()
        }
    }

    private func signIn() async {
        working = true
        defer { working = false }
        error = await GoogleAccounts.add(accounts: accounts, calendar: calendar)
    }
}

/// Legge til en Google-konto (felles for velkomstskjermen og innstillingene).
enum GoogleAccounts {
    /// Returnerer en feilmelding, eller nil når det gikk bra (eller ble avbrutt).
    @MainActor
    static func add(accounts: AccountStore, calendar: CalendarStore) async -> String? {
        do {
            let result = try await GoogleAuth.signIn(hint: nil)
            var account = accounts.accounts.first { $0.email.lowercased() == result.email.lowercased() }
                ?? Account(displayName: "", label: result.email, email: result.email, username: result.email,
                           imapHost: "", smtpHost: "", kind: .gmail,
                           colorIndex: accounts.accounts.count)
            account.kind = .gmail
            Keychain.setPassword(result.refreshToken, for: account.id)
            await GoogleAuth.shared.remember(result, for: account.id)
            accounts.upsert(account)
            await calendar.reload(around: Date())
            await AlmanakkSynk.shared.hentFraServer()
            return nil
        } catch GoogleAuthError.cancelled {
            return nil
        } catch {
            return ErrorText.describe(error)
        }
    }
}

extension Notification.Name {
    /// «I dag» i søylen: måneden ruller til i dag (design-review 30.11.2026)
    static let almanakkIDag = Notification.Name("almanakk.idag")
}
