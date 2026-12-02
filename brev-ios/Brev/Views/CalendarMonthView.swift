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
    /// Antall uker på skjermen (Almanakk har dette som innstilling)
    var visibleWeeks = 5
    @Environment(\.horizontalSizeClass) private var bredde
    /// Dagen som vises til høyre på den indre skjermen
    @State private var valgtDag = CalendarMath.cal.startOfDay(for: Date())

    /// Mandager fra et halvt år tilbake til ett år fram
    private let weeks: [Date] = {
        let first = CalendarMath.add(.weekOfYear, -26, to: CalendarMath.monday(of: Date()))
        return (0..<80).map { CalendarMath.add(.weekOfYear, $0, to: first) }
    }()

    var body: some View {
        // Indre skjerm (bred): måneden til venstre og dagen til høyre, delt ved bretten (Tor 30.11.2026)
        if bredde == .regular {
            HStack(spacing: 0) {
                maned.frame(maxWidth: .infinity)
                Divider()
                DayEventsView(day: valgtDag, iPanel: true) { newEvent = EventDraft.at(valgtDag) }
                    .frame(maxWidth: .infinity)
            }
        } else {
            maned
        }
    }

    private var maned: some View {
        VStack(spacing: 0) {
            header
            weekdayRow
            Divider()
            GeometryReader { geo in
            // Høyden deles likt på antall uker, så skjermen alltid viser hele uker (også nederst)
            let rowHeight = geo.size.height / CGFloat(max(2, visibleWeeks))
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(weeks, id: \.self) { monday in
                        WeekRow(monday: monday, displayedMonth: visibleMonth, height: rowHeight,
                                onTap: { dag in
                                    if bredde == .regular { valgtDag = dag } else { selectedDay = DayItem(date: dag) }
                                },
                                onEventTap: { openEvent = EventRef(id: $0.id) },
                                proposal: proposal)
                        .id(monday)
                    }
                }
                .scrollTargetLayout()
            }
            // Snapper til hele uker når du slipper, som i Fantastical
            .scrollTargetBehavior(.viewAligned(limitBehavior: .never))
            .scrollPosition(id: $topWeek, anchor: .top)
            .frame(height: geo.size.height)
            .clipped()
            .refreshable { await calendar.reload(around: visibleMonth) }
            }
            // Ukene går helt ned til skjermkanten (under hjem-streken), som i Fantastical
            .ignoresSafeArea(.container, edges: .bottom)
        }
        .overlay(alignment: .top) { accessBanner }
        // Valg-haptikk når du trykker på en dag (Tor 30.11.2026)
        .sensoryFeedback(.selection, trigger: selectedDay?.date)
        .sensoryFeedback(.selection, trigger: valgtDag)
        .onAppear {
            if topWeek == nil {
                let day = focus ?? Date()
                visibleMonth = CalendarMath.startOfMonth(day)
                valgtDag = CalendarMath.cal.startOfDay(for: day)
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
                Task { try? await Task.sleep(for: .seconds(0.45)); newEvent = EventDraft.at(day.date) }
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
            // Lavere månedsnavn (ca. 22 pt), så kalenderen får plassen på den lave skjermen (Tor 30.11.2026)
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
            // Norske ukedager som én bokstav, som i Apples Kalender (Tor 30.11.2026)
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

/// Mål for linjene i en dagsrute
enum CellMetrics {
    static let header: CGFloat = 30
    static let line: CGFloat = 16
    static let bar: CGFloat = 15

    static func lines(for height: CGFloat) -> Int { max(1, Int((height - header - 1) / line)) }

    /// Heldags- og flerdagshendelser tegnes som bånd over dagene
    static func isSpanning(_ e: CalEvent) -> Bool {
        e.allDay || e.end.timeIntervalSince(e.start) >= 20 * 3600
    }
}

/// Et bånd for én hendelse innen én uke
struct WeekSpan: Identifiable {
    let event: CalEvent
    let startCol: Int
    let endCol: Int
    var lane = 0
    var id: String { event.id }
}

struct WeekRow: View {
    let monday: Date
    let displayedMonth: Date
    let height: CGFloat
    let onTap: (Date) -> Void
    let onEventTap: (CalEvent) -> Void
    /// Invitasjon som ikke står i kalenderen ennå (Brev): vises i oransje
    var proposal: ProposedEvent? = nil
    var showsMonthBorder = true
    var showsWeekNumber = true
    /// Under en invitasjon: alt annet dempes, så møtet skiller seg ut (Tor 2.12.2026)
    var dimOthers = false
    @EnvironmentObject var calendar: CalendarStore
    @Environment(\.colorScheme) private var scheme

    /// Trykk på invitasjonen åpner dagen (den finnes ikke i kalenderen ennå)
    private func tapped(_ event: CalEvent) {
        if event.isProposal { onTap(CalendarMath.cal.startOfDay(for: event.start)) } else { onEventTap(event) }
    }

    var body: some View {
        let days = (0..<7).map { CalendarMath.add(.day, $0, to: monday) }
        let dayEvents = days.map { day -> [CalEvent] in
            var list = calendar.events(on: day)
            if let proposal {
                if let id = proposal.existingID, let i = list.firstIndex(where: { $0.id == id }) {
                    // Står alt i kalenderen: den hendelsen vises i oransje med hake, først på dagen
                    let e = list.remove(at: i)
                    list.insert(e.markedAsInvitation(), at: 0)
                } else if proposal.existingID == nil, proposal.covers(day) {
                    list.insert(proposal.asEvent(), at: 0)
                }
            }
            return list
        }
        let spans = Self.layout(dayEvents)
        let totalLines = CellMetrics.lines(for: height)

        GeometryReader { geo in
        let cellWidth = geo.size.width / 7
        ZStack(alignment: .topLeading) {
            HStack(spacing: 0) {
                ForEach(0..<7, id: \.self) { i in
                    let day = days[i]
                    let covering = spans.filter { $0.startCol <= i && $0.endCol >= i }
                    let lanes = covering.map { $0.lane + 1 }.max() ?? 0
                    DayCell(day: day,
                            weekNumber: i == 0 && showsWeekNumber ? CalendarMath.weekNumber(day) : nil,
                            inMonth: CalendarMath.sameMonth(day, displayedMonth),
                            timedEvents: dayEvents[i].filter { !CellMetrics.isSpanning($0) },
                            reservedLanes: min(lanes, totalLines),
                            hiddenSpans: covering.filter { $0.lane >= totalLines }.count,
                            totalLines: totalLines,
                            border: showsMonthBorder ? monthBorder(day, index: i) : [],
                            onEventTap: tapped,
                            highlighted: proposal?.covers(day) == true,
                            dimOthers: dimOthers)
                        .frame(width: cellWidth, height: height, alignment: .topLeading)
                        .clipped()
                        .contentShape(Rectangle())
                        .onTapGesture { onTap(day) }
                        .overlay(alignment: .leading) {
                            if i > 0 { Rectangle().fill(Color(.separator).opacity(0.5)).frame(width: 0.5) }
                        }
                }
            }

            // Bånd for heldags- og flerdagshendelser: ett bånd med navnet én gang
            ForEach(spans.filter { $0.lane < totalLines }) { span in
              // Knapp (ikke trykkgest): trykkmarkering og VoiceOver
              Button { tapped(span.event) } label: {
              if span.event.isProposal {
                ProposalLine(event: span.event)
                    .frame(width: CGFloat(span.endCol - span.startCol + 1) * cellWidth - 3, height: CellMetrics.bar)
              } else {
                let cal = calendar.calendar(span.event.calendarKey)
                let color = cal?.color ?? Theme.accent
                let width = CGFloat(span.endCol - span.startCol + 1) * cellWidth - 3
                Text(span.event.title)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(cal?.text(for: scheme) ?? color)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 4)
                    .frame(width: width, height: CellMetrics.bar, alignment: .leading)
                    .clipped()
                    .background(color.opacity(scheme == .dark ? 0.30 : 0.22),
                                in: RoundedRectangle(cornerRadius: 3))
                    .opacity(dimOthers ? 0.35 : 1)
                    .contentShape(Rectangle())
              }
              }
              .buttonStyle(.plain)
              .offset(x: CGFloat(span.startCol) * cellWidth + 1.5,
                      y: CellMetrics.header + CGFloat(span.lane) * CellMetrics.line)
            }
        }
        }
        .frame(height: height)
        .overlay(alignment: .bottom) { Rectangle().fill(Color(.separator).opacity(0.6)).frame(height: 0.5) }
    }

    /// Fordeler båndene på linjer, så de ikke overlapper (lengste først)
    static func layout(_ dayEvents: [[CalEvent]]) -> [WeekSpan] {
        var spans: [WeekSpan] = []
        var seen = Set<String>()
        for i in 0..<7 {
            for e in dayEvents[i] where CellMetrics.isSpanning(e) && !seen.contains(e.id) {
                seen.insert(e.id)
                var last = i
                while last < 6 && dayEvents[last + 1].contains(where: { $0.id == e.id }) { last += 1 }
                spans.append(WeekSpan(event: e, startCol: i, endCol: last))
            }
        }
        spans.sort { ($0.startCol, $1.endCol - $1.startCol, $0.event.title) < ($1.startCol, $0.endCol - $0.startCol, $1.event.title) }
        var laneEnds: [Int] = []
        for k in spans.indices {
            if let l = laneEnds.firstIndex(where: { $0 < spans[k].startCol }) {
                spans[k].lane = l
                laneEnds[l] = spans[k].endCol
            } else {
                spans[k].lane = laneEnds.count
                laneEnds.append(spans[k].endCol)
            }
        }
        return spans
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
    /// Hendelser med klokkeslett (heldags og flerdags tegnes som bånd av WeekRow)
    let timedEvents: [CalEvent]
    /// Linjer øverst som båndene bruker
    let reservedLanes: Int
    /// Bånd som ikke fikk plass
    let hiddenSpans: Int
    let totalLines: Int
    var border: Edge.Set = []
    var onEventTap: (CalEvent) -> Void = { _ in }
    /// Dagen invitasjonen gjelder: oransje ramme
    var highlighted = false
    /// Demp alt annet enn invitasjonen
    var dimOthers = false
    @EnvironmentObject var calendar: CalendarStore
    @EnvironmentObject var weather: WeatherStore

    /// Samme klokkeslett dagen etter (design-review 1.12.2026)
    private func flyttTilIMorgen(_ event: CalEvent, _ cal: GCalendar) {
        var d = EventDraft.editing(event)
        d.start = CalendarMath.add(.day, 1, to: d.start)
        d.end = CalendarMath.add(.day, 1, to: d.end)
        Task { _ = try? await calendar.save(d, in: cal, scope: .this, send: false) }
    }

    var body: some View {
        let free = max(0, totalLines - reservedLanes)
        let fits = timedEvents.count + hiddenSpans <= free
        let shown = fits ? timedEvents : Array(timedEvents.prefix(max(0, free - 1)))
        let hidden = timedEvents.count - shown.count + hiddenSpans

        VStack(alignment: .leading, spacing: 0) {
            // Datolinja: hvis det ikke er plass til været, droppes været – datoen kuttes aldri
            ViewThatFits(in: .horizontal) {
                headerLine(withWeather: true)
                headerLine(withWeather: false)
            }
            .padding(.horizontal, 3)
            .frame(height: CellMetrics.header - 4)
            .padding(.top, 4)

            Color.clear.frame(height: CGFloat(reservedLanes) * CellMetrics.line)

            ForEach(shown) { event in
                Button { onEventTap(event) } label: {
                    EventLine(event: event, calendar: calendar.calendar(event.calendarKey))
                        .frame(height: CellMetrics.line)
                        .opacity(dimOthers && !event.isProposal ? 0.35 : 1)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                    // Langt trykk på en hendelse: Åpne og Del (design-review 1.12.2026)
                    .contextMenu {
                      if !event.isProposal {
                        Button { onEventTap(event) } label: { Label("Åpne", systemImage: "info.circle") }
                        ShareLink(item: "\(event.title)\n\(event.whenText)") { Label("Del", systemImage: "square.and.arrow.up") }
                        // Bare egne, enkle hendelser (ikke serier, ikke møter med andre)
                        if !event.recurring && !event.attendees.contains(where: { !$0.isSelf }),
                           let cal = calendar.calendar(event.calendarKey) {
                            Button { flyttTilIMorgen(event, cal) } label: { Label("Flytt til i morgen", systemImage: "arrow.turn.up.right") }
                        }
                      }
                    }
            }
            if hidden > 0 {
                Text("\(hidden) til …")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 3)
                    .frame(height: CellMetrics.line)
            }
            Spacer(minLength: 0)
        }
        .background(inMonth ? Theme.background : Color(.secondarySystemBackground),
                    ignoresSafeAreaEdges: [])
        .overlay { MonthBorder(edges: border) }
        .overlay {
            if highlighted {
                Rectangle().strokeBorder(ProposalLine.color, lineWidth: 2).allowsHitTesting(false)
            }
        }
        .clipped()
    }

    private var isToday: Bool { CalendarMath.cal.isDateInToday(day) }
    private var isCurrentWeek: Bool { CalendarMath.cal.isDate(day, equalTo: Date(), toGranularity: .weekOfYear) }

    private func headerLine(withWeather: Bool) -> some View {
        HStack(alignment: .top, spacing: 0) {
            if let weekNumber {
                // Ukenummer som tall, aldri «CW» (Tor 30.11.2026)
                Text("\(weekNumber)").font(.system(size: 10, weight: .bold))
                    .accessibilityLabel("Uke \(weekNumber)")
                .foregroundStyle(isCurrentWeek ? Theme.accent : .secondary)
                .fixedSize()
            }
            Spacer(minLength: 2)
            if withWeather, let w = weather.weather(on: day) {
                Image(systemName: w.icon)
                    .symbolRenderingMode(.multicolor)
                    .font(.system(size: 10))
                    .padding(.trailing, 2)
                    .fixedSize()
            }
            dayLabel.fixedSize()
        }
    }

    @ViewBuilder
    private var dayLabel: some View {
        let number = CalendarMath.day(day)
        if isToday {
            Text(number == 1 ? Self.firstOfMonth.string(from: day) : "\(number)")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.white)
                .padding(.horizontal, number == 1 ? 5 : 0)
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
        if event.isProposal {
            ProposalLine(event: event)
        } else if event.allDay || event.end.timeIntervalSince(event.start) >= 20 * 3600 {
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
    /// I panelet på den indre skjermen (ikke et ark): ingen lukking ved «+»
    var iPanel = false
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
                        if !iPanel { dismiss() }
                        onNew()
                    } label: { Image(systemName: "plus") }
                    .accessibilityLabel("Ny hendelse")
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

// MARK: - Invitasjon i kalenderen (Brev, Tor 1.12.2026)

/// Et møte du er invitert til, men som ikke står i kalenderen ennå
struct ProposedEvent: Equatable {
    static let key = "__brev_invitasjon"
    /// Hendelsen som allerede ligger i kalenderen (samme møte): vises i oransje med hake, ikke som ny
    static let existingKey = "__brev_invitasjon_finnes"
    var title: String
    var start: Date
    var end: Date
    var allDay: Bool
    var existingID: String? = nil
    var existingTitle: String? = nil

    /// Finnes møtet alt i kalenderen – ordrett, eller lagt inn for hånd med et litt annet navn? (Tor 2.12.2026)
    /// Samme dag og tid som overlapper, og navnet likt, det ene inneholder det andre eller de deler de fleste ordene.
    /// Samme start og slutt regnes også som samme møte.
    @MainActor
    func checked(against calendar: CalendarStore) -> ProposedEvent {
        var p = self
        p.existingID = nil
        p.existingTitle = nil
        let cal = CalendarMath.cal
        var day = cal.startOfDay(for: start)
        let last = cal.startOfDay(for: max(start, allDay ? end.addingTimeInterval(-1) : end))
        var best: (CalEvent, Int)?
        while day <= last {
            // Bare dine egne kalendere teller – ikke kalendere andre har delt med deg (Tor 2.12.2026)
            for e in calendar.events(on: day) where calendar.isOwn(e.calendarKey) {
                let overlaps = allDay || e.allDay ? cal.isDate(e.start, inSameDayAs: start) || (e.start < end && e.end > start)
                                                  : (e.start < end && e.end > start)
                guard overlaps else { continue }
                let score = Self.similarity(title, e.title)
                    + (abs(e.start.timeIntervalSince(start)) < 60 && abs(e.end.timeIntervalSince(end)) < 60 ? 2 : 0)
                if score >= 2, score > (best?.1 ?? 0) { best = (e, score) }
            }
            day = cal.date(byAdding: .day, value: 1, to: day) ?? last.addingTimeInterval(1)
        }
        if let (e, _) = best {
            p.existingID = e.id
            p.existingTitle = e.title
        }
        return p
    }

    /// 3 = samme navn, 2 = det ene inneholder det andre eller de fleste ordene er like, 0 = ulike
    static func similarity(_ a: String, _ b: String) -> Int {
        func words(_ s: String) -> [String] {
            s.lowercased().folding(options: .diacriticInsensitive, locale: Locale(identifier: "nb_NO"))
                .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { $0.count > 1 }
        }
        let wa = words(a), wb = words(b)
        guard !wa.isEmpty, !wb.isEmpty else { return 0 }
        let ja = wa.joined(separator: " "), jb = wb.joined(separator: " ")
        if ja == jb { return 3 }
        if (ja.count >= 4 && jb.contains(ja)) || (jb.count >= 4 && ja.contains(jb)) { return 2 }
        let sa = Set(wa), sb = Set(wb)
        let common = Double(sa.intersection(sb).count)
        return common / Double(min(sa.count, sb.count)) >= 0.6 ? 2 : 0
    }

    func covers(_ day: Date) -> Bool {
        let cal = CalendarMath.cal
        let first = cal.startOfDay(for: start)
        let last = cal.startOfDay(for: max(start, allDay ? end.addingTimeInterval(-1) : end))
        let d = cal.startOfDay(for: day)
        return d >= first && d <= last
    }

    func asEvent() -> CalEvent {
        CalEvent(id: Self.key, calendarKey: Self.key, eventID: Self.key, title: title,
                 start: start, end: end, allDay: allDay, location: nil, notes: nil, recurringEventID: nil)
    }
}

extension CalEvent {
    var isProposal: Bool { calendarKey == ProposedEvent.key || calendarKey == ProposedEvent.existingKey }
    /// Møtet fra invitasjonen ligger alt i kalenderen
    var isExistingProposal: Bool { calendarKey == ProposedEvent.existingKey }

    func markedAsInvitation() -> CalEvent {
        CalEvent(id: id, calendarKey: ProposedEvent.existingKey, eventID: eventID, title: title,
                 start: start, end: end, allDay: allDay, location: location, notes: notes, recurringEventID: recurringEventID)
    }
}

extension Invitation {
    var proposal: ProposedEvent { ProposedEvent(title: title, start: start, end: end, allDay: allDay) }
}

/// Invitasjonen i en dagsrute: oransje med stiplet kant, lett å skille fra møtene du har
struct ProposalLine: View {
    let event: CalEvent
    static let color = Color.orange

    private static let time: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "nb_NO"); f.dateFormat = "HH:mm"; return f
    }()

    var body: some View {
        Text((event.isExistingProposal ? "✓ " : "") + (CellMetrics.isSpanning(event) ? event.title : "\(Self.time.string(from: event.start)) \(event.title)"))
            .font(.caption2.weight(.bold))
            .foregroundStyle(.black)
            .lineLimit(1)
            .padding(.horizontal, 3)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(Self.color, in: RoundedRectangle(cornerRadius: 3, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .strokeBorder(.white.opacity(0.85), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
            }
            .padding(.horizontal, 1)
            .accessibilityLabel(event.isExistingProposal ? "Står i kalenderen: \(event.title)" : "Invitasjon: \(event.title)")
    }
}

/// Uka møtet er i, rett under invitasjonen – samme ruter som kalenderen. Måned og år står over,
/// og du kan vise uka før og etter. Trykk på en dag åpner hele kalenderen der.
struct InvitationWeek: View {
    /// Møtet eller hendelsen som vises i uka (fra en invitasjon eller et forslag Brev fant i e-posten)
    let event: ProposedEvent
    var isCancelled = false
    /// «Legg til»: legger møtet i din egen kalender (Ja gjør det samme av seg selv)
    var onAdd: () async -> String? = { nil }
    @State private var adding = false
    @State private var addNote: String?
    @EnvironmentObject var calendar: CalendarStore
    @State private var open = false
    @State private var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let monthYear: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "nb_NO"); f.dateFormat = "LLLL yyyy"; return f
    }()
    private static let day: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "nb_NO"); f.dateFormat = "EEEE d."; return f
    }()

    private static let time: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "nb_NO"); f.dateFormat = "HH:mm"; return f
    }()

    /// Linja som sier rett ut hva og når – og om det alt står i kalenderen
    @ViewBuilder
    private func summary(_ p: ProposedEvent) -> some View {
        let when = Self.day.string(from: p.start) + (p.allDay ? "" : " kl. \(Self.time.string(from: p.start))–\(Self.time.string(from: p.end))")
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if p.existingID != nil {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Står alt i kalenderen").font(.subheadline.weight(.semibold))
                    Text((p.existingTitle.map { $0 == p.title ? "" : "som «\($0)» · " } ?? "") + when)
                        .font(.footnote).foregroundStyle(.secondary)
                }
            } else {
                Text("NYTT")
                    .font(.caption2.weight(.heavy))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(ProposalLine.color, in: Capsule())
                VStack(alignment: .leading, spacing: 1) {
                    Text(p.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                    Text(addNote ?? when).font(.footnote).foregroundStyle(addNote == nil ? ProposalLine.color : .secondary)
                }
            }
            Spacer(minLength: 0)
            if p.existingID == nil && !isCancelled {
                // Liten knapp (Tor 2.12.2026): «Ja» legger møtet inn av seg selv, så dette er bare for når du vil ha det uten å svare
                Button {
                    adding = true
                    Task {
                        addNote = await onAdd()
                        adding = false
                    }
                } label: {
                    if adding { ProgressView().controlSize(.small) }
                    else { Label("Legg til", systemImage: "calendar.badge.plus").labelStyle(.iconOnly) }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .frame(minWidth: 44, minHeight: 44)
                .disabled(adding)
                .accessibilityLabel("Legg i kalenderen")
            }
        }
        .sensoryFeedback(.success, trigger: addNote)
        .padding(.horizontal, 10)
        .padding(.bottom, 6)
        .accessibilityElement(children: .combine)
    }

    var body: some View {
        let month = CalendarMath.startOfMonth(event.start)
        let monday = CalendarMath.monday(of: event.start)
        let weeks = expanded ? [-1, 0, 1] : [0]
        let proposal = event.checked(against: calendar)
        VStack(spacing: 0) {
            // Måned og år tydelig øverst, og dagen møtet er i oransje
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(Self.monthYear.string(from: event.start).capitalizedFirst)
                    .font(.headline)
                Text(Self.day.string(from: event.start))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(ProposalLine.color)
                Spacer(minLength: 4)
                Button {
                    withAnimation(reduceMotion ? nil : .snappy) { expanded.toggle() }
                } label: {
                    Label(expanded ? "Bare denne uka" : "Uka før og etter",
                          systemImage: expanded ? "chevron.up" : "chevron.down")
                        .font(.subheadline)
                }
                .buttonStyle(.borderless)
                .frame(minHeight: 44)
            }
            .padding(.horizontal, 10)
            summary(proposal)
            HStack(spacing: 0) {
                ForEach(Array(["M", "T", "O", "T", "F", "L", "S"].enumerated()), id: \.offset) { _, name in
                    Text(name)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.bottom, 6)
            ForEach(weeks, id: \.self) { offset in
                WeekRow(monday: CalendarMath.add(.weekOfYear, offset, to: monday), displayedMonth: month, height: 116,
                        onTap: { _ in open = true }, onEventTap: { _ in open = true },
                        proposal: proposal, showsMonthBorder: false, showsWeekNumber: false, dimOthers: true)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color(.separator).opacity(0.6), lineWidth: 0.5)
        }
        .task { await calendar.ensureLoaded(around: month) }
        .sheet(isPresented: $open) {
            CalendarSheet(focus: event.start, proposal: proposal)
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

extension InvitationWeek {
    init(invitation: Invitation, onAdd: @escaping () async -> String? = { nil }) {
        self.init(event: invitation.proposal, isCancelled: invitation.isCancelled, onAdd: onAdd)
    }
}
