import SwiftUI

/// Hovedvinduet: sidemeny (minikalender, sett og kalendere), kalenderen og et panel med dagen eller hendelsen.
struct MainView: View {
    @EnvironmentObject var accounts: AccountStore
    @EnvironmentObject var calendar: CalendarStore
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var weather: WeatherStore
    @ObservedObject var ui = MacUI.shared
    @ObservedObject var forslag = MoteforslagStore.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        if accounts.accounts.isEmpty {
            MacWelcome()
        } else {
            NavigationSplitView {
                Sidebar()
                    .navigationSplitViewColumnWidth(min: 220, ideal: 250, max: 320)
            } detail: {
                innhold
                    .inspector(isPresented: $ui.visPanel) {
                        panel
                            .inspectorColumnWidth(min: 260, ideal: 310, max: 420)
                    }
            }
            .navigationTitle(ui.søk.isEmpty ? ui.tittel : "Søk")
            .toolbar { verktøy }
            .searchable(text: $ui.søk, isPresented: $ui.søkAktiv, placement: .toolbar, prompt: "Søk i hendelser")
            .sheet(item: $ui.dupliser) { e in DupliserArk(event: e) }
            .sheet(item: $ui.skjema, onDismiss: { ui.skjemaKalender = nil }) { draft in
                MacEventEditor(draft: draft, calendarKey: ui.skjemaKalender) { id in
                    if let id { ui.valgtHendelse = id }
                }
            }
            .sheet(isPresented: $ui.hurtig) { MacHurtigView() }
            .sheet(isPresented: $ui.visSynkInnlogging) { SynkInnloggingArk() }
            .sheet(isPresented: $ui.nyttForslag) { MacNyttForslag() }
            .confirmationDialog(slettTittel, isPresented: $ui.slettValgt, titleVisibility: .visible) {
                if let e = valgt {
                    if e.recurring {
                        Button("Slett bare denne", role: .destructive) { slett(e, .this) }
                        Button("Slett denne og fremtidige", role: .destructive) { slett(e, .following) }
                        Button("Slett hele serien", role: .destructive) { slett(e, .all) }
                    } else {
                        Button("Slett", role: .destructive) { slett(e, .this) }
                    }
                }
                Button("Avbryt", role: .cancel) {}
            } message: {
                if valgt?.attendees.contains(where: { !$0.isSelf }) == true {
                    Text("Deltakerne får beskjed om at møtet er avlyst.")
                }
            }
            .confirmationDialog("Sende oppdatering til deltakerne?",
                                isPresented: Binding(get: { ui.flytting != nil }, set: { if !$0 { ui.flytting = nil } }),
                                titleVisibility: .visible, presenting: ui.flytting) { f in
                Button("Send oppdatering") { flytt(f, send: true) }
                Button("Flytt uten å sende") { flytt(f, send: false) }
                Button("Avbryt", role: .cancel) {}
            } message: { f in
                Text("«\(f.event.title)» flyttes til \(f.start.formatted(.dateTime.weekday(.wide).day().month().hour().minute().locale(Locale(identifier: "nb_NO")))).")
            }
            .alert("Almanakk", isPresented: Binding(get: { calendar.error != nil }, set: { if !$0 { calendar.error = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(calendar.error ?? "")
            }
            .task(id: CalendarMath.monthKey(ui.dato)) {
                await calendar.ensureLoaded(around: ui.dato)
            }
            .task {
                // Innlogging skal synes (CLAUDE.md 2.12.2026): be om den ved oppstart hvis den mangler
                if AlmanakkSynk.shared.innloggetSom == nil { ui.visSynkInnlogging = true }
                await NotificationManager.shared.refreshStatus()
                await weather.refreshIfNeeded()
                await AlmanakkSynk.shared.synk()
                await forslag.hent()
                // Hent på nytt hvert 5. minutt mens appen er åpen
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(300))
                    await calendar.reload(around: ui.dato)
                    await weather.refreshIfNeeded()
                    await AlmanakkSynk.shared.synk()
                    await forslag.hent()
                }
            }
            .onChange(of: scenePhase) { _, fase in
                if fase == .active {
                    Task {
                        await calendar.reload(around: ui.dato)
                        await AlmanakkSynk.shared.synk()
                        await forslag.hent()
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var innhold: some View {
        if !ui.søk.trimmingCharacters(in: .whitespaces).isEmpty {
            MacSearchResults()
        } else if let id = ui.valgtForslag, let f = forslag.forslag.first(where: { $0.id == id }) {
            MacForslagDetalj(forslag: f)
        } else {
            switch ui.visning {
            case .maaned: MacMonthView()
            case .uke: MacTimeGrid(days: (0..<7).map { CalendarMath.add(.day, $0, to: CalendarMath.monday(of: ui.dato)) })
            case .dag: MacTimeGrid(days: [ui.dato])
            }
        }
    }

    @ViewBuilder
    private var panel: some View {
        if let id = ui.valgtHendelse, calendar.event(id) != nil {
            MacEventDetail(eventID: id)
        } else {
            MacDayAgenda(day: ui.dato)
        }
    }

    @ToolbarContentBuilder
    private var verktøy: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button { ui.bla(-1) } label: { Image(systemName: "chevron.left") }
                .help("Forrige (⌘←)")
            Button("I dag") { ui.iDag() }
                .help("Gå til i dag (⌘T)")
            Button { ui.bla(1) } label: { Image(systemName: "chevron.right") }
                .help("Neste (⌘→)")
        }
        ToolbarItem(placement: .principal) {
            Picker("Visning", selection: $ui.visning) {
                ForEach(Visning.allCases) { Text($0.tittel).tag($0) }
            }
            .pickerStyle(.segmented)
            .frame(width: 200)
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Menu {
                Button { settings.activeCalendarSet = nil } label: {
                    if settings.activeCalendarSet == nil { Label("Alle kalendere", systemImage: "checkmark") } else { Text("Alle kalendere") }
                }
                ForEach(settings.calendarSets) { set in
                    Button { settings.activeCalendarSet = set.id } label: {
                        if settings.activeCalendarSet == set.id { Label(set.name, systemImage: "checkmark") } else { Text(set.name) }
                    }
                }
            } label: {
                Label(calendar.activeSetName, systemImage: "square.stack.3d.up")
            }
            .help("Kalendersett")
            Button { ui.hurtig = true } label: { Image(systemName: "plus") }
                .help("Ny hendelse (⌘N)")
        }
    }

    private var valgt: CalEvent? { ui.valgtHendelse.flatMap { calendar.event($0) } }

    private var slettTittel: String {
        guard let e = valgt else { return "Slett" }
        return e.recurring ? "«\(e.title)» er en gjentakende hendelse" : "Slette «\(e.title)»?"
    }

    private func slett(_ e: CalEvent, _ scope: EditScope) {
        Task {
            do {
                try await calendar.delete(e, scope: scope, send: e.attendees.contains { !$0.isSelf })
                ui.valgtHendelse = nil
            } catch {
                calendar.error = ErrorText.describe(error)
            }
        }
    }

    private func flytt(_ f: Flytting, send: Bool) {
        MacFlytt.utfør(f.event, start: f.start, end: f.end, send: send, calendar: calendar)
    }
}

/// Flytte en hendelse som er dratt til en annen dag eller tid
enum MacFlytt {
    /// Spør først når hendelsen har deltakere. Gjentakende: bare denne forekomsten.
    @MainActor
    static func start(_ e: CalEvent, til start: Date, calendar: CalendarStore) {
        let varighet = e.end.timeIntervalSince(e.start)
        let slutt = start.addingTimeInterval(varighet)
        guard abs(start.timeIntervalSince(e.start)) >= 60 else { return }
        if e.attendees.contains(where: { !$0.isSelf }) {
            MacUI.shared.flytting = Flytting(event: e, start: start, end: slutt)
        } else {
            utfør(e, start: start, end: slutt, send: false, calendar: calendar)
        }
    }

    @MainActor
    static func utfør(_ e: CalEvent, start: Date, end: Date, send: Bool, calendar: CalendarStore) {
        guard let cal = calendar.calendar(e.calendarKey) else { return }
        var d = EventDraft.editing(e)
        d.start = start
        // Heldags: skjemaet bruker siste dag, ikke dagen etter
        d.end = e.allDay ? max(start, CalendarMath.add(.day, -1, to: end)) : end
        Task {
            do { _ = try await calendar.save(d, in: cal, scope: .this, send: send) }
            catch { calendar.error = ErrorText.describe(error) }
        }
    }
}

/// Første skjerm: logg inn med Google
struct MacWelcome: View {
    @EnvironmentObject var accounts: AccountStore
    @EnvironmentObject var calendar: CalendarStore
    @State private var error: String?
    @State private var working = false

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "calendar")
                .font(.system(size: 64, weight: .light))
                .foregroundStyle(Theme.accent)
            Text("Almanakk").font(.largeTitle.bold())
            Text("Logg inn med Google-kontoen din for å se kalenderne. Du kan legge til flere kontoer i Innstillinger (⌘,).")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 380)
            Button {
                Task {
                    working = true
                    error = await GoogleAccounts.add(accounts: accounts, calendar: calendar)
                    working = false
                }
            } label: {
                HStack {
                    if working { ProgressView().controlSize(.small) }
                    Text("Logg inn med Google")
                }
                .frame(minWidth: 200)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(working)
            if let error { Text(error).font(.callout).foregroundStyle(.red) }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Sidemenyen: minikalender, kalendersett og kalenderne per konto
struct Sidebar: View {
    @EnvironmentObject var accounts: AccountStore
    @EnvironmentObject var calendar: CalendarStore
    @EnvironmentObject var settings: SettingsStore
    @ObservedObject var ui = MacUI.shared
    @ObservedObject var synk = AlmanakkSynk.shared

    var body: some View {
        List {
            DatePicker("Dato", selection: Binding(get: { ui.dato }, set: { ui.dato = CalendarMath.cal.startOfDay(for: $0); ui.valgtForslag = nil }),
                       displayedComponents: .date)
                .datePickerStyle(.graphical)
                .labelsHidden()
                .environment(\.locale, Locale(identifier: "nb_NO"))
                .environment(\.calendar, CalendarMath.cal)
                .listRowSeparator(.hidden)

            Section("Kalendersett") {
                settRad(nil, navn: "Alle kalendere")
                ForEach(settings.calendarSets) { set in settRad(set.id, navn: set.name) }
            }

            MacForslagSeksjon()

            ForEach(calendar.googleAccounts) { konto in
                Section(konto.email) {
                    if calendar.needsAccess.contains(konto.id) {
                        Button("Gi Almanakk tilgang til kalenderen") { Task { await calendar.grantAccess(konto) } }
                    }
                    ForEach(calendar.calendars.filter { $0.accountID == konto.id }) { c in
                        kalenderRad(c)
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            if synk.innloggetSom == nil {
                Button { ui.visSynkInnlogging = true } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.arrow.triangle.2.circlepath")
                            .foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Logg inn for synk …").fontWeight(.medium)
                            Text("Kalendersett og innstillinger synkes ikke med iPhone").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(10)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .background(.bar)
            }
        }
    }

    private func settRad(_ id: UUID?, navn: String) -> some View {
        Button {
            settings.activeCalendarSet = id
        } label: {
            HStack {
                Image(systemName: id == nil ? "calendar" : "square.stack.3d.up")
                    .foregroundStyle(.secondary)
                Text(navn)
                Spacer()
                if settings.activeCalendarSet == id {
                    Image(systemName: "checkmark").foregroundStyle(Theme.accent)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Avkrysning endrer hvilke kalendere som er med i settet som vises.
    /// I «Alle kalendere» vises alt; da lages et nytt sett når en kalender krysses av.
    private func kalenderRad(_ c: GCalendar) -> some View {
        let på = calendar.activeSet?.calendarKeys.contains(c.id) ?? true
        return Toggle(isOn: Binding(get: { på }, set: { veksle(c, på: $0) })) {
            Text(c.name).lineLimit(1)
        }
        .toggleStyle(.checkbox)
        .tint(c.color)
        .help(c.writable ? c.name : c.name + " (bare lesing)")
    }

    private func veksle(_ c: GCalendar, på: Bool) {
        if let i = settings.calendarSets.firstIndex(where: { $0.id == settings.activeCalendarSet }) {
            var keys = settings.calendarSets[i].calendarKeys
            if på { if !keys.contains(c.id) { keys.append(c.id) } } else { keys.removeAll { $0 == c.id } }
            settings.calendarSets[i].calendarKeys = keys
        } else if !på {
            // Fra «Alle kalendere»: lag settet «Utvalg» med alle unntatt denne
            let set = CalendarSet(name: "Utvalg", calendarKeys: calendar.calendars.map(\.id).filter { $0 != c.id })
            settings.calendarSets.append(set)
            settings.activeCalendarSet = set.id
        }
    }
}

/// Innlogging for synk med iPhone (vises ved oppstart når den mangler)
struct SynkInnloggingArk: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var synk = AlmanakkSynk.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Logg inn for synk med iPhone").font(.title2.bold())
                Text("Uten innlogging synkes ikke kalendersett, standardkalender, vær, varsler og møteforslag mellom Mac og iPhone. Hendelsene synkes uansett gjennom Google.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding([.horizontal, .top], 20)
            AlmanakkSynkView()
                .formStyle(.grouped)
            HStack {
                Spacer()
                Button(synk.innloggetSom == nil ? "Ikke nå" : "Ferdig") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding([.horizontal, .bottom], 20)
        }
        .frame(width: 460, height: 440)
        .onChange(of: synk.innloggetSom) { _, ny in
            if ny != nil {
                Task { await MoteforslagStore.shared.hent() }
                dismiss()
            }
        }
    }
}
