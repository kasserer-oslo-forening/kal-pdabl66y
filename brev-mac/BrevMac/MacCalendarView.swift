import SwiftUI

/// Månedskalender på Macen (Tor 2.12.2026), som på iPhone: alle Google-kalenderne dine i én måned,
/// med fargene fra kalenderne. Klikk på en dag for å se den til høyre. Vindu: Vindu → Kalender (⌘⌥K).
struct MacCalendarView: View {
    @EnvironmentObject var calendar: CalendarStore
    @State private var month = CalendarMath.startOfMonth(Date())
    @State private var selected = CalendarMath.cal.startOfDay(for: Date())
    @State private var bareEgne = false

    private let cal = CalendarMath.cal

    private static let monthTitle: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "nb_NO"); f.dateFormat = "LLLL yyyy"; return f
    }()
    private static let dayTitle: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "nb_NO"); f.dateFormat = "EEEE d. MMMM yyyy"; return f
    }()
    private static let time: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "nb_NO"); f.dateFormat = "HH:mm"; return f
    }()

    /// Seks uker fra mandagen før den første i måneden
    private var days: [Date] {
        let first = month
        let weekday = cal.component(.weekday, from: first)
        let offset = (weekday - cal.firstWeekday + 7) % 7
        let start = cal.date(byAdding: .day, value: -offset, to: first) ?? first
        return (0..<42).compactMap { cal.date(byAdding: .day, value: $0, to: start) }
    }

    private func events(_ day: Date) -> [CalEvent] {
        let list = calendar.events(on: day)
        return (bareEgne ? list.filter { calendar.isOwn($0.calendarKey) } : list)
            .sorted { ($0.allDay ? 0 : 1, $0.start) < ($1.allDay ? 0 : 1, $1.start) }
    }

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                weekdayHeader
                GeometryReader { geo in
                    let h = geo.size.height / 6
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 0) {
                        ForEach(days, id: \.self) { day in
                            dayCell(day).frame(height: h)
                        }
                    }
                }
            }
            .frame(minWidth: 620)
            dayDetail
                .frame(minWidth: 260, idealWidth: 300, maxWidth: 380)
        }
        .navigationTitle(Self.monthTitle.string(from: month).capitalizedFirst)
        .toolbar {
            ToolbarItemGroup {
                Button { flytt(-1) } label: { Label("Forrige måned", systemImage: "chevron.left") }
                    .keyboardShortcut(.leftArrow, modifiers: .command)
                Button("I dag") {
                    month = CalendarMath.startOfMonth(Date())
                    selected = cal.startOfDay(for: Date())
                }
                .keyboardShortcut("t", modifiers: .command)
                Button { flytt(1) } label: { Label("Neste måned", systemImage: "chevron.right") }
                    .keyboardShortcut(.rightArrow, modifiers: .command)
            }
            ToolbarItem {
                Toggle(isOn: $bareEgne) { Label("Bare mine kalendere", systemImage: "person.crop.circle") }
                    .help("Skjul kalendere andre har delt med deg")
            }
            ToolbarItem {
                Button { Task { await calendar.reload(around: month) } } label: {
                    Label("Oppdater", systemImage: "arrow.clockwise")
                }
            }
        }
        .task(id: month) {
            await calendar.loadCalendarsIfNeeded()
            await calendar.ensureLoaded(around: month)
        }
        .overlay {
            if calendar.googleAccounts.isEmpty {
                ContentUnavailableView("Ingen Google-kalender", systemImage: "calendar",
                                       description: Text("Kalenderen bruker Google-kontoene dine i Brev. Logg inn med Google under Innstillinger → Kontoer."))
            }
        }
    }

    private func flytt(_ months: Int) {
        month = cal.date(byAdding: .month, value: months, to: month).map(CalendarMath.startOfMonth) ?? month
    }

    private var weekdayHeader: some View {
        HStack(spacing: 0) {
            ForEach(["man", "tir", "ons", "tor", "fre", "lør", "søn"], id: \.self) { d in
                Text(d).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(.vertical, 6)
        .overlay(alignment: .bottom) { Divider() }
    }

    private func dayCell(_ day: Date) -> some View {
        let inMonth = cal.isDate(day, equalTo: month, toGranularity: .month)
        let today = cal.isDateInToday(day)
        let isSelected = cal.isDate(day, inSameDayAs: selected)
        let list = events(day)
        return VStack(alignment: .leading, spacing: 2) {
            HStack {
                Spacer()
                Text("\(cal.component(.day, from: day))")
                    .font(.callout.weight(today ? .bold : .regular))
                    .foregroundStyle(today ? .white : (inMonth ? .primary : .secondary))
                    .frame(width: 24, height: 24)
                    .background(today ? Theme.accent : .clear, in: Circle())
            }
            ForEach(list.prefix(4)) { e in
                HStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(calendar.calendar(e.calendarKey)?.color ?? .gray)
                        .frame(width: 3)
                    Text(e.allDay ? e.title : "\(Self.time.string(from: e.start)) \(e.title)")
                        .font(.caption)
                        .lineLimit(1)
                }
                .frame(height: 14)
            }
            if list.count > 4 {
                Text("+\(list.count - 4) til").font(.caption2).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(isSelected ? Theme.accent.opacity(0.12) : (inMonth ? Color.clear : Color.secondary.opacity(0.05)))
        .overlay(Rectangle().stroke(Color.secondary.opacity(0.15), lineWidth: 0.5))
        .contentShape(Rectangle())
        .onTapGesture {
            selected = day
            if !inMonth { month = CalendarMath.startOfMonth(day) }
        }
    }

    private var dayDetail: some View {
        let list = events(selected)
        return VStack(alignment: .leading, spacing: 0) {
            Text(Self.dayTitle.string(from: selected).capitalizedFirst)
                .font(.headline)
                .padding(14)
            Divider()
            if list.isEmpty {
                ContentUnavailableView("Ingenting denne dagen", systemImage: "calendar")
            } else {
                List(list) { e in
                    HStack(alignment: .top, spacing: 8) {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(calendar.calendar(e.calendarKey)?.color ?? .gray)
                            .frame(width: 4)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(e.title).fontWeight(.semibold)
                            Text(e.allDay ? "Hele dagen" : "\(Self.time.string(from: e.start))–\(Self.time.string(from: e.end))")
                                .font(.callout).foregroundStyle(.secondary)
                            if let location = e.location, !location.isEmpty {
                                Label(location, systemImage: "mappin.and.ellipse").font(.caption).foregroundStyle(.secondary)
                            }
                            if let name = calendar.calendar(e.calendarKey)?.name {
                                Text(name).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(.vertical, 3)
                }
                .listStyle(.inset)
            }
        }
    }
}
