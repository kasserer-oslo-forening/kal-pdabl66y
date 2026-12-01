import SwiftUI

/// Månedsvisning i Fantastical-stil: uker som ruller loddrett, ukenummer, prikker og heldagsfelt.
struct CalendarMonthView: View {
    @EnvironmentObject var calendar: CalendarStore
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var weather: WeatherStore

    @State private var visibleMonth = CalendarMath.startOfMonth(Date())
    @State private var topWeek: Date?
    @State private var selectedDay: DayItem?
    /// Styres fra sidemenyen («+»)
    @Binding var newEvent: EventDraft?
    @State private var openEvent: EventRef?
    /// Dato å åpne på (f.eks. møtet i en invitasjon)
    var focus: Date? = nil
    /// Invitasjon som ikke står i kalenderen, vist i tydelig farge
    var proposal: ProposedEvent? = nil

    /// Mandager fra et halvt år tilbake til ett år fram
    private let weeks: [Date] = {
        let first = CalendarMath.add(.weekOfYear, -26, to: CalendarMath.monday(of: Date()))
        return (0..<80).map { CalendarMath.add(.weekOfYear, $0, to: first) }
    }()

    private let rowHeight: CGFloat = 116

    var body: some View {
        VStack(spacing: 0) {
            header
            weekdayRow
            Divider()
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(weeks, id: \.self) { monday in
                        WeekRow(monday: monday, displayedMonth: visibleMonth, height: rowHeight,
                                onTap: { selectedDay = DayItem(date: $0) },
                                onEventTap: { openEvent = EventRef(id: $0.id) },
                                proposal: proposal)
                        .id(monday)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollPosition(id: $topWeek, anchor: .top)
            .refreshable { await calendar.reload(around: visibleMonth) }
        }
        .overlay(alignment: .top) { accessBanner }
        .onAppear {
            if topWeek == nil {
                let day = focus ?? Date()
                visibleMonth = CalendarMath.startOfMonth(day)
                topWeek = CalendarMath.add(.weekOfYear, -1, to: CalendarMath.monday(of: day))
            }
        }
        .task { await calendar.ensureLoaded(around: visibleMonth) }
        .task { await weather.refreshIfNeeded() }
        .onChange(of: topWeek) { _, monday in
            guard let monday else { return }
            // Måneden som fyller mest av skjermen: torsdagen i uke nr. 2 fra toppen
            let month = CalendarMath.startOfMonth(CalendarMath.add(.day, 10, to: monday))
            if month != visibleMonth { visibleMonth = month }
        }
        .onChange(of: visibleMonth) { _, month in
            Task { await calendar.ensureLoaded(around: month) }
        }
        .sheet(item: $selectedDay) { day in
            DayEventsView(day: day.date) {
                // Vent til dagslista er lukket før skjemaet åpnes
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { newEvent = EventDraft.at(day.date) }
            }
                .presentationDetents([.medium, .large])
        }
        .sheet(item: $newEvent) { draft in
            EventEditorView(draft: draft)
        }
        .sheet(item: $openEvent) { ref in
            NavigationStack { EventDetailView(eventID: ref.id, fitsSheet: true) }
        }
    }

    // MARK: Topp

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            // Lavere månedsnavn (ca. 22 pt), samme som Almanakk (Tor 30.11.2026)
            Button { goToToday() } label: {
                (Text(monthName) + Text(" ") + Text(yearText).foregroundColor(.red))
                    .font(.title2.weight(.bold))
            }
            .buttonStyle(.plain)
            .accessibilityHint("Gå til i dag")
            Spacer()
            if calendar.isLoading { ProgressView().controlSize(.small) }
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 8)
    }

    private var monthName: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "nb_NO")
        f.dateFormat = "LLLL"
        return f.string(from: visibleMonth)
    }

    private var yearText: String { String(CalendarMath.cal.component(.year, from: visibleMonth)) }

    private var weekdayRow: some View {
        HStack(spacing: 0) {
            ForEach(Array(["M", "T", "O", "T", "F", "L", "S"].enumerated()), id: \.offset) { _, name in
                Text(name)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(.bottom, 6)
    }

    // MARK: Knapper og banner

    private func goToToday() {
        withAnimation { topWeek = CalendarMath.add(.weekOfYear, -1, to: CalendarMath.monday(of: Date())) }
    }

    @ViewBuilder
    private var accessBanner: some View {
        if let account = calendar.googleAccounts.first(where: { calendar.needsAccess.contains($0.id) }) {
            Button {
                Task {
                    await calendar.grantAccess(account)
                    await calendar.reload(around: visibleMonth)
                }
            } label: {
                Label("Gi Brev tilgang til kalenderen for \(account.email)", systemImage: "calendar.badge.exclamationmark")
                    .font(.subheadline.weight(.semibold))
                    .padding(12)
                    .frame(maxWidth: .infinity)
                    .background(Theme.accent, in: RoundedRectangle(cornerRadius: 12))
                    .foregroundStyle(.white)
            }
            .padding(.horizontal)
            .padding(.top, 110)
        } else if calendar.googleAccounts.isEmpty {
            Text("Legg til Gmail-kontoen med «Logg inn med Google» for å se kalenderen.")
                .font(.footnote)
                .padding(12)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
                .padding(.top, 110)
        }
    }
}

struct DayItem: Identifiable {
    let date: Date
    var id: Date { date }
}

struct EventRef: Identifiable {
    let id: String
}

// MARK: Uke og dag

struct WeekRow: View {
    let monday: Date
    let displayedMonth: Date
    let height: CGFloat
    let onTap: (Date) -> Void
    let onEventTap: (CalEvent) -> Void
    var proposal: ProposedEvent? = nil
    /// Blå månedskant (av i invitasjonens ukestripe)
    var showsMonthBorder = true
    @EnvironmentObject var calendar: CalendarStore

    var body: some View {
        GeometryReader { geo in
        let cellWidth = geo.size.width / 7
        HStack(spacing: 0) {
            ForEach(0..<7, id: \.self) { i in
                let day = CalendarMath.add(.day, i, to: monday)
                DayCell(day: day,
                        weekNumber: i == 0 ? CalendarMath.weekNumber(day) : nil,
                        inMonth: CalendarMath.sameMonth(day, displayedMonth),
                        events: calendar.events(on: day),
                        border: showsMonthBorder ? monthBorder(day, index: i) : [],
                        onEventTap: onEventTap,
                        proposal: proposal)
                    // Fast bredde: lange navn klippes inne i ruta i stedet for å gjøre kolonnen bredere
                    .frame(width: cellWidth, height: height, alignment: .topLeading)
                    .clipped()
                    .contentShape(Rectangle())
                    .onTapGesture { onTap(day) }
                    .overlay(alignment: .leading) {
                        if i > 0 { Rectangle().fill(Color(.separator).opacity(0.5)).frame(width: 0.5) }
                    }
            }
        }
        }
        .frame(height: height)
        .overlay(alignment: .bottom) { Rectangle().fill(Color(.separator).opacity(0.6)).frame(height: 0.5) }
    }

    /// Kantene der måneden som vises grenser mot en annen måned (blå linje som i Fantastical)
    private func monthBorder(_ day: Date, index: Int) -> Edge.Set {
        guard CalendarMath.sameMonth(day, displayedMonth) else { return [] }
        func inMonth(_ offset: Int) -> Bool {
            CalendarMath.sameMonth(CalendarMath.add(.day, offset, to: day), displayedMonth)
        }
        var edges: Edge.Set = []
        if !inMonth(-7) { edges.insert(.top) }
        if !inMonth(7) { edges.insert(.bottom) }
        if index > 0 && !inMonth(-1) { edges.insert(.leading) }
        if index < 6 && !inMonth(1) { edges.insert(.trailing) }
        return edges
    }
}

/// Blå strek langs kantene av måneden
struct MonthBorder: View {
    let edges: Edge.Set
    private let width: CGFloat = 2

    var body: some View {
        ZStack {
            if edges.contains(.top) {
                VStack { Rectangle().fill(Theme.accent).frame(height: width); Spacer(minLength: 0) }
            }
            if edges.contains(.bottom) {
                VStack { Spacer(minLength: 0); Rectangle().fill(Theme.accent).frame(height: width) }
            }
            if edges.contains(.leading) {
                HStack { Rectangle().fill(Theme.accent).frame(width: width); Spacer(minLength: 0) }
            }
            if edges.contains(.trailing) {
                HStack { Spacer(minLength: 0); Rectangle().fill(Theme.accent).frame(width: width) }
            }
        }
        .allowsHitTesting(false)
    }
}

struct DayCell: View {
    let day: Date
    let weekNumber: Int?
    let inMonth: Bool
    let events: [CalEvent]
    var border: Edge.Set = []
    var onEventTap: (CalEvent) -> Void = { _ in }
    var proposal: ProposedEvent? = nil
    @EnvironmentObject var calendar: CalendarStore
    @EnvironmentObject var weather: WeatherStore

    private let maxLines = 4

    /// Forslaget vises på dagen det gjelder, så lenge det ikke allerede står i kalenderen
    private var shownProposal: ProposedEvent? {
        guard let proposal, proposal.covers(day),
              !events.contains(where: { $0.title == proposal.title }) else { return nil }
        return proposal
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .top, spacing: 0) {
                if let weekNumber {
                    // Ukenummer som tall, aldri «CW» (Tor 30.11.2026)
                    Text("\(weekNumber)").font(.system(size: 10, weight: .bold))
                        .accessibilityLabel("Uke \(weekNumber)")
                    .foregroundStyle(isCurrentWeek ? Theme.accent : .secondary)
                }
                Spacer(minLength: 0)
                if let w = weather.weather(on: day) {
                    Image(systemName: w.icon)
                        .symbolRenderingMode(.multicolor)
                        .font(.system(size: 10))
                        .padding(.trailing, 2)
                }
                dayLabel
            }
            .padding(.horizontal, 3)
            .frame(height: 24)

            if let shownProposal { ProposalLine(proposal: shownProposal) }
            let lines = shownProposal == nil ? maxLines : maxLines - 1
            let shown = events.count > lines ? Array(events.prefix(lines - 1)) : events
            ForEach(shown) { event in
                EventLine(event: event, calendar: calendar.calendar(event.calendarKey))
                    .contentShape(Rectangle())
                    .onTapGesture { onEventTap(event) }
            }
            if events.count > lines {
                Text("\(events.count - shown.count) til …")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 3)
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 4)
        .background(inMonth ? Theme.background : Color(.secondarySystemBackground),
                    ignoresSafeAreaEdges: [])
        .overlay { MonthBorder(edges: border) }
        .overlay {
            if shownProposal != nil {
                Rectangle().strokeBorder(ProposalLine.color, lineWidth: 2).allowsHitTesting(false)
            }
        }
        .clipped()
    }

    private var isToday: Bool { CalendarMath.cal.isDateInToday(day) }
    private var isCurrentWeek: Bool { CalendarMath.cal.isDate(day, equalTo: Date(), toGranularity: .weekOfYear) }

    @ViewBuilder
    private var dayLabel: some View {
        let number = CalendarMath.day(day)
        if isToday {
            Text("\(number)")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.white)
                .frame(minWidth: 22, minHeight: 22)
                .background(Theme.accent, in: Capsule())
        } else if number == 1 {
            Text(Self.firstOfMonth.string(from: day))
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(Color.gray, in: Capsule())
        } else {
            Text("\(number)")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(inMonth ? Color.primary : Color.secondary)
                .padding(.trailing, 2)
        }
    }

    private static let firstOfMonth: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "nb_NO")
        f.dateFormat = "d. MMM"
        return f
    }()
}

struct EventLine: View {
    let event: CalEvent
    let calendar: GCalendar?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let color = calendar?.color ?? Theme.accent
        if event.allDay || event.end.timeIntervalSince(event.start) >= 20 * 3600 {
            Text(event.title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(calendar?.text(for: scheme) ?? color)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 3)
                .padding(.vertical, 1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .clipped()
                .background(color.opacity(scheme == .dark ? 0.32 : 0.22), ignoresSafeAreaEdges: [])
        } else {
            HStack(spacing: 3) {
                Circle().fill(color).frame(width: 7, height: 7)
                Text(event.title)
                    .font(.system(size: 11))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .padding(.leading, 3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .clipped()
        }
    }
}

// MARK: Dagsliste

struct DayEventsView: View {
    let day: Date
    let onNew: () -> Void
    @EnvironmentObject var calendar: CalendarStore
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var weather: WeatherStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        NavigationStack {
            List {
                let events = calendar.events(on: day)
                if let w = weather.weather(on: day) {
                    HStack(spacing: 8) {
                        Image(systemName: w.icon).symbolRenderingMode(.multicolor)
                        Text(w.temperatureText)
                        Spacer()
                        Text("Yr").font(.caption2).foregroundStyle(.secondary)
                    }
                    .font(.subheadline)
                }
                if events.isEmpty {
                    Text("Ingen hendelser").foregroundStyle(.secondary)
                }
                ForEach(events) { event in
                    let cal = calendar.calendar(event.calendarKey)
                    NavigationLink {
                        EventDetailView(eventID: event.id)
                    } label: {
                    HStack(alignment: .top, spacing: 10) {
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
                    }
                }
            }
            .listStyle(.plain)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        dismiss()
                        onNew()
                    } label: { Image(systemName: "plus") }
                }
            }
        }
    }

    private var title: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "nb_NO")
        f.dateFormat = "EEEE d. MMMM"
        return f.string(from: day).capitalizedFirst
    }

    private func timeText(_ e: CalEvent) -> String {
        if e.allDay { return "Hele dagen" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "nb_NO")
        f.dateFormat = "HH:mm"
        return "\(f.string(from: e.start))–\(f.string(from: e.end))"
    }
}

// MARK: - Invitasjon i kalenderen (Tor 1.12.2026)

/// Et møte du er invitert til, men som ikke står i kalenderen ennå
struct ProposedEvent: Equatable {
    var title: String
    var start: Date
    var end: Date
    var allDay: Bool

    func covers(_ day: Date) -> Bool {
        let cal = CalendarMath.cal
        let first = cal.startOfDay(for: start)
        let last = cal.startOfDay(for: max(start, allDay ? end.addingTimeInterval(-1) : end))
        let d = cal.startOfDay(for: day)
        return d >= first && d <= last
    }
}

extension Invitation {
    var proposal: ProposedEvent { ProposedEvent(title: title, start: start, end: end, allDay: allDay) }
}

/// Forslaget i en dagsrute: oransje med stiplet kant, lett å skille fra møtene du har
struct ProposalLine: View {
    let proposal: ProposedEvent
    static let color = Color.orange

    private static let time: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "nb_NO"); f.dateFormat = "HH:mm"; return f
    }()

    var body: some View {
        Text(proposal.allDay ? proposal.title : "\(Self.time.string(from: proposal.start)) \(proposal.title)")
            .font(.caption2.weight(.bold))
            .foregroundStyle(.black)
            .lineLimit(1)
            .padding(.horizontal, 3)
            .padding(.vertical, 1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Self.color, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(.white.opacity(0.85), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
            }
            .padding(.horizontal, 2)
            .accessibilityLabel("Invitasjon: \(proposal.title)")
    }
}

/// Uka møtet er i, rett under invitasjonen – samme ruter som kalenderen. Trykk åpner hele kalenderen.
struct InvitationWeek: View {
    let invitation: Invitation
    @EnvironmentObject var calendar: CalendarStore
    @State private var open = false

    var body: some View {
        let month = CalendarMath.startOfMonth(invitation.start)
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(Array(["M", "T", "O", "T", "F", "L", "S"].enumerated()), id: \.offset) { _, name in
                    Text(name)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.vertical, 6)
            WeekRow(monday: CalendarMath.monday(of: invitation.start), displayedMonth: month, height: 116,
                    onTap: { _ in open = true }, onEventTap: { _ in open = true },
                    proposal: invitation.proposal, showsMonthBorder: false)
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color(.separator).opacity(0.6), lineWidth: 0.5)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Kalenderen uka møtet er i")
        .task { await calendar.ensureLoaded(around: month) }
        .sheet(isPresented: $open) {
            CalendarSheet(focus: invitation.start, proposal: invitation.proposal)
        }
    }
}

/// Kalenderen som ark (fra leseren), med eget «+»-skjema
struct CalendarSheet: View {
    var focus: Date?
    var proposal: ProposedEvent?
    @State private var newEvent: EventDraft?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            CalendarMonthView(newEvent: $newEvent, focus: focus, proposal: proposal)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button { dismiss() } label: { Label("Ferdig", systemImage: "checkmark") }
                    }
                    ToolbarItemGroup(placement: .bottomBar) {
                        Spacer()
                        Button { newEvent = EventDraft.at(focus ?? Date()) } label: {
                            Label("Ny hendelse", systemImage: "plus")
                        }
                        .buttonStyle(.glassProminent)
                        .tint(Theme.accent)
                    }
                }
        }
    }
}
