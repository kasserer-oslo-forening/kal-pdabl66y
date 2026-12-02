import SwiftUI

/// Dagen som tidslinje med timer (0.9), som dagvisningen i Kalender og Fantastical.
/// Heldagshendelser står øverst. Hendelser som overlapper, deler bredden. Rød strek viser klokka i dag.
struct DagTidslinje: View {
    let day: Date
    let events: [CalEvent]
    let velg: (CalEvent) -> Void
    @EnvironmentObject var calendar: CalendarStore
    @Environment(\.colorScheme) private var scheme
    @ScaledMetric private var timeHoyde: CGFloat = 52
    private let venstre: CGFloat = 48

    private var dagStart: Date { CalendarMath.cal.startOfDay(for: day) }
    private var dagSlutt: Date { CalendarMath.add(.day, 1, to: dagStart) }

    var body: some View {
        let heldags = events.filter(\.allDay)
        let tidfestet = events.filter { !$0.allDay && $0.end > dagStart && $0.start < dagSlutt }
        VStack(spacing: 0) {
            if !heldags.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(heldags) { e in
                        Button { velg(e) } label: { blokk(e, kompakt: true) }
                            .buttonStyle(.plain)
                            .frame(minHeight: 30)
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 6)
                Divider()
            }
            ScrollViewReader { proxy in
                ScrollView {
                    GeometryReader { geo in
                        let bredde = geo.size.width - venstre - 8
                        ZStack(alignment: .topLeading) {
                            timelinjer
                            ForEach(plasser(tidfestet), id: \.event.id) { p in
                                Button { velg(p.event) } label: { blokk(p.event, kompakt: p.hoyde < 36) }
                                    .buttonStyle(.plain)
                                    .frame(width: max(20, bredde / CGFloat(p.kolonner) - 2), height: p.hoyde)
                                    .offset(x: venstre + bredde / CGFloat(p.kolonner) * CGFloat(p.kolonne), y: p.y)
                                    .accessibilityLabel("\(p.event.title), \(tidTekst(p.event))")
                            }
                            if CalendarMath.cal.isDateInToday(day) {
                                TimelineView(.periodic(from: .now, by: 60)) { ctx in
                                    naaStrek(ctx.date).frame(width: geo.size.width, alignment: .leading)
                                }
                            }
                        }
                    }
                    .frame(height: timeHoyde * 24 + 8)
                }
                .onAppear {
                    // Start ved klokka nå (i dag) eller kl. 7, så morgenen og dagen er synlig
                    let start = CalendarMath.cal.isDateInToday(day)
                        ? max(0, CalendarMath.cal.component(.hour, from: Date()) - 1)
                        : max(0, min(7, tidfestet.map { CalendarMath.cal.component(.hour, from: max($0.start, dagStart)) }.min() ?? 7))
                    proxy.scrollTo("time-\(start)", anchor: .top)
                }
            }
        }
    }

    private var timelinjer: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(0..<24, id: \.self) { t in
                HStack(alignment: .top, spacing: 6) {
                    Text(String(format: "%02d", t))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: venstre - 10, alignment: .trailing)
                        .offset(y: -6)
                    Rectangle().fill(Color(.separator)).frame(height: 0.5)
                }
                .frame(height: timeHoyde, alignment: .top)
                .id("time-\(t)")
            }
        }
        .padding(.top, 8)
        .accessibilityHidden(true)
    }

    private func naaStrek(_ naa: Date) -> some View {
        let y = 8 + CGFloat(naa.timeIntervalSince(dagStart) / 3600) * timeHoyde
        return HStack(spacing: 0) {
            Circle().fill(.red).frame(width: 8, height: 8)
            Rectangle().fill(.red).frame(height: 1.5)
        }
        .padding(.leading, venstre - 4)
        .offset(y: y - 4)
        .accessibilityHidden(true)
    }

    private func blokk(_ e: CalEvent, kompakt: Bool) -> some View {
        let farge = calendar.calendar(e.calendarKey)?.color ?? Theme.accent
        return HStack(alignment: .top, spacing: 6) {
            RoundedRectangle(cornerRadius: 2).fill(farge).frame(width: 3)
            VStack(alignment: .leading, spacing: 1) {
                Text(e.title).font(.caption.weight(.semibold)).lineLimit(kompakt ? 1 : 2)
                if !kompakt && !e.allDay {
                    Text(tidTekst(e)).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 3).padding(.trailing, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(farge.opacity(scheme == .dark ? 0.28 : 0.16), in: RoundedRectangle(cornerRadius: 5))
        .contentShape(Rectangle())
    }

    private func tidTekst(_ e: CalEvent) -> String {
        if e.allDay { return "Hele dagen" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "nb_NO")
        f.dateFormat = "HH:mm"
        return "\(f.string(from: e.start))–\(f.string(from: e.end))"
    }

    private struct Plass { let event: CalEvent; let y: CGFloat; let hoyde: CGFloat; var kolonne: Int; var kolonner: Int }

    /// Legger overlappende hendelser side om side (samme metode som Kalender: kolonner per gruppe som overlapper)
    private func plasser(_ liste: [CalEvent]) -> [Plass] {
        let sortert = liste.sorted { ($0.start, $1.end) < ($1.start, $0.end) }
        var ut: [Plass] = []
        var gruppe: [Int] = []
        var gruppeSlutt = Date.distantPast
        var kolonneSlutt: [Date] = []
        func avslutt() {
            let n = max(1, kolonneSlutt.count)
            for i in gruppe { ut[i].kolonner = n }
            gruppe = []; kolonneSlutt = []
        }
        for e in sortert {
            let s = max(e.start, dagStart), slutt = min(e.end, dagSlutt)
            if s >= gruppeSlutt { avslutt() }
            let kol = kolonneSlutt.firstIndex { $0 <= s } ?? kolonneSlutt.count
            if kol == kolonneSlutt.count { kolonneSlutt.append(slutt) } else { kolonneSlutt[kol] = slutt }
            let y = 8 + CGFloat(s.timeIntervalSince(dagStart) / 3600) * timeHoyde
            let h = max(22, CGFloat(slutt.timeIntervalSince(s) / 3600) * timeHoyde - 1)
            ut.append(Plass(event: e, y: y, hoyde: h, kolonne: kol, kolonner: 1))
            gruppe.append(ut.count - 1)
            gruppeSlutt = max(gruppeSlutt, slutt)
        }
        avslutt()
        return ut
    }
}
