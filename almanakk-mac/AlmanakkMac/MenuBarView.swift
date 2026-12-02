import SwiftUI

/// Minivinduet i menylinja: skriv en ny hendelse som tekst, og se de neste sju dagene.
struct MenuBarView: View {
    @EnvironmentObject var calendar: CalendarStore
    @EnvironmentObject var accounts: AccountStore
    @Environment(\.openWindow) private var openWindow
    @ObservedObject var ui = MacUI.shared
    @State private var tekst = ""
    @State private var lagrer = false
    @State private var feil: String?

    private var dager: [Date] {
        let i = CalendarMath.cal.startOfDay(for: Date())
        return (0..<7).map { CalendarMath.add(.day, $0, to: i) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if accounts.accounts.isEmpty {
                Text("Åpne Almanakk og logg inn med Google.").foregroundStyle(.secondary)
            } else {
                HurtigFelt(tekst: $tekst, lagrer: lagrer, feil: feil) { Task { await lagre() } }
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(dager, id: \.self) { dag in
                            let liste = calendar.events(on: dag)
                            if !liste.isEmpty || CalendarMath.cal.isDateInToday(dag) {
                                Text(overskrift(dag))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                if liste.isEmpty {
                                    Text("Ingen hendelser").font(.callout).foregroundStyle(.tertiary)
                                }
                                ForEach(liste) { e in
                                    MacAgendaRad(event: e, dag: dag)
                                        .contentShape(Rectangle())
                                        .onTapGesture { åpne(e, dag: dag) }
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 420)
            }
            Divider()
            HStack {
                Button("Åpne Almanakk") { åpneVindu() }
                Spacer()
                SettingsLink { Text("Innstillinger …") }
            }
            .buttonStyle(.borderless)
        }
        .padding(14)
        .frame(width: 360)
        .task { await calendar.ensureLoaded(around: Date()) }
    }

    private func overskrift(_ dag: Date) -> String {
        if CalendarMath.cal.isDateInToday(dag) { return "I DAG" }
        if CalendarMath.cal.isDateInTomorrow(dag) { return "I MORGEN" }
        return dag.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(Locale(identifier: "nb_NO"))).uppercased()
    }

    private func åpneVindu() {
        openWindow(id: "main")
        NSApp.activate()
    }

    private func åpne(_ e: CalEvent, dag: Date) {
        ui.dato = dag
        ui.velg(e)
        åpneVindu()
    }

    private func lagre() async {
        let r = Hurtigtolk.tolk(tekst)
        guard !r.title.isEmpty,
              let mål = Hurtigtolk.kalender(for: r.calendarHint, blant: calendar.writableCalendars) ?? calendar.defaultCalendar else { return }
        lagrer = true
        defer { lagrer = false }
        do {
            _ = try await calendar.save(r.draft, in: mål, scope: .all, send: false)
            tekst = ""
            feil = nil
        } catch {
            feil = ErrorText.describe(error)
        }
    }
}
