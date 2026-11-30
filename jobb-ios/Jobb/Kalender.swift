import SwiftUI

/// Månedskalender med samme oppsett som Almanakk: månedsnavn med året i rødt, ukene ruller
/// loddrett og snapper til hele uker, CW-ukenummer, dagens dato i blå kapsel, flerdags- og
/// heldagshendelser som bånd, og andre hendelser som prikk + tittel. I tillegg til de private
/// avtalene fra Almanakk viser den dagsverkene dine og ledige tjenester fra TPO.
enum JK {
    static let accent = Color(red: 0.13, green: 0.45, blue: 0.95)
    static let header: CGFloat = 30
    static let line: CGFloat = 16
    static let bar: CGFloat = 15
    static var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.locale = Locale(identifier: "nb_NO"); c.firstWeekday = 2; c.minimumDaysInFirstWeek = 4
        c.timeZone = TimeZone(identifier: "Europe/Oslo")!
        return c
    }
    static func monday(_ d: Date) -> Date { cal.dateInterval(of: .weekOfYear, for: d)?.start ?? cal.startOfDay(for: d) }
    static func add(_ c: Calendar.Component, _ n: Int, _ d: Date) -> Date { cal.date(byAdding: c, value: n, to: d) ?? d }
    static func sameMonth(_ a: Date, _ b: Date) -> Bool { cal.isDate(a, equalTo: b, toGranularity: .month) }
    static func startOfMonth(_ d: Date) -> Date { cal.date(from: cal.dateComponents([.year, .month], from: d)) ?? d }
}

/// Én ting i kalenderen: privat avtale, ditt dagsverk eller ledige tjenester
struct JKItem: Identifiable, Hashable {
    enum Kind: Hashable { case privat, dagsverk, ledig }
    var id: String
    var title: String
    var start: Date
    var end: Date
    var allDay: Bool
    var color: Color
    var kind: Kind
    var spanning: Bool { allDay || end.timeIntervalSince(start) >= 20 * 3600 }

    static func == (a: JKItem, b: JKItem) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }
}

struct JKSpan: Identifiable {
    let item: JKItem
    let startCol: Int
    let endCol: Int
    var lane = 0
    var id: String { item.id }
}

struct JKMonthView: View {
    let items: (Date) -> [JKItem]
    let onTap: (Date) -> Void
    @State private var visibleMonth = JK.startOfMonth(Date())
    @State private var topWeek: Date?

    /// Mandager fra fire uker tilbake til et halvt år fram
    private let weeks: [Date] = {
        let first = JK.add(.weekOfYear, -4, JK.monday(Date()))
        return (0..<30).map { JK.add(.weekOfYear, $0, first) }
    }()

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                (Text(monthName).font(.system(size: 34, weight: .bold))
                 + Text(" ")
                 + Text(String(JK.cal.component(.year, from: visibleMonth))).font(.system(size: 34, weight: .bold)).foregroundColor(.red))
                    .onTapGesture { withAnimation { topWeek = JK.add(.weekOfYear, -1, JK.monday(Date())) } }
                    .accessibilityHint("Gå til i dag")
                Spacer()
            }
            .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 8)
            HStack(spacing: 0) {
                ForEach(["MAN.", "TIR.", "ONS.", "TOR.", "FRE.", "LØR.", "SØN."], id: \.self) {
                    Text($0).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                }
            }
            .padding(.bottom, 6)
            Divider()
            GeometryReader { geo in
                let rowHeight = geo.size.height / 5
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(weeks, id: \.self) { monday in
                            JKWeekRow(monday: monday, displayedMonth: visibleMonth, height: rowHeight, items: items, onTap: onTap)
                                .id(monday)
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.viewAligned(limitBehavior: .never))
                .scrollPosition(id: $topWeek, anchor: .top)
            }
        }
        .onAppear { if topWeek == nil { topWeek = JK.add(.weekOfYear, -1, JK.monday(Date())) } }
        .onChange(of: topWeek) { _, monday in
            guard let monday else { return }
            let m = JK.startOfMonth(JK.add(.day, 10, monday))
            if m != visibleMonth { visibleMonth = m }
        }
    }

    private var monthName: String {
        let f = DateFormatter(); f.locale = Locale(identifier: "nb_NO"); f.timeZone = JK.cal.timeZone; f.dateFormat = "LLLL"
        return f.string(from: visibleMonth)
    }
}

struct JKWeekRow: View {
    let monday: Date
    let displayedMonth: Date
    let height: CGFloat
    let items: (Date) -> [JKItem]
    let onTap: (Date) -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let days = (0..<7).map { JK.add(.day, $0, monday) }
        let dayItems = days.map(items)
        let spans = Self.layout(dayItems)
        let total = max(1, Int((height - JK.header - 1) / JK.line))
        GeometryReader { geo in
            let w = geo.size.width / 7
            ZStack(alignment: .topLeading) {
                HStack(spacing: 0) {
                    ForEach(0..<7, id: \.self) { i in
                        let covering = spans.filter { $0.startCol <= i && $0.endCol >= i }
                        let lanes = covering.map { $0.lane + 1 }.max() ?? 0
                        JKDayCell(day: days[i], weekNumber: i == 0 ? JK.cal.component(.weekOfYear, from: days[i]) : nil,
                                  inMonth: JK.sameMonth(days[i], displayedMonth),
                                  timed: dayItems[i].filter { !$0.spanning },
                                  reserved: min(lanes, total), hiddenSpans: covering.filter { $0.lane >= total }.count,
                                  total: total, border: border(days[i], i))
                            .frame(width: w, height: height, alignment: .topLeading)
                            .clipped()
                            .contentShape(Rectangle())
                            .onTapGesture { onTap(days[i]) }
                            .overlay(alignment: .leading) { if i > 0 { Rectangle().fill(Color(.separator).opacity(0.5)).frame(width: 0.5) } }
                    }
                }
                ForEach(spans.filter { $0.lane < total }) { s in
                    Text(s.item.title)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(s.item.color)
                        .lineLimit(1).fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 4)
                        .frame(width: CGFloat(s.endCol - s.startCol + 1) * w - 3, height: JK.bar, alignment: .leading)
                        .clipped()
                        .background(s.item.color.opacity(scheme == .dark ? 0.30 : 0.22), in: RoundedRectangle(cornerRadius: 3))
                        .allowsHitTesting(false)
                        .offset(x: CGFloat(s.startCol) * w + 1.5, y: JK.header + CGFloat(s.lane) * JK.line)
                }
            }
        }
        .frame(height: height)
        .overlay(alignment: .bottom) { Rectangle().fill(Color(.separator).opacity(0.6)).frame(height: 0.5) }
    }

    static func layout(_ dayItems: [[JKItem]]) -> [JKSpan] {
        var spans: [JKSpan] = [], seen = Set<String>()
        for i in 0..<7 {
            for e in dayItems[i] where e.spanning && !seen.contains(e.id) {
                seen.insert(e.id)
                var last = i
                while last < 6 && dayItems[last + 1].contains(where: { $0.id == e.id }) { last += 1 }
                spans.append(JKSpan(item: e, startCol: i, endCol: last))
            }
        }
        spans.sort { ($0.startCol, $1.endCol - $1.startCol, $0.item.title) < ($1.startCol, $0.endCol - $0.startCol, $1.item.title) }
        var ends: [Int] = []
        for k in spans.indices {
            if let l = ends.firstIndex(where: { $0 < spans[k].startCol }) { spans[k].lane = l; ends[l] = spans[k].endCol }
            else { spans[k].lane = ends.count; ends.append(spans[k].endCol) }
        }
        return spans
    }

    private func border(_ day: Date, _ i: Int) -> Edge.Set {
        guard JK.sameMonth(day, displayedMonth) else { return [] }
        func inM(_ o: Int) -> Bool { JK.sameMonth(JK.add(.day, o, day), displayedMonth) }
        var e: Edge.Set = []
        if !inM(-7) { e.insert(.top) }
        if !inM(7) { e.insert(.bottom) }
        if i > 0 && !inM(-1) { e.insert(.leading) }
        if i < 6 && !inM(1) { e.insert(.trailing) }
        return e
    }
}

struct JKDayCell: View {
    let day: Date
    let weekNumber: Int?
    let inMonth: Bool
    let timed: [JKItem]
    let reserved: Int
    let hiddenSpans: Int
    let total: Int
    let border: Edge.Set

    var body: some View {
        let free = max(0, total - reserved)
        let fits = timed.count + hiddenSpans <= free
        let shown = fits ? timed : Array(timed.prefix(max(0, free - 1)))
        let hidden = timed.count - shown.count + hiddenSpans
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
                if let weekNumber {
                    VStack(alignment: .leading, spacing: -1) {
                        Text("CW").font(.system(size: 8, weight: .medium))
                        Text("\(weekNumber)").font(.system(size: 10, weight: .bold))
                    }
                    .foregroundStyle(JK.cal.isDate(day, equalTo: Date(), toGranularity: .weekOfYear) ? JK.accent : .secondary)
                    .fixedSize()
                }
                Spacer(minLength: 2)
                dayLabel.fixedSize()
            }
            .padding(.horizontal, 3).frame(height: JK.header - 4).padding(.top, 4)
            Color.clear.frame(height: CGFloat(reserved) * JK.line)
            ForEach(shown) { e in
                HStack(spacing: 3) {
                    Circle().fill(e.color).frame(width: 7, height: 7)
                    Text(e.title).font(.system(size: 11, weight: e.kind == .privat ? .regular : .semibold))
                        .lineLimit(1).fixedSize(horizontal: true, vertical: false)
                }
                .padding(.leading, 3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: JK.line)
                .clipped()
            }
            if hidden > 0 {
                Text("\(hidden) til …").font(.system(size: 10)).foregroundStyle(.secondary).padding(.leading, 3).frame(height: JK.line)
            }
            Spacer(minLength: 0)
        }
        .background(inMonth ? Color(.systemBackground) : Color(.secondarySystemBackground), ignoresSafeAreaEdges: [])
        .overlay { JKBorder(edges: border) }
        .clipped()
    }

    @ViewBuilder private var dayLabel: some View {
        let n = JK.cal.component(.day, from: day)
        if JK.cal.isDateInToday(day) {
            Text(n == 1 ? Self.first.string(from: day) : "\(n)")
                .font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
                .padding(.horizontal, n == 1 ? 5 : 0).frame(minWidth: 22, minHeight: 22)
                .background(JK.accent, in: Capsule())
        } else if n == 1 {
            Text(Self.first.string(from: day))
                .font(.system(size: 10, weight: .semibold)).foregroundStyle(.white)
                .padding(.horizontal, 5).padding(.vertical, 2).background(Color.gray, in: Capsule())
        } else {
            Text("\(n)").font(.system(size: 13, weight: .medium))
                .foregroundStyle(inMonth ? Color.primary : Color.secondary).padding(.trailing, 2)
        }
    }

    private static let first: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "nb_NO"); f.timeZone = TimeZone(identifier: "Europe/Oslo"); f.dateFormat = "d. MMM"; return f
    }()
}

struct JKBorder: View {
    let edges: Edge.Set
    var body: some View {
        ZStack {
            if edges.contains(.top) { VStack { Rectangle().fill(JK.accent).frame(height: 2); Spacer(minLength: 0) } }
            if edges.contains(.bottom) { VStack { Spacer(minLength: 0); Rectangle().fill(JK.accent).frame(height: 2) } }
            if edges.contains(.leading) { HStack { Rectangle().fill(JK.accent).frame(width: 2); Spacer(minLength: 0) } }
            if edges.contains(.trailing) { HStack { Spacer(minLength: 0); Rectangle().fill(JK.accent).frame(width: 2) } }
        }
        .allowsHitTesting(false)
    }
}
