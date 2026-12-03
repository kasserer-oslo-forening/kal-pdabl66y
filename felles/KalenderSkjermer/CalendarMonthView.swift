// FELLES KALENDERSKJERMER (felles/KalenderSkjermer, fra 3.12.2026): brukes av Almanakk og Brev på iPhone.
// Brev legger invitasjoner og forslag fra e-post oppå (proposal/focus). Se felles/README.md.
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
    /// Dato å åpne på (Brev: møtet i en invitasjon)
    var focus: Date? = nil
    /// Invitasjon som ikke står i kalenderen (Brev), vist i tydelig farge
    var proposal: ProposedEvent? = nil
    @Environment(\.horizontalSizeClass) private var bredde
    /// Dagen som vises til høyre på den indre skjermen (eies av RootView, så «+» i søylen bruker den)
    @Binding var valgtDag: Date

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
                DayEventsView(day: valgtDag, iPanel: true, onOpen: { openEvent = EventRef(id: $0.id) }) {
                    newEvent = EventDraft.at(valgtDag)
                }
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
            let rowHeight = geo.size.height / CGFloat(max(2, settings.visibleWeeks))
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
        .onReceive(NotificationCenter.default.publisher(for: .almanakkIDag)) { _ in
            goToToday()
            valgtDag = CalendarMath.cal.startOfDay(for: Date())
        }
        // Valg-haptikk når du trykker på en dag (Tor 30.11.2026)
        .sensoryFeedback(.selection, trigger: selectedDay?.date)
        .sensoryFeedback(.selection, trigger: valgtDag)
        // Brettes telefonen ut mens dagsarket er oppe, flyttes dagen over i panelet og arket lukkes
        .onChange(of: bredde) { _, ny in
            if ny == .regular, let dag = selectedDay {
                valgtDag = dag.date
                selectedDay = nil
            }
        }
        .onAppear {
            if topWeek == nil {
                let day = focus ?? Date()
                if focus != nil {
                    visibleMonth = CalendarMath.startOfMonth(day)
                    valgtDag = CalendarMath.cal.startOfDay(for: day)
                }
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
                .skjulAngreBoble(calendar)
        }
        .sheet(item: $newEvent) { draft in
            EventEditorView(draft: draft)
        }
        .sheet(item: $openEvent) { ref in
            NavigationStack { EventDetailView(eventID: ref.id, fitsSheet: true) }
        }
        // Angre-boble etter «Skjul» i slettedialogen (3.12.2026)
        .skjulAngreBoble(calendar)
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
            // Ingen snurrende sirkel her: den gjorde linja høyere og dyttet hele kalenderen
            // ned et halvt sekund hver gang appen ble åpnet (Tor 2.12.2026). Oppdateringen skjer stille.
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
                Label("Gi \(KalenderApp.navn) tilgang til kalenderen for \(account.email)", systemImage: "calendar.badge.exclamationmark")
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

    /// Heldags- og flerdagshendelser tegnes som bånd over dagene. Det samme gjør hendelser med
    /// klokkeslett som går over midnatt, som nattevakter (Tor 1.12.2026, som i Fantastical).
    /// En hendelse som slutter nøyaktig ved midnatt, regnes ikke som at den går over.
    static func isSpanning(_ e: CalEvent) -> Bool {
        if e.allDay || e.end.timeIntervalSince(e.start) >= 20 * 3600 { return true }
        let lastMoment = e.end.addingTimeInterval(-1)
        return lastMoment > e.start && !CalendarMath.cal.isDate(e.start, inSameDayAs: lastMoment)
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
              if span.event.isProposal {
                ProposalLine(event: span.event)
                    .frame(width: CGFloat(span.endCol - span.startCol + 1) * cellWidth - 3, height: CellMetrics.bar)
                    .contentShape(Rectangle())
                    .onTapGesture { tapped(span.event) }
                    .offset(x: CGFloat(span.startCol) * cellWidth + 1.5,
                            y: CellMetrics.header + CGFloat(span.lane) * CellMetrics.line)
              } else {
                let cal = calendar.calendar(span.event.calendarKey)
                let color = cal?.color ?? Theme.accent
                let width = CGFloat(span.endCol - span.startCol + 1) * cellWidth - 3
                Text(span.event.title)
                    .font(.system(size: 11, weight: .semibold))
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
                    .onTapGesture { onEventTap(span.event) }
                    .offset(x: CGFloat(span.startCol) * cellWidth + 1.5,
                            y: CellMetrics.header + CGFloat(span.lane) * CellMetrics.line)
              }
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
    /// Dagen invitasjonen gjelder (Brev): oransje ramme
    var highlighted = false
    /// Demp alt annet enn invitasjonen (Brev)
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
                EventLine(event: event, calendar: calendar.calendar(event.calendarKey))
                    .frame(height: CellMetrics.line)
                    .opacity(dimOthers && !event.isProposal ? 0.35 : 1)
                    .contentShape(Rectangle())
                    .onTapGesture { onEventTap(event) }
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
        .background(inMonth ? Color(.systemBackground) : Color(.secondarySystemBackground),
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
    /// Panelet: åpne hendelsen (som ark) i stedet for å navigere
    var onOpen: ((CalEvent) -> Void)? = nil
    let onNew: () -> Void
    @EnvironmentObject var calendar: CalendarStore
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var weather: WeatherStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    /// Tidslinje med timer i stedet for liste (0.9). Huskes mellom gangene.
    @AppStorage("dagTidslinje") private var tidslinje = false
    @State private var apen: CalEvent?

    private var visningsknapp: some View {
        Button { withAnimation(.snappy) { tidslinje.toggle() } } label: {
            Image(systemName: tidslinje ? "list.bullet" : "calendar.day.timeline.left")
                .frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityLabel(tidslinje ? "Vis som liste" : "Vis som tidslinje")
    }

    var body: some View {
        if iPanel && tidslinje {
            VStack(spacing: 0) {
                HStack {
                    Text(title).font(.title3.bold())
                    Spacer()
                    visningsknapp
                }
                .padding(.horizontal, 16)
                DagTidslinje(day: day, events: calendar.events(on: day)) { e in onOpen?(e) }
            }
        } else if iPanel {
            // I panelet på den indre skjermen: ingen egen NavigationStack. En stack inne i appens stack
            // er ikke støttet – tittelen og «+» havnet i hovedlinja over hele skjermen (1.12.2026).
            List {
                Section {
                    rows
                } header: {
                    HStack {
                        Text(title)
                            .font(.title3.bold())
                            .foregroundStyle(.primary)
                            .textCase(nil)
                        Spacer()
                        visningsknapp
                    }
                }
            }
            .listStyle(.plain)
        } else {
            NavigationStack {
                Group {
                    if tidslinje {
                        DagTidslinje(day: day, events: calendar.events(on: day)) { apen = $0 }
                    } else {
                        List { rows }.listStyle(.plain)
                    }
                }
                    .navigationDestination(item: $apen) { e in EventDetailView(eventID: e.id) }
                    .navigationTitle(title)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) { visningsknapp }
                        ToolbarItem(placement: .confirmationAction) {
                            Button {
                                dismiss()
                                onNew()
                            } label: { Image(systemName: "plus") }
                            .accessibilityLabel("Ny hendelse")
                        }
                    }
            }
        }
    }

    @ViewBuilder
    private var rows: some View {
                let events: [CalEvent] = calendar.events(on: day)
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
                    if let onOpen {
                        // Panelet: hendelseskortet åpnes som ark over begge halvdelene
                        Button { onOpen(event) } label: { DayEventRow(event: event) }
                            .buttonStyle(.plain)
                    } else {
                        NavigationLink { EventDetailView(eventID: event.id) } label: { DayEventRow(event: event) }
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

/// Én hendelse i dagslista (arket og panelet på den indre skjermen)
struct DayEventRow: View {
    let event: CalEvent
    @EnvironmentObject var calendar: CalendarStore
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let cal = calendar.calendar(event.calendarKey)
        HStack(alignment: .top, spacing: 10) {
            RoundedRectangle(cornerRadius: 2)
                .fill(cal?.color ?? Theme.accent)
                .frame(width: 4)
            VStack(alignment: .leading, spacing: 3) {
                Text(event.title).font(.body.weight(.medium))
                Text(timeText).font(.subheadline).foregroundStyle(.secondary)
                if let location = event.location, !location.isEmpty {
                    Label(location, systemImage: "mappin.and.ellipse")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if let cal {
                    Text(cal.name).font(.caption2).foregroundStyle(cal.text(for: scheme))
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }

    private var timeText: String {
        if event.allDay { return "Hele dagen" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "nb_NO")
        f.dateFormat = "HH:mm"
        return "\(f.string(from: event.start))–\(f.string(from: event.end))"
    }
}

extension Notification.Name {
    /// «I dag» i søylen: måneden ruller til i dag (design-review 30.11.2026). Brukes av Almanakk; Brev kan sende den også.
    static let almanakkIDag = Notification.Name("almanakk.idag")
}
