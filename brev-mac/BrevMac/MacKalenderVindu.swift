import SwiftUI

/// Kalendervinduet i Brev for Mac (Vindu → Kalender, ⌘⌥K). Fra 3.12.2026 bruker det de samme skjermene som
/// Almanakk for Mac (felles/KalenderSkjermerMac): måned, uke og dag, panel med dagen eller hendelsen, søk,
/// dra og slipp, hurtigvindu og skjema. Tor: «Som Almanakk + e-post».
struct MacKalenderVindu: View {
    @EnvironmentObject var calendar: CalendarStore
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var weather: WeatherStore
    @ObservedObject var ui = MacUI.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        innhold
            .inspector(isPresented: $ui.visPanel) {
                panel
                    .inspectorColumnWidth(min: 260, ideal: 310, max: 420)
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
            .confirmationDialog(slettTittel, isPresented: $ui.slettValgt, titleVisibility: .visible) {
                if let e = valgt {
                    if e.recurring {
                        Button("Slett bare denne", role: .destructive) { slett(e, .this) }
                        Button("Slett denne og fremtidige", role: .destructive) { slett(e, .following) }
                        Button("Slett hele serien", role: .destructive) { slett(e, .all) }
                    } else {
                        Button("Slett", role: .destructive) { slett(e, .this) }
                    }
                    // «Skjul» (Tor 3.12.2026): fjerner møtet bare fra din kalender – ingen avlysning til deltakerne
                    if e.attendees.contains(where: { !$0.isSelf }) {
                        if e.recurring {
                            Button("Skjul bare denne") { skjul(e, serie: false) }
                            Button("Skjul hele serien") { skjul(e, serie: true) }
                        } else {
                            Button("Skjul") { skjul(e, serie: false) }
                        }
                    }
                }
                Button("Avbryt", role: .cancel) {}
            } message: {
                if valgt?.attendees.contains(where: { !$0.isSelf }) == true {
                    Text("Deltakerne får beskjed om at møtet er avlyst. «Skjul» fjerner det bare fra din kalender.")
                }
            }
            .confirmationDialog("Sende oppdatering til deltakerne?",
                                isPresented: Binding(get: { ui.flytting != nil }, set: { if !$0 { ui.flytting = nil } }),
                                titleVisibility: .visible, presenting: ui.flytting) { f in
                Button("Send oppdatering") { MacFlytt.utfør(f.event, start: f.start, end: f.end, send: true, calendar: calendar) }
                Button("Flytt uten å sende") { MacFlytt.utfør(f.event, start: f.start, end: f.end, send: false, calendar: calendar) }
                Button("Avbryt", role: .cancel) {}
            } message: { f in
                Text("«\(f.event.title)» flyttes til \(f.start.formatted(.dateTime.weekday(.wide).day().month().hour().minute().locale(Locale(identifier: "nb_NO")))).")
            }
            .skjulAngreBoble(calendar)
            .alert("Kalender", isPresented: Binding(get: { calendar.error != nil }, set: { if !$0 { calendar.error = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(calendar.error ?? "")
            }
            .task(id: CalendarMath.monthKey(ui.dato)) {
                await calendar.loadCalendarsIfNeeded()
                await calendar.ensureLoaded(around: ui.dato)
            }
            .task { await weather.refreshIfNeeded() }
            .onChange(of: scenePhase) { _, fase in
                if fase == .active { Task { await calendar.reload(around: ui.dato) } }
            }
    }

    @ViewBuilder
    private var innhold: some View {
        if !ui.søk.trimmingCharacters(in: .whitespaces).isEmpty {
            MacSearchResults()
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
                .keyboardShortcut(.leftArrow, modifiers: .command)
                .help("Forrige (⌘←)")
            Button("I dag") { ui.iDag() }
                .keyboardShortcut("t", modifiers: .command)
                .help("Gå til i dag (⌘T)")
            Button { ui.bla(1) } label: { Image(systemName: "chevron.right") }
                .keyboardShortcut(.rightArrow, modifiers: .command)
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
                .help("Ny hendelse")
        }
    }

    private var valgt: CalEvent? { ui.valgtHendelse.flatMap { calendar.event($0) } }

    private var slettTittel: String {
        guard let e = valgt else { return "Slett" }
        return e.recurring ? "«\(e.title)» er en gjentakende hendelse" : "Slette «\(e.title)»?"
    }

    private func skjul(_ e: CalEvent, serie: Bool) {
        calendar.skjul(e, serie: serie)
        ui.valgtHendelse = nil
    }

    private func slett(_ e: CalEvent, _ scope: EditScope) {
        Task {
            do {
                try await calendar.delete(e, scope: scope, send: e.attendees.contains { !$0.isSelf })
                ui.valgtHendelse = nil
            } catch {
                calendar.error = KalenderApp.beskriv(error)
            }
        }
    }
}
