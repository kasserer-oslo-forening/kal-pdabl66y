import SwiftUI

/// Innstillinger (⌘,): kontoer, kalendere og sett, generelt, og synk med iPhone
struct MacSettingsView: View {
    var body: some View {
        TabView {
            KontoerFane().tabItem { Label("Kontoer", systemImage: "person.crop.circle") }
            KalendereFane().tabItem { Label("Kalendere", systemImage: "square.stack.3d.up") }
            GenereltFane().tabItem { Label("Generelt", systemImage: "gearshape") }
            NavigationStack { AlmanakkSynkView() }
                .formStyle(.grouped)
                .tabItem { Label("Synk", systemImage: "arrow.triangle.2.circlepath") }
        }
        .frame(width: 560, height: 520)
    }
}

private struct KontoerFane: View {
    @EnvironmentObject var accounts: AccountStore
    @EnvironmentObject var calendar: CalendarStore
    @State private var feil: String?
    @State private var jobber = false
    @State private var fjerne: Account?

    var body: some View {
        Form {
            Section {
                ForEach(accounts.accounts) { konto in
                    HStack {
                        Circle().fill(konto.color).frame(width: 10, height: 10)
                        Text(konto.email)
                        Spacer()
                        if calendar.needsAccess.contains(konto.id) {
                            Button("Gi tilgang") { Task { await calendar.grantAccess(konto) } }
                        }
                        Button(role: .destructive) { fjerne = konto } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless)
                            .help("Fjern kontoen fra Almanakk på denne Macen")
                    }
                }
                Button {
                    Task {
                        jobber = true
                        feil = await GoogleAccounts.add(accounts: accounts, calendar: calendar)
                        jobber = false
                    }
                } label: {
                    HStack {
                        Label("Legg til Google-konto", systemImage: "plus")
                        if jobber { Spacer(); ProgressView().controlSize(.small) }
                    }
                }
                if let feil { Text(feil).foregroundStyle(.red) }
            } header: {
                Text("Google-kontoer")
            } footer: {
                Text("Kalendere som er delt med kontoen, vises også. Kontoene logges inn på hver enhet; innloggingen ligger bare i nøkkelringen.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Fjerne \(fjerne?.email ?? "")?", isPresented: Binding(get: { fjerne != nil }, set: { if !$0 { fjerne = nil } }),
                            titleVisibility: .visible) {
            Button("Fjern", role: .destructive) {
                if let k = fjerne { accounts.delete(k); Task { await calendar.reload(around: Date()) } }
            }
            Button("Avbryt", role: .cancel) {}
        } message: {
            Text("Kalenderne forsvinner fra Almanakk på denne Macen. Ingenting slettes hos Google.")
        }
    }
}

private struct KalendereFane: View {
    @EnvironmentObject var calendar: CalendarStore
    @EnvironmentObject var settings: SettingsStore
    @State private var valgtSett: UUID?

    var body: some View {
        Form {
            Section {
                Picker("Standardkalender", selection: Binding(get: { calendar.defaultCalendar?.id ?? "" }, set: { settings.defaultCalendar = $0 })) {
                    ForEach(calendar.writableCalendars) { c in Text(c.name).tag(c.id) }
                }
            } footer: {
                Text("Nye hendelser havner her når du ikke velger noe annet (eller skriver «/navn» i hurtigvinduet).")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Kalendersett") {
                ForEach($settings.calendarSets) { $set in
                    DisclosureGroup(isExpanded: Binding(get: { valgtSett == set.id }, set: { valgtSett = $0 ? set.id : nil })) {
                        ForEach(calendar.calendars) { c in
                            Toggle(isOn: Binding(
                                get: { set.calendarKeys.contains(c.id) },
                                set: { på in
                                    if på { if !set.calendarKeys.contains(c.id) { set.calendarKeys.append(c.id) } }
                                    else { set.calendarKeys.removeAll { $0 == c.id } }
                                })) {
                                HStack(spacing: 6) {
                                    Circle().fill(c.color).frame(width: 8, height: 8)
                                    Text(c.name)
                                    Text(calendar.googleAccounts.first { $0.id == c.accountID }?.email ?? "")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        Button("Slett settet", role: .destructive) {
                            if settings.activeCalendarSet == set.id { settings.activeCalendarSet = nil }
                            let id = set.id
                            settings.calendarSets.removeAll { $0.id == id }
                        }
                    } label: {
                        TextField("Navn", text: $set.name)
                            .textFieldStyle(.plain)
                    }
                }
                Button {
                    let nytt = CalendarSet(name: "Nytt sett", calendarKeys: calendar.calendars.map(\.id))
                    settings.calendarSets.append(nytt)
                    valgtSett = nytt.id
                } label: { Label("Nytt kalendersett", systemImage: "plus") }
            }
        }
        .formStyle(.grouped)
    }
}

private struct GenereltFane: View {
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var weather: WeatherStore
    @EnvironmentObject var calendar: CalendarStore
    @ObservedObject var varsler = NotificationManager.shared
    @State private var søk = ""
    @State private var steder: [WeatherPlace] = []

    var body: some View {
        Form {
            Section {
                Picker("Utseende", selection: $settings.appearance) {
                    Text("Som systemet").tag("system")
                    Text("Lyst").tag("light")
                    Text("Mørkt").tag("dark")
                }
                Toggle("Skjul bursdager", isOn: $settings.hideBirthdays)
                // Skjulte hendelser (3.12.2026): vis dem igjen
                if !settings.hiddenEvents.isEmpty {
                    LabeledContent(settings.hiddenEvents.count == 1 ? "1 skjult hendelse" : "\(settings.hiddenEvents.count) skjulte hendelser") {
                        Button("Vis igjen") { calendar.visAlleSkjulte() }
                    }
                }
            } footer: {
                Text("Bursdager er hendelser med «bursdag» i navnet eller beskrivelsen. Hendelser skjules med «Skjul» når du sletter et møte med deltakere.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Varsler") {
                Toggle("Varsle før hendelser", isOn: Binding(get: { settings.eventAlerts }, set: { på in
                    settings.eventAlerts = på
                    Task {
                        if på && !varsler.authorized { await varsler.requestPermission() }
                        await calendar.scheduleAlerts()
                    }
                }))
                if settings.eventAlerts {
                    Picker("Når", selection: $settings.eventAlertMinutes) {
                        ForEach([0, 5, 10, 15, 30, 60, 120], id: \.self) { m in
                            Text(m == 0 ? "Når den starter" : m < 60 ? "\(m) min før" : "\(m / 60) t før").tag(m)
                        }
                    }
                    .onChange(of: settings.eventAlertMinutes) { _, _ in Task { await calendar.scheduleAlerts() } }
                    if !varsler.authorized {
                        Text("Slå på varsler for Almanakk i Systeminnstillinger → Varslinger.")
                            .font(.caption).foregroundStyle(.orange)
                    }
                }
            }

            Section {
                Toggle("Vis vær fra Yr", isOn: $settings.showWeather)
                    .onChange(of: settings.showWeather) { _, på in if på { Task { await weather.refreshIfNeeded(force: true) } } }
                if settings.showWeather {
                    LabeledContent("Sted", value: settings.weatherPlace?.name
                                   ?? "Nåværende posisjon" + (weather.placeName.map { " (\($0))" } ?? ""))
                    TextField("Søk etter et annet sted", text: $søk)
                        .onSubmit { Task { steder = await WeatherStore.search(søk) } }
                    ForEach(steder, id: \.self) { sted in
                        Button(sted.name) {
                            settings.weatherPlace = sted
                            steder = []; søk = ""
                            Task { await weather.refreshIfNeeded(force: true) }
                        }
                    }
                    if settings.weatherPlace != nil {
                        Button("Bruk nåværende posisjon") {
                            settings.weatherPlace = nil
                            Task { await weather.refreshIfNeeded(force: true) }
                        }
                    }
                    if let e = weather.error { Text(e).foregroundStyle(.red) }
                }
            } header: {
                Text("Vær")
            } footer: {
                Text("Værdata fra Yr, levert av NRK og Meteorologisk institutt.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .task { await varsler.refreshStatus() }
    }
}
