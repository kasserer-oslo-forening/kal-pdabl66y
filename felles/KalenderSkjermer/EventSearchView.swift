import SwiftUI

/// Søk etter hendelser, som i Apples Kalender: treff gruppert per dag, kommende først og så tidligere.
/// Viser treff blant det som allerede er hentet med en gang, og fyller på fra Google etter en kort pause.
struct EventSearchView: View {
    @EnvironmentObject var calendar: CalendarStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss

    @State private var text = ""
    @State private var searchActive = true
    @State private var results: [CalEvent] = []
    @State private var searching = false
    @State private var error: String?
    @State private var searchedFor = ""

    var body: some View {
        List {
            if !upcoming.isEmpty {
                daySections(upcoming)
            }
            if !earlier.isEmpty {
                daySections(earlier.reversed(), firstLabel: "Tidligere")
            }
        }
        .listStyle(.plain)
        .overlay { emptyState }
        .navigationTitle("Søk")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $text, isPresented: $searchActive,
                    placement: .navigationBarDrawer(displayMode: .always),
                    prompt: "Tittel, sted, notat eller person")
        .autocorrectionDisabled()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button { dismiss() } label: { Image(systemName: "xmark") }
                    .accessibilityLabel("Lukk søk")
            }
        }
        // Avbryter Tor søket (krysset ved søkefeltet) uten å ha skrevet noe, lukkes arket
        .onChange(of: searchActive) { _, active in
            if !active && trimmed.isEmpty { dismiss() }
        }
        .task(id: text) { await runSearch() }
    }

    // MARK: Lister

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var startOfToday: Date { CalendarMath.cal.startOfDay(for: Date()) }

    /// Hendelser som ikke er over ennå
    private var upcoming: [(Date, [CalEvent])] {
        grouped(results.filter { $0.end > Date() || $0.start >= startOfToday })
    }

    private var earlier: [(Date, [CalEvent])] {
        grouped(results.filter { !($0.end > Date() || $0.start >= startOfToday) })
    }

    private func grouped(_ list: [CalEvent]) -> [(Date, [CalEvent])] {
        let byDay = Dictionary(grouping: list) { CalendarMath.cal.startOfDay(for: $0.start) }
        return byDay.keys.sorted().map { day in
            (day, byDay[day]!.sorted { ($0.allDay ? 0 : 1, $0.start, $0.title) < ($1.allDay ? 0 : 1, $1.start, $1.title) })
        }
    }

    @ViewBuilder
    private func daySections(_ groups: [(Date, [CalEvent])], firstLabel: String? = nil) -> some View {
        ForEach(groups, id: \.0) { day, events in
            Section {
                ForEach(events) { event in
                    NavigationLink {
                        EventDetailView(eventID: event.id)
                    } label: {
                        row(event)
                    }
                }
            } header: {
                VStack(alignment: .leading, spacing: 6) {
                    // «Tidligere» over den første dagen som er passert, som i Apples Kalender
                    if let firstLabel, day == groups.first?.0 {
                        Text(firstLabel).font(.title3.bold()).foregroundStyle(.primary)
                    }
                    Text(dayTitle(day))
                }
            }
        }
    }

    private func row(_ event: CalEvent) -> some View {
        let cal = calendar.calendar(event.calendarKey)
        return HStack(alignment: .top, spacing: 10) {
            RoundedRectangle(cornerRadius: 2)
                .fill(cal?.color ?? Theme.accent)
                .frame(width: 4)
            VStack(alignment: .leading, spacing: 3) {
                Text(event.title).font(.body.weight(.medium))
                Text(timeText(event)).font(.subheadline).foregroundStyle(.secondary)
                if let location = event.location, !location.isEmpty {
                    Label(location, systemImage: "mappin.and.ellipse")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if let cal {
                    Text(cal.name).font(.caption2).foregroundStyle(cal.text(for: scheme))
                }
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var emptyState: some View {
        if trimmed.isEmpty {
            ContentUnavailableView("Søk i kalenderne",
                                   systemImage: "magnifyingglass",
                                   description: Text("Finner hendelser fem år tilbake og to år fram i kalenderne som vises."))
        } else if results.isEmpty {
            if searching {
                ProgressView("Søker …")
            } else if let error {
                ContentUnavailableView("Søket feilet", systemImage: "exclamationmark.triangle",
                                       description: Text(error))
            } else if searchedFor == trimmed {
                ContentUnavailableView.search(text: trimmed)
            }
        }
    }

    // MARK: Søk

    private func runSearch() async {
        let query = trimmed
        error = nil
        guard !query.isEmpty else {
            results = []
            searchedFor = ""
            searching = false
            return
        }
        // Med en gang: det som allerede er hentet
        results = merged(calendar.localMatches(query), [])
        searching = true
        // Vent litt til Tor har skrevet ferdig før vi spør Google
        try? await Task.sleep(for: .milliseconds(350))
        guard !Task.isCancelled else { return }
        do {
            let remote = try await calendar.search(query)
            guard !Task.isCancelled else { return }
            results = merged(calendar.localMatches(query), remote)
        } catch {
            guard !Task.isCancelled else { return }
            self.error = KalenderApp.beskriv(error)
        }
        searching = false
        searchedFor = query
    }

    private func merged(_ a: [CalEvent], _ b: [CalEvent]) -> [CalEvent] {
        var seen = Set<String>()
        return (a + b).filter { seen.insert($0.id).inserted }
    }

    // MARK: Tekst

    private func dayTitle(_ day: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "nb_NO")
        let sameYear = CalendarMath.cal.isDate(day, equalTo: Date(), toGranularity: .year)
        f.dateFormat = sameYear ? "EEEE d. MMMM" : "EEEE d. MMMM yyyy"
        var title = f.string(from: day).capitalizedFirst
        if CalendarMath.cal.isDateInToday(day) { title = "I dag – " + title }
        else if CalendarMath.cal.isDateInTomorrow(day) { title = "I morgen – " + title }
        return title
    }

    private func timeText(_ e: CalEvent) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "nb_NO")
        if e.allDay {
            let last = CalendarMath.add(.day, -1, to: e.end)
            guard last > e.start, !CalendarMath.cal.isDate(last, inSameDayAs: e.start) else { return "Hele dagen" }
            f.dateFormat = "d. MMM"
            return "Hele dagen, til \(f.string(from: last))"
        }
        f.dateFormat = "HH:mm"
        if CalendarMath.cal.isDate(e.start, inSameDayAs: e.end) {
            return "\(f.string(from: e.start))–\(f.string(from: e.end))"
        }
        let d = DateFormatter()
        d.locale = Locale(identifier: "nb_NO")
        d.dateFormat = "d. MMM HH:mm"
        return "\(f.string(from: e.start)) – \(d.string(from: e.end))"
    }
}
