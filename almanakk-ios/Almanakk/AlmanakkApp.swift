import SwiftUI

@main
struct AlmanakkApp: App {
    @StateObject private var accounts: AccountStore
    @StateObject private var settings: SettingsStore
    @StateObject private var calendar: CalendarStore
    @StateObject private var weather: WeatherStore

    init() {
        let store = AccountStore()
        let prefs = SettingsStore()
        _accounts = StateObject(wrappedValue: store)
        _settings = StateObject(wrappedValue: prefs)
        _calendar = StateObject(wrappedValue: CalendarStore(accounts: store, settings: prefs))
        _weather = StateObject(wrappedValue: WeatherStore(settings: prefs))
        _ = NotificationManager.shared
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
    @State private var showSettings = false
    @State private var showSearch = false

    var body: some View {
        Group {
            if accounts.accounts.isEmpty {
                WelcomeView()
            } else {
                NavigationStack {
                    CalendarMonthView(newEvent: $newEvent)
                        .navigationTitle("")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            // Sidemenyen ovenfra: kalendersett, innstillinger, ny hendelse
                            ToolbarItem(placement: .topBarTrailing) {
                                Button { showSearch = true } label: { Image(systemName: "magnifyingglass") }
                                    .accessibilityLabel("Søk")
                            }
                            ToolbarSpacer(.fixed, placement: .topBarTrailing)
                            ToolbarItem(placement: .topBarTrailing) {
                                Button { showSets = true } label: { Image(systemName: "square.stack.3d.up") }
                                    .accessibilityLabel("Kalendersett: \(calendar.activeSetName)")
                            }
                            ToolbarSpacer(.fixed, placement: .topBarTrailing)
                            ToolbarItem(placement: .topBarTrailing) {
                                Button { showSettings = true } label: { Image(systemName: "gearshape") }
                                    .accessibilityLabel("Innstillinger")
                            }
                            ToolbarSpacer(.fixed, placement: .topBarTrailing)
                            ToolbarItem(placement: .topBarTrailing) {
                                Button { newEvent = EventDraft.at(Date()) } label: { Image(systemName: "plus") }
                                    .accessibilityLabel("Ny hendelse")
                            }
                        }
                        .sheet(isPresented: $showSearch) {
                            NavigationStack { EventSearchView() }
                                .presentationDetents([.large])
                        }
                        .sheet(isPresented: $showSets) { CalendarsSheet() }
                        .sheet(isPresented: $showSettings) { SettingsView() }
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
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, !accounts.accounts.isEmpty {
                Task { await calendar.reload(around: Date()) }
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
            return nil
        } catch GoogleAuthError.cancelled {
            return nil
        } catch {
            return ErrorText.describe(error)
        }
    }
}
