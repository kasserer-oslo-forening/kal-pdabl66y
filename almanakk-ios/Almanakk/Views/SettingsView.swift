import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var accounts: AccountStore
    @EnvironmentObject var calendar: CalendarStore
    @EnvironmentObject var settings: SettingsStore
    @Environment(\.dismiss) private var dismiss
    @State private var error: String?
    @State private var working = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(accounts.accounts) { account in
                        HStack {
                            Circle().fill(account.color).frame(width: 10, height: 10)
                            Text(account.email)
                            Spacer()
                            if calendar.needsAccess.contains(account.id) {
                                Button("Gi tilgang") { Task { await calendar.grantAccess(account) } }
                                    .font(.caption)
                            }
                        }
                    }
                    .onDelete { offsets in
                        for i in offsets { accounts.delete(accounts.accounts[i]) }
                        Task { await calendar.reload(around: Date()) }
                    }
                    Button {
                        Task {
                            working = true
                            error = await GoogleAccounts.add(accounts: accounts, calendar: calendar)
                            working = false
                        }
                    } label: {
                        HStack {
                            Label("Legg til Google-konto", systemImage: "plus")
                            if working { Spacer(); ProgressView() }
                        }
                    }
                    if let error { Text(error).font(.footnote).foregroundStyle(.red) }
                } header: {
                    Text("Google-kontoer")
                } footer: {
                    Text("Sveip mot venstre for å fjerne en konto. Kalendere som er delt med kontoen, vises også.")
                }

                Section {
                    NavigationLink { CalendarSettingsView() } label: {
                        Label("Kalendere og sett", systemImage: "square.stack.3d.up")
                    }
                    Picker(selection: Binding(
                        get: { calendar.defaultCalendar?.id ?? "" },
                        set: { settings.defaultCalendar = $0 }
                    )) {
                        ForEach(calendar.writableCalendars) { c in
                            Text(c.name).tag(c.id)
                        }
                    } label: {
                        Label("Standardkalender", systemImage: "calendar")
                    }
                    NavigationLink { WeatherSettingsView() } label: {
                        Label("Vær", systemImage: "cloud.sun")
                    }
                    NavigationLink { AlertSettingsView() } label: {
                        Label("Varsler", systemImage: "bell")
                    }
                    NavigationLink { AlmanakkSynkView() } label: {
                        Label("Synk med Mac", systemImage: "arrow.triangle.2.circlepath")
                    }
                }

                Section {
                    Stepper(value: $settings.visibleWeeks, in: 2...6) {
                        LabeledContent("Uker på skjermen", value: "\(settings.visibleWeeks)")
                    }
                    Toggle("Skjul bursdager", isOn: $settings.hideBirthdays)
                } header: {
                    Text("Månedsvisning")
                } footer: {
                    Text("Færre uker gir høyere dagsruter med plass til flere hendelser. Bursdager er hendelser med «bursdag» i navnet eller beskrivelsen.")
                }

                Section("Utseende") {
                    AppearancePicker()
                }

                Section {
                    LabeledContent("Versjon", value: Bundle.main.versionText)
                }
            }
            .navigationTitle("Innstillinger")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Ferdig") { dismiss() } }
            }
        }
    }
}

extension Bundle {
    var versionText: String {
        let v = infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let b = infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "\(v) (\(b))"
    }
}

struct AlertSettingsView: View {
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var calendar: CalendarStore
    @ObservedObject private var manager = NotificationManager.shared

    var body: some View {
        Form {
            Section {
                Toggle("Varsle før hendelser", isOn: $settings.eventAlerts)
                    .onChange(of: settings.eventAlerts) { _, on in
                        Task {
                            if on { await manager.requestPermission() }
                            await calendar.scheduleAlerts()
                        }
                    }
                if settings.eventAlerts {
                    Picker("Hvor lenge før", selection: $settings.eventAlertMinutes) {
                        ForEach([0, 5, 10, 15, 30, 60, 120], id: \.self) { m in
                            Text(m == 0 ? "Når den starter" : m < 60 ? "\(m) min" : "\(m / 60) t").tag(m)
                        }
                    }
                    .onChange(of: settings.eventAlertMinutes) { _, _ in Task { await calendar.scheduleAlerts() } }
                }
            } footer: {
                Text("Gjelder kalenderne i settet som vises. Heldagshendelser varsles kl. 09.")
            }
            if settings.eventAlerts && !manager.authorized {
                Text("Varsler er slått av for Almanakk i iPhone-innstillingene.")
                    .font(.footnote).foregroundStyle(.red)
            }
        }
        .navigationTitle("Varsler")
        .navigationBarTitleDisplayMode(.inline)
    }
}
