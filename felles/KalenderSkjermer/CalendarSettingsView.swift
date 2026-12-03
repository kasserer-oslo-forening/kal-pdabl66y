import SwiftUI

/// «Kalendere og sett» som i Fantastical: velg sett øverst, slå kalendere av/på i settet under.
struct CalendarsAndSetsView: View {
    @EnvironmentObject var calendar: CalendarStore
    @EnvironmentObject var settings: SettingsStore
    @State private var editingSet: UUID?
    @State private var editMode: EditMode = .inactive

    var body: some View {
        List {
            Section("Kalendersett") {
                setRow(name: "Alle kalendere", subtitle: nil, selected: settings.activeCalendarSet == nil, id: nil)
                ForEach(settings.calendarSets) { set in
                    setRow(name: set.name.isEmpty ? "Uten navn" : set.name,
                           subtitle: set.calendarKeys.count == 1 ? "1 kalender" : "\(set.calendarKeys.count) kalendere",
                           selected: settings.activeCalendarSet == set.id, id: set.id)
                }
                .onDelete { offsets in
                    let removed = offsets.map { settings.calendarSets[$0].id }
                    settings.calendarSets.remove(atOffsets: offsets)
                    if let active = settings.activeCalendarSet, removed.contains(active) {
                        settings.activeCalendarSet = nil
                    }
                }
                .onMove { settings.calendarSets.move(fromOffsets: $0, toOffset: $1) }
            }

            ForEach(calendar.googleAccounts) { account in
                Section(account.email) {
                    if calendar.needsAccess.contains(account.id) {
                        Button("Gi \(KalenderApp.navn) tilgang til kalenderen") {
                            Task { await calendar.grantAccess(account) }
                        }
                    }
                    ForEach(calendar.calendars.filter { $0.accountID == account.id }) { c in
                        calendarRow(c)
                    }
                }
            }

            if calendar.googleAccounts.isEmpty {
                Text("Kalenderen hentes fra Gmail-kontoer med Google-innlogging. Legg til Gmail-kontoen først.")
                    .foregroundStyle(.secondary)
            }

            if !calendar.writableCalendars.isEmpty {
                Section {
                    Picker("Standardkalender", selection: Binding(
                        get: { calendar.defaultCalendar?.id ?? "" },
                        set: { settings.defaultCalendar = $0 })
                    ) {
                        ForEach(calendar.writableCalendars) { c in
                            Text(c.name).tag(c.id)
                        }
                    }
                } footer: {
                    Text("Nye hendelser og forslag fra e-post legges her, men du kan alltid velge en annen.")
                }
            }

            // Skjulte hendelser (3.12.2026): vis dem igjen
            if !settings.hiddenEvents.isEmpty {
                Section {
                    Button("Vis skjulte hendelser igjen") { calendar.visAlleSkjulte() }
                } footer: {
                    Text(settings.hiddenEvents.count == 1
                         ? "1 hendelse er skjult med «Skjul»."
                         : "\(settings.hiddenEvents.count) hendelser er skjult med «Skjul».")
                }
            }

            if let error = calendar.error {
                Text(error).font(.footnote).foregroundStyle(.red)
            }
        }
        .environment(\.editMode, $editMode)
        .navigationTitle("Kalendere og sett")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(editMode.isEditing ? "Ferdig" : "Rediger") {
                    withAnimation { editMode = editMode.isEditing ? .inactive : .active }
                }
            }
            ToolbarItemGroup(placement: .bottomBar) {
                Button("Vis alle") { showAll() }
                Spacer()
                Button {
                    let set = CalendarSet(name: "Nytt sett", calendarKeys: visibleKeys)
                    settings.calendarSets.append(set)
                    settings.activeCalendarSet = set.id
                    editingSet = set.id
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("Nytt kalendersett")
            }
        }
        .navigationDestination(item: $editingSet) { id in
            if let index = settings.calendarSets.firstIndex(where: { $0.id == id }) {
                CalendarSetEditor(set: $settings.calendarSets[index])
            }
        }
        .task { await calendar.loadCalendarsIfNeeded() }
        .refreshable { await calendar.loadCalendars() }
    }

    // MARK: Rader

    private func setRow(name: String, subtitle: String?, selected: Bool, id: UUID?) -> some View {
        HStack(spacing: 14) {
            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                .font(.title2)
                .foregroundStyle(selected ? Color.gray : Color.secondary.opacity(0.6))
            VStack(alignment: .leading, spacing: 1) {
                Text(name)
                if let subtitle { Text(subtitle).font(.subheadline).foregroundStyle(.secondary) }
            }
            Spacer()
            if let id {
                Button {
                    editingSet = id
                } label: {
                    Image(systemName: "info.circle").font(.title3)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Rediger \(name)")
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { settings.activeCalendarSet = id }
    }

    private var visibleKeys: [String] {
        if let set = calendar.activeSet { return set.calendarKeys }
        return calendar.calendars.map(\.id)
    }

    private func isVisible(_ c: GCalendar) -> Bool { visibleKeys.contains(c.id) }

    private func calendarRow(_ c: GCalendar) -> some View {
        let on = isVisible(c)
        return HStack(spacing: 14) {
            ZStack {
                Circle().stroke(c.color, lineWidth: 2.5).frame(width: 26, height: 26)
                if on {
                    Circle().fill(c.color).frame(width: 26, height: 26)
                    Image(systemName: "checkmark").font(.caption.weight(.bold)).foregroundStyle(.white)
                }
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(c.name)
                if !c.writable { Text("Bare lesetilgang").font(.subheadline).foregroundStyle(.secondary) }
            }
            Spacer()
        }
        .contentShape(Rectangle())
        .onTapGesture { toggle(c) }
    }

    /// Slår en kalender av/på i settet som vises. Står «Alle kalendere» valgt, lages «Mitt kalendersett».
    private func toggle(_ c: GCalendar) {
        if let index = settings.calendarSets.firstIndex(where: { $0.id == settings.activeCalendarSet }) {
            if settings.calendarSets[index].calendarKeys.contains(c.id) {
                settings.calendarSets[index].calendarKeys.removeAll { $0 == c.id }
            } else {
                settings.calendarSets[index].calendarKeys.append(c.id)
            }
        } else {
            let keys = calendar.calendars.map(\.id).filter { $0 != c.id }
            if let mine = settings.calendarSets.firstIndex(where: { $0.name == "Mitt kalendersett" }) {
                settings.calendarSets[mine].calendarKeys = keys
                settings.activeCalendarSet = settings.calendarSets[mine].id
            } else {
                let set = CalendarSet(name: "Mitt kalendersett", calendarKeys: keys)
                settings.calendarSets.append(set)
                settings.activeCalendarSet = set.id
            }
        }
    }

    private func showAll() {
        if let index = settings.calendarSets.firstIndex(where: { $0.id == settings.activeCalendarSet }) {
            settings.calendarSets[index].calendarKeys = calendar.calendars.map(\.id)
        }
    }
}

/// Arket som åpnes fra sidemenyen i kalenderen
struct CalendarsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var showSettings = false

    var body: some View {
        NavigationStack {
            CalendarsAndSetsView()
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button { dismiss() } label: { Image(systemName: "xmark") }
                            .accessibilityLabel("Lukk")
                    }
                    // Innstillinger ligger her, ikke som egen knapp i søylen (Tor 30.11.2026)
                    ToolbarItem(placement: .topBarLeading) {
                        Button { showSettings = true } label: { Image(systemName: "gearshape") }
                            .accessibilityLabel("Innstillinger")
                    }
                }
                .sheet(isPresented: $showSettings) { SettingsView() }
        }
    }
}

/// Innstillinger → Kalendere
struct CalendarSettingsView: View {
    var body: some View { CalendarsAndSetsView() }
}

/// Velg navn og kalendere for ett sett.
struct CalendarSetEditor: View {
    @Binding var set: CalendarSet
    @EnvironmentObject var calendar: CalendarStore

    var body: some View {
        List {
            Section("Navn") {
                TextField("Navn på settet", text: $set.name)
            }
            ForEach(calendar.googleAccounts) { account in
                Section(account.email) {
                    ForEach(calendar.calendars.filter { $0.accountID == account.id }) { c in
                        Toggle(isOn: Binding(
                            get: { set.calendarKeys.contains(c.id) },
                            set: { on in
                                if on {
                                    if !set.calendarKeys.contains(c.id) { set.calendarKeys.append(c.id) }
                                } else {
                                    set.calendarKeys.removeAll { $0 == c.id }
                                }
                            })
                        ) {
                            Label {
                                Text(c.name)
                            } icon: {
                                Image(systemName: "circle.fill").foregroundStyle(c.color)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle(set.name.isEmpty ? "Kalendersett" : set.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}
