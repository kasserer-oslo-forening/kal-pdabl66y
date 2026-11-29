import WidgetKit
import SwiftUI
import AppIntents

@main
struct AlmanakkWidgetBundle: WidgetBundle {
    var body: some Widget {
        EventListWidget()
        NextEventWidget()
    }
}

// MARK: - Innstillinger for widgeten (trykk lenge → Rediger widget)

struct CalendarSetEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Kalendersett"
    static var defaultQuery = CalendarSetQuery()

    var id: String
    var name: String

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }

    static let mirror = CalendarSetEntity(id: "app", name: "Som i appen")
    static let all = CalendarSetEntity(id: "all", name: "Alle kalendere")
}

struct CalendarSetQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [CalendarSetEntity] {
        options().filter { identifiers.contains($0.id) }
    }

    func suggestedEntities() async throws -> [CalendarSetEntity] { options() }

    func defaultResult() async -> CalendarSetEntity? { .mirror }

    private func options() -> [CalendarSetEntity] {
        let sets = WidgetSnapshot.load()?.sets ?? []
        return [.mirror, .all] + sets.map { CalendarSetEntity(id: $0.id, name: $0.name.isEmpty ? "Uten navn" : $0.name) }
    }
}

struct CalendarWidgetIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Kalender"
    static var description = IntentDescription("Velg kalendersett og om været skal vises.")

    @Parameter(title: "Kalendersett")
    var calendarSet: CalendarSetEntity?

    @Parameter(title: "Vis vær", default: true)
    var showWeather: Bool
}

// MARK: - Data

/// Én linje i widgeten
struct WidgetItem: Identifiable, Hashable {
    enum Kind: Hashable { case timed, allDay, starts, ends }
    let id: String
    let title: String
    let color: Color
    let kind: Kind
    let start: Date
    let end: Date
    let location: String?

    var timeText: String {
        switch kind {
        case .allDay: return "hele dagen"
        case .starts: return "starter kl. " + WidgetFormat.time.string(from: start)
        case .ends: return "slutter kl. " + WidgetFormat.time.string(from: end)
        case .timed: return WidgetFormat.time.string(from: start) + " – " + WidgetFormat.time.string(from: end)
        }
    }
}

struct WidgetDay: Identifiable, Hashable {
    let day: Date
    let items: [WidgetItem]
    let weather: WidgetSnapshot.Weather?
    var id: Date { day }
}

struct CalendarEntry: TimelineEntry {
    let date: Date
    let days: [WidgetDay]
    /// Neste eller pågående hendelse med klokkeslett (for låseskjermen)
    let next: WidgetItem?
    let hasData: Bool
}

enum WidgetFormat {
    static let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.locale = Locale(identifier: "nb_NO")
        c.firstWeekday = 2
        c.timeZone = .current
        return c
    }()

    static let time: DateFormatter = make("HH:mm")
    static let weekday: DateFormatter = make("EEEE")
    static let shortWeekday: DateFormatter = make("EEE")
    static let date: DateFormatter = make("dd.MM.yyyy")

    private static func make(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "nb_NO")
        f.dateFormat = format
        return f
    }
}

enum EntryBuilder {
    static func entry(at now: Date, config: CalendarWidgetIntent) -> CalendarEntry {
        guard let snap = WidgetSnapshot.load() else {
            return CalendarEntry(date: now, days: [], next: nil, hasData: false)
        }
        let cal = WidgetFormat.cal
        let keys = snap.visibleKeys(setID: config.calendarSet?.id)
        let events = snap.events.filter { e in
            (keys?.contains(e.calendarKey) ?? true) && !(snap.hideBirthdays && e.birthday)
        }
        let today = cal.startOfDay(for: now)

        var days: [WidgetDay] = []
        for offset in 0..<14 {
            guard let day = cal.date(byAdding: .day, value: offset, to: today),
                  let next = cal.date(byAdding: .day, value: 1, to: day) else { continue }
            var allDay: [WidgetItem] = []
            var timed: [WidgetItem] = []
            for e in events where e.start < next && e.end > day {
                // Hendelser som er ferdige i dag, vises ikke
                if offset == 0 && !e.allDay && e.end <= now { continue }
                let color = snap.color(for: e.calendarKey)
                if e.allDay {
                    allDay.append(WidgetItem(id: e.id, title: e.title, color: color, kind: .allDay,
                                             start: e.start, end: e.end, location: e.location))
                } else {
                    let startsToday = e.start >= day
                    let endsToday = e.end <= next
                    let kind: WidgetItem.Kind = startsToday && endsToday ? .timed
                        : startsToday ? .starts : endsToday ? .ends : .allDay
                    let item = WidgetItem(id: e.id, title: e.title, color: color, kind: kind,
                                          start: e.start, end: e.end, location: e.location)
                    if kind == .allDay { allDay.append(item) } else { timed.append(item) }
                }
            }
            timed.sort { sortTime($0) < sortTime($1) }
            let weather = config.showWeather ? snap.weather.first { cal.isDate($0.day, inSameDayAs: day) } : nil
            if offset == 0 || !(allDay.isEmpty && timed.isEmpty) {
                days.append(WidgetDay(day: day, items: allDay + timed, weather: weather))
            }
        }

        let upcoming = events
            .filter { !$0.allDay && $0.end > now && $0.start < now.addingTimeInterval(7 * 86400) }
            .sorted { $0.start < $1.start }
            .first
        let next = upcoming.map {
            WidgetItem(id: $0.id, title: $0.title, color: snap.color(for: $0.calendarKey), kind: .timed,
                       start: $0.start, end: $0.end, location: $0.location)
        }
        return CalendarEntry(date: now, days: days, next: next, hasData: true)
    }

    private static func sortTime(_ i: WidgetItem) -> Date {
        i.kind == .ends ? .distantPast : i.start
    }

    /// Tidspunkter da widgeten bør tegnes på nytt (når hendelser er ferdige, og ved midnatt)
    static func refreshPoints(after now: Date) -> [Date] {
        var points: [Date] = [now]
        if let snap = WidgetSnapshot.load() {
            let limit = now.addingTimeInterval(12 * 3600)
            for e in snap.events where !e.allDay {
                if e.end > now && e.end < limit { points.append(e.end) }
                if e.start > now && e.start < limit { points.append(e.start) }
            }
        }
        if let midnight = WidgetFormat.cal.date(byAdding: .day, value: 1, to: WidgetFormat.cal.startOfDay(for: now)) {
            points.append(midnight)
        }
        return Array(Set(points)).sorted().prefix(24).map { $0 }
    }
}

struct CalendarProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> CalendarEntry {
        let now = Date()
        let item = WidgetItem(id: "1", title: "Styremøte", color: .blue, kind: .timed,
                              start: now, end: now.addingTimeInterval(3600), location: "Asylet")
        return CalendarEntry(date: now, days: [WidgetDay(day: now, items: [item], weather: nil)], next: item, hasData: true)
    }

    func snapshot(for configuration: CalendarWidgetIntent, in context: Context) async -> CalendarEntry {
        EntryBuilder.entry(at: Date(), config: configuration)
    }

    func timeline(for configuration: CalendarWidgetIntent, in context: Context) async -> Timeline<CalendarEntry> {
        let now = Date()
        let entries = EntryBuilder.refreshPoints(after: now).map { EntryBuilder.entry(at: $0, config: configuration) }
        return Timeline(entries: entries, policy: .after(now.addingTimeInterval(3600)))
    }
}

// MARK: - Hendelsesliste (hjemskjermen)

struct EventListWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: WidgetSnapshot.kind, intent: CalendarWidgetIntent.self, provider: CalendarProvider()) { entry in
            EventListView(entry: entry)
                .containerBackground(for: .widget) { Color(.systemBackground) }
                .widgetURL(URL(string: "almanakk://today"))
        }
        .configurationDisplayName("Hendelsesliste")
        .description("Dagens og de neste dagenes hendelser, med vær.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct EventListView: View {
    let entry: CalendarEntry
    @Environment(\.widgetFamily) private var family

    /// Hvor mange linjer det er plass til
    private var budget: Int {
        switch family {
        case .systemSmall: return 6
        case .systemMedium: return 7
        default: return 17
        }
    }

    private var twoLineItems: Bool { family == .systemLarge }

    var body: some View {
        if !entry.hasData {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: "calendar").font(.title2).foregroundStyle(.blue)
                Text("Åpne Almanakk én gang, så vises kalenderen her.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            let layout = fit()
            ZStack(alignment: .bottomTrailing) {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(layout.days.enumerated()), id: \.offset) { index, section in
                        if index > 0 { Divider().padding(.vertical, 1) }
                        dayHeader(section.day)
                        if section.day.items.isEmpty {
                            Text("Ingen hendelser")
                                .font(.subheadline)
                                .foregroundStyle(.blue)
                        }
                        ForEach(section.items) { item in
                            row(item)
                        }
                    }
                    if layout.hidden > 0 {
                        Text(layout.hidden == 1 ? "1 hendelse til" : "\(layout.hidden) hendelser til")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

                if family != .systemSmall {
                    Link(destination: URL(string: "almanakk://new")!) {
                        Image(systemName: "plus")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.red)
                            .frame(width: 34, height: 34)
                            .background(Color(.tertiarySystemFill), in: Circle())
                    }
                }
            }
        }
    }

    // MARK: Plass

    private struct Section {
        let day: WidgetDay
        let items: [WidgetItem]
    }

    /// Fyller opp linjene ovenfra og teller det som ikke får plass
    private func fit() -> (days: [Section], hidden: Int) {
        var left = budget
        var result: [Section] = []
        var hidden = 0
        for day in entry.days {
            let headerCost = day.items.isEmpty ? 2 : 1
            // Er det ikke plass til dagen, stopper lista her – senere dager telles ikke med
            if left < headerCost + (day.items.isEmpty ? 0 : 1) { break }
            left -= headerCost
            var shown: [WidgetItem] = []
            for item in day.items {
                let cost = (twoLineItems && item.kind != .allDay) ? 2 : 1
                if cost <= left {
                    shown.append(item)
                    left -= cost
                } else {
                    hidden += 1
                }
            }
            result.append(Section(day: day, items: shown))
        }
        if hidden > 0 && left < 1, var last = result.popLast() {
            // Gi plass til «… til»-linja
            if !last.items.isEmpty {
                hidden += 1
                last = Section(day: last.day, items: Array(last.items.dropLast()))
            }
            result.append(last)
        }
        return (result, hidden)
    }

    // MARK: Deler

    private func dayHeader(_ day: WidgetDay) -> some View {
        let cal = WidgetFormat.cal
        let isToday = cal.isDateInToday(day.day)
        let prefix = isToday ? "I DAG " : cal.isDateInTomorrow(day.day) ? "I MORGEN " : ""
        let small = family == .systemSmall
        return HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(prefix + WidgetFormat.weekday.string(from: day.day).uppercased())
                .font(.system(size: small ? 11 : 13, weight: .bold))
                .foregroundStyle(isToday ? Color.blue : Color.primary)
                .lineLimit(1)
            if !small {
                Text(WidgetFormat.date.string(from: day.day))
                    .font(.system(size: 13))
                    .foregroundStyle(isToday ? Color.blue : Color.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 2)
            if let w = day.weather {
                if !small {
                    Text("\(Int(w.high.rounded()))°/\(Int(w.low.rounded()))°")
                        .font(.system(size: 12, weight: .semibold))
                        .monospacedDigit()
                }
                Image(systemName: w.icon)
                    .symbolRenderingMode(.multicolor)
                    .font(.system(size: 12))
            }
        }
    }

    @ViewBuilder
    private func row(_ item: WidgetItem) -> some View {
        if item.kind == .allDay {
            Text(item.title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(item.color.opacity(0.85), in: RoundedRectangle(cornerRadius: 4))
        } else if twoLineItems {
            HStack(alignment: .top, spacing: 8) {
                Circle().fill(item.color).frame(width: 9, height: 9).padding(.top, 3)
                VStack(alignment: .leading, spacing: 0) {
                    Text(item.timeText)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    Text(item.title)
                        .font(.system(size: 14, weight: .medium))
                        .lineLimit(1)
                }
            }
        } else {
            HStack(spacing: 6) {
                Circle().fill(item.color).frame(width: 7, height: 7)
                if family != .systemSmall || item.kind == .timed {
                    Text(item.kind == .timed ? WidgetFormat.time.string(from: item.start) : item.timeText)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                        .fixedSize()
                }
                Text(item.title)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
            }
        }
    }
}

// MARK: - Låseskjermen

struct NextEventWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "AlmanakkNextEvent", intent: CalendarWidgetIntent.self, provider: CalendarProvider()) { entry in
            NextEventView(entry: entry)
                .containerBackground(for: .widget) { Color.clear }
                .widgetURL(URL(string: "almanakk://today"))
        }
        .configurationDisplayName("Neste hendelse")
        .description("Neste avtale, dagens dato eller kort oversikt på låseskjermen.")
        .supportedFamilies([.accessoryRectangular, .accessoryInline, .accessoryCircular])
    }
}

struct NextEventView: View {
    let entry: CalendarEntry
    @Environment(\.widgetFamily) private var family

    private var todayCount: Int {
        entry.days.first.map { $0.items.count } ?? 0
    }

    var body: some View {
        switch family {
        case .accessoryInline:
            if let next = entry.next {
                Label("\(whenShort(next)) \(next.title)", systemImage: "calendar")
            } else {
                Label("Ingen flere avtaler", systemImage: "calendar")
            }

        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: -2) {
                    Text(WidgetFormat.shortWeekday.string(from: entry.date).uppercased())
                        .font(.system(size: 11, weight: .semibold))
                    Text("\(WidgetFormat.cal.component(.day, from: entry.date))")
                        .font(.system(size: 22, weight: .bold, design: .rounded))
                    if todayCount > 0 {
                        Text("\(todayCount)")
                            .font(.system(size: 9, weight: .bold))
                    }
                }
            }
            .widgetAccentable()

        default:
            if let next = entry.next {
                VStack(alignment: .leading, spacing: 1) {
                    Text(whenLong(next))
                        .font(.system(size: 12, weight: .semibold))
                        .widgetAccentable()
                    Text(next.title)
                        .font(.system(size: 15, weight: .bold))
                        .lineLimit(1)
                    if let loc = next.location, !loc.isEmpty {
                        Text(loc).font(.system(size: 12)).lineLimit(1)
                    } else {
                        Text(next.timeText).font(.system(size: 12)).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(alignment: .leading, spacing: 1) {
                    Text(entry.hasData ? "Ingen flere avtaler" : "Åpne Almanakk")
                        .font(.system(size: 14, weight: .semibold))
                    Text("den neste uka").font(.system(size: 12))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func whenShort(_ item: WidgetItem) -> String {
        if item.start <= entry.date { return "Nå" }
        let cal = WidgetFormat.cal
        let time = WidgetFormat.time.string(from: item.start)
        if cal.isDateInToday(item.start) { return time }
        return WidgetFormat.shortWeekday.string(from: item.start) + " " + time
    }

    private func whenLong(_ item: WidgetItem) -> String {
        let cal = WidgetFormat.cal
        if item.start <= entry.date { return "Nå · til " + WidgetFormat.time.string(from: item.end) }
        let time = WidgetFormat.time.string(from: item.start)
        if cal.isDateInToday(item.start) { return "I dag " + time }
        if cal.isDateInTomorrow(item.start) { return "I morgen " + time }
        return WidgetFormat.weekday.string(from: item.start).capitalized + " " + time
    }
}
