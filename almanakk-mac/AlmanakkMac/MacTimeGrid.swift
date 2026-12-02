import SwiftUI

/// Dag- og ukevisning med timer, som i Kalender og Fantastical.
/// Heldags og flerdags øverst. Dra en hendelse til en ny tid eller dag; dobbeltklikk på tom plass lager en ny.
struct MacTimeGrid: View {
    let days: [Date]
    @EnvironmentObject var calendar: CalendarStore
    @EnvironmentObject var weather: WeatherStore
    @Environment(\.colorScheme) private var scheme
    @ObservedObject var ui = MacUI.shared

    private let time: CGFloat = 52
    private let marg: CGFloat = 52
    private let båndLinje: CGFloat = 20

    var body: some View {
        let hendelser = days.map { calendar.events(on: $0) }
        let spenn = MacSpenn.legg(hendelser, bånd: Self.øverst)
        let linjer = (spenn.map(\.linje).max() ?? -1) + 1

        VStack(spacing: 0) {
            // Dagene
            HStack(spacing: 0) {
                Color.clear.frame(width: marg)
                ForEach(days, id: \.self) { dag in
                    dagHode(dag).frame(maxWidth: .infinity)
                }
            }
            .padding(.vertical, 6)
            // Heldags og flerdags
            GeometryReader { geo in
                let bredde = (geo.size.width - marg) / CGFloat(days.count)
                ZStack(alignment: .topLeading) {
                    Text("hele\ndagen")
                        .font(.system(size: 9))
                        .foregroundStyle(.tertiary)
                        .multilineTextAlignment(.trailing)
                        .frame(width: marg - 8, alignment: .trailing)
                        .opacity(linjer > 0 ? 1 : 0)
                    ForEach(spenn) { s in
                        båndVisning(s)
                            .frame(width: CGFloat(s.til - s.fra + 1) * bredde - 4, height: båndLinje - 3)
                            .offset(x: marg + CGFloat(s.fra) * bredde + 2, y: CGFloat(s.linje) * båndLinje)
                    }
                }
            }
            .frame(height: max(CGFloat(linjer) * båndLinje, 6))
            Divider()
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    GeometryReader { geo in
                        let bredde = (geo.size.width - marg) / CGFloat(days.count)
                        ZStack(alignment: .topLeading) {
                            timelinjer
                            ForEach(Array(days.enumerated()), id: \.element) { i, dag in
                                dagKolonne(dag, hendelser: hendelser[i].filter { !Self.øverst($0) }, bredde: bredde)
                                    .frame(width: bredde, height: time * 24)
                                    .offset(x: marg + CGFloat(i) * bredde)
                            }
                            nåStrek(bredde: bredde)
                        }
                    }
                    .frame(height: time * 24)
                    .overlay(alignment: .topLeading) {
                        VStack(spacing: 0) {
                            ForEach(0..<24, id: \.self) { h in Color.clear.frame(height: time).id(h) }
                        }
                    }
                }
                .onAppear { proxy.scrollTo(7, anchor: .top) }
                .onChange(of: days.first) { _, _ in proxy.scrollTo(7, anchor: .top) }
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
        .gesture(MagnifyGesture().onEnded { v in
            if v.magnification < 0.75 { ui.visning = ui.visning == .dag ? .uke : .maaned }
            if v.magnification > 1.3, ui.visning == .uke { ui.visning = .dag }
        })
    }

    /// Øverst: heldags og alt som varer et døgn eller mer. Nattevakter vises i timene (delt på to dager).
    static func øverst(_ e: CalEvent) -> Bool {
        e.allDay || e.end.timeIntervalSince(e.start) >= 20 * 3600
    }

    private func dagHode(_ dag: Date) -> some View {
        let iDag = CalendarMath.cal.isDateInToday(dag)
        return HStack(spacing: 6) {
            Text(dag.formatted(.dateTime.weekday(.abbreviated).locale(Locale(identifier: "nb_NO"))))
                .foregroundStyle(.secondary)
            Text("\(CalendarMath.day(dag))")
                .fontWeight(iDag ? .bold : .regular)
                .foregroundStyle(iDag ? Color.white : Color.primary)
                .padding(.horizontal, 6)
                .background { if iDag { Capsule().fill(Color.red) } }
            if let w = weather.weather(on: dag) {
                Image(systemName: w.icon).symbolRenderingMode(.multicolor)
                Text("\(Int(w.high.rounded()))°").font(.caption).foregroundStyle(.secondary)
            }
        }
        .font(.callout)
        .contentShape(Rectangle())
        .onTapGesture { ui.dato = dag }
        .onTapGesture(count: 2) { ui.dato = dag; ui.visning = .dag }
    }

    private var timelinjer: some View {
        VStack(spacing: 0) {
            ForEach(0..<24, id: \.self) { h in
                HStack(alignment: .top, spacing: 4) {
                    Text(h == 0 ? "" : String(format: "%02d:00", h))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: marg - 8, alignment: .trailing)
                        .offset(y: -7)
                    VStack(spacing: 0) {
                        Rectangle().fill(Color(nsColor: .separatorColor)).frame(height: 0.5)
                        Spacer()
                        Rectangle().fill(Color(nsColor: .separatorColor).opacity(0.35)).frame(height: 0.5)
                        Spacer()
                    }
                }
                .frame(height: time)
            }
        }
    }

    private func dagKolonne(_ dag: Date, hendelser: [CalEvent], bredde: CGFloat) -> some View {
        let start = CalendarMath.cal.startOfDay(for: dag)
        let slutt = CalendarMath.add(.day, 1, to: start)
        let plassert = Self.plasser(hendelser, start: start, slutt: slutt)
        return ZStack(alignment: .topLeading) {
            Rectangle()
                .fill(CalendarMath.cal.isDate(dag, inSameDayAs: ui.dato) && days.count > 1 ? Theme.accent.opacity(0.04) : Color.clear)
                .overlay(alignment: .leading) { Rectangle().fill(Color(nsColor: .separatorColor).opacity(0.6)).frame(width: 0.5) }
                .contentShape(Rectangle())
                .onTapGesture(count: 2, coordinateSpace: .local) { p in
                    let min = Int(p.y / time * 60) / 30 * 30
                    let s = CalendarMath.cal.date(byAdding: .minute, value: min, to: start) ?? start
                    ui.skjema = EventDraft(start: s, end: s.addingTimeInterval(3600))
                }
                .onTapGesture { ui.dato = dag; ui.valgtHendelse = nil }
                .dropDestination(for: String.self) { ids, p in
                    guard let id = ids.first, let e = calendar.event(id) else { return false }
                    // Toppen av hendelsen dit musa slapp, rundet til nærmeste kvarter
                    let min = Int((p.y / time * 60 / 15).rounded()) * 15
                    let ny = CalendarMath.cal.date(byAdding: .minute, value: min, to: start) ?? start
                    if e.allDay {
                        MacFlytt.start(e, til: CalendarMath.cal.startOfDay(for: ny), calendar: calendar)
                    } else {
                        MacFlytt.start(e, til: ny, calendar: calendar)
                    }
                    return true
                }
            ForEach(plassert) { p in
                let fra = max(p.event.start, start)
                let til = min(p.event.end, slutt)
                let y = fra.timeIntervalSince(start) / 3600 * time
                let h = max(til.timeIntervalSince(fra) / 3600 * time, 18)
                let w = (bredde - 6) / CGFloat(p.kolonner)
                blokk(p.event, fortsetter: p.event.start < start)
                    .frame(width: w - 2, height: h - 1)
                    .offset(x: 2 + CGFloat(p.kolonne) * w, y: y)
            }
        }
    }

    struct Plassert: Identifiable {
        let event: CalEvent
        let kolonne: Int
        let kolonner: Int
        var id: String { event.id }
    }

    /// Fordeler overlappende hendelser på kolonner
    private static func plasser(_ liste: [CalEvent], start: Date, slutt: Date) -> [Plassert] {
        let sortert = liste.sorted { ($0.start, $1.end) < ($1.start, $0.end) }
        var ut: [Plassert] = []
        var gruppe: [(CalEvent, Int)] = []
        var gruppeSlutt = Date.distantPast
        func avslutt() {
            let n = (gruppe.map { $0.1 }.max() ?? 0) + 1
            ut += gruppe.map { Plassert(event: $0.0, kolonne: $0.1, kolonner: n) }
            gruppe = []
        }
        for e in sortert {
            if e.start >= gruppeSlutt && !gruppe.isEmpty { avslutt() }
            var k = 0
            while gruppe.contains(where: { $0.1 == k && $0.0.end > e.start }) { k += 1 }
            gruppe.append((e, k))
            gruppeSlutt = max(gruppeSlutt, e.end)
        }
        if !gruppe.isEmpty { avslutt() }
        return ut
    }

    private func blokk(_ e: CalEvent, fortsetter: Bool) -> some View {
        let cal = calendar.calendar(e.calendarKey)
        let farge = cal?.color ?? Theme.accent
        let valgt = ui.valgtHendelse == e.id
        return VStack(alignment: .leading, spacing: 1) {
            Text(e.title)
                .font(.caption.weight(.semibold))
                .lineLimit(2)
            Text((fortsetter ? "… " : "") + MacRegler.tid.string(from: e.start) + "–" + MacRegler.tid.string(from: e.end))
                .font(.caption2.monospacedDigit())
                .opacity(0.8)
            if let sted = e.location, !sted.isEmpty {
                Text(sted).font(.caption2).lineLimit(1).opacity(0.8)
            }
        }
        .foregroundStyle(valgt ? Color.white : (cal?.text(for: scheme) ?? farge))
        .padding(.horizontal, 5)
        .padding(.vertical, 3)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(valgt ? farge : farge.opacity(scheme == .dark ? 0.32 : 0.2), in: RoundedRectangle(cornerRadius: 5))
        .overlay(alignment: .leading) { RoundedRectangle(cornerRadius: 1.5).fill(farge).frame(width: 3) }
        .clipped()
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { ui.skjema = EventDraft.editing(e) }
        .onTapGesture { ui.velg(e) }
        .draggable(e.id)
        .contextMenu { MacHendelseMeny(event: e) }
        .help("\(e.title)\n\(e.whenText)")
    }

    private func båndVisning(_ s: MacSpenn) -> some View {
        let cal = calendar.calendar(s.event.calendarKey)
        let farge = cal?.color ?? Theme.accent
        let valgt = ui.valgtHendelse == s.event.id
        return Text(s.event.title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(valgt ? Color.white : (cal?.text(for: scheme) ?? farge))
            .lineLimit(1)
            .padding(.horizontal, 5)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(valgt ? farge : farge.opacity(scheme == .dark ? 0.32 : 0.22), in: RoundedRectangle(cornerRadius: 4))
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { ui.skjema = EventDraft.editing(s.event) }
            .onTapGesture { ui.velg(s.event) }
            .draggable(s.event.id)
            .contextMenu { MacHendelseMeny(event: s.event) }
            .help(s.event.title)
    }

    @ViewBuilder
    private func nåStrek(bredde: CGFloat) -> some View {
        let nå = Date()
        if let i = days.firstIndex(where: { CalendarMath.cal.isDateInToday($0) }) {
            let y = nå.timeIntervalSince(CalendarMath.cal.startOfDay(for: nå)) / 3600 * time
            HStack(spacing: 0) {
                Circle().fill(Color.red).frame(width: 8, height: 8)
                Rectangle().fill(Color.red).frame(height: 1.5)
            }
            .frame(width: bredde + 4)
            .offset(x: marg + CGFloat(i) * bredde - 4, y: y - 4)
            .allowsHitTesting(false)
        }
    }
}
