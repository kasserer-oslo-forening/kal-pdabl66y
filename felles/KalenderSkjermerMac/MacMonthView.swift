import SwiftUI

/// Felles regler for visningene (samme som på iPhone, se almanakk-ios/DESIGN.md)
enum MacRegler {
    /// Heldags, flerdags og hendelser med klokkeslett over midnatt (nattevakter) vises som bånd
    static func erBånd(_ e: CalEvent) -> Bool {
        if e.allDay || e.end.timeIntervalSince(e.start) >= 20 * 3600 { return true }
        let siste = e.end.addingTimeInterval(-1)
        return siste > e.start && !CalendarMath.cal.isDate(e.start, inSameDayAs: siste)
    }

    static let tid: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "nb_NO"); f.dateFormat = "HH:mm"; return f
    }()
}

/// Et bånd innen én uke (eller én rad med dager)
struct MacSpenn: Identifiable {
    let event: CalEvent
    let fra: Int
    let til: Int
    var linje = 0
    var id: String { event.id }

    /// Fordeler båndene på linjer så de ikke overlapper (lengste først)
    static func legg(_ dager: [[CalEvent]], bånd: (CalEvent) -> Bool) -> [MacSpenn] {
        var spenn: [MacSpenn] = []
        var sett = Set<String>()
        for i in dager.indices {
            for e in dager[i] where bånd(e) && !sett.contains(e.id) {
                sett.insert(e.id)
                var siste = i
                while siste < dager.count - 1 && dager[siste + 1].contains(where: { $0.id == e.id }) { siste += 1 }
                spenn.append(MacSpenn(event: e, fra: i, til: siste))
            }
        }
        spenn.sort { ($0.fra, $1.til - $1.fra, $0.event.title) < ($1.fra, $0.til - $0.fra, $1.event.title) }
        var slutter: [Int] = []
        for k in spenn.indices {
            if let l = slutter.firstIndex(where: { $0 < spenn[k].fra }) {
                spenn[k].linje = l
                slutter[l] = spenn[k].til
            } else {
                spenn[k].linje = slutter.count
                slutter.append(spenn[k].til)
            }
        }
        return spenn
    }
}

/// Månedsvisningen ruller jevnt gjennom ukene, som på iPhone (Tor 3.12.2026).
/// Pilene, «I dag» og valgt dato flytter visningen; rulling endrer bare måneden i tittelen.
struct MacMonthView: View {
    @EnvironmentObject var calendar: CalendarStore
    @ObservedObject var ui = MacUI.shared
    @State private var toppUke: Date?
    @State private var uker: [Date] = MacMonthView.lagUker(rundt: Date())
    /// Hvor mange uker som vises på skjermen om gangen
    private let synligeUker = 6

    private static func lagUker(rundt dato: Date) -> [Date] {
        let første = CalendarMath.add(.weekOfYear, -104, to: CalendarMath.monday(of: dato))
        return (0..<260).map { CalendarMath.add(.weekOfYear, $0, to: første) }
    }

    /// Mandagen øverst når en måned skal vises (uka med den 1.)
    private func toppFor(_ dato: Date) -> Date { CalendarMath.monday(of: CalendarMath.startOfMonth(dato)) }

    private var måned: Date {
        ui.synligMåned ?? CalendarMath.startOfMonth(ui.dato)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Text("").frame(width: 28)
                ForEach(["man.", "tir.", "ons.", "tor.", "fre.", "lør.", "søn."], id: \.self) { d in
                    Text(d)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .padding(.trailing, 8)
                }
            }
            .padding(.vertical, 6)
            Divider()
            GeometryReader { geo in
                let høyde = geo.size.height / CGFloat(synligeUker)
                ScrollView(.vertical) {
                    LazyVStack(spacing: 0) {
                        ForEach(uker, id: \.self) { man in
                            MacUkeRad(mandag: man, høyde: høyde, måned: måned)
                                .id(man)
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollPosition(id: $toppUke, anchor: .top)
                .scrollIndicators(.automatic)
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
        .gesture(MagnifyGesture().onEnded { v in if v.magnification > 1.3 { ui.visning = .uke } })
        .onAppear {
            sørgForUke(toppFor(ui.dato))
            toppUke = toppFor(ui.dato)
            ui.synligMåned = CalendarMath.startOfMonth(ui.dato)
        }
        .onDisappear { ui.synligMåned = nil }
        .onChange(of: toppUke) { _, man in
            guard let man else { return }
            // Måneden som fyller mest av skjermen: torsdagen i uke nr. 2 fra toppen
            let ny = CalendarMath.startOfMonth(CalendarMath.add(.day, 10, to: man))
            if ny != ui.synligMåned { ui.synligMåned = ny }
            // Nær kanten: legg til flere uker, så rullingen aldri stopper
            if let i = uker.firstIndex(of: man), i > uker.count - 30 {
                let siste = uker[uker.count - 1]
                uker += (1...104).map { CalendarMath.add(.weekOfYear, $0, to: siste) }
            }
        }
        .onChange(of: ui.synligMåned) { _, m in
            guard let m else { return }
            Task { await calendar.ensureLoaded(around: m) }
        }
        .onChange(of: ui.dato) { _, dato in
            // Valgt dag utenfor ukene du ser (pilene, «I dag», søk): rull dit
            let man = CalendarMath.monday(of: dato)
            if let topp = toppUke, man >= topp, man < CalendarMath.add(.weekOfYear, synligeUker, to: topp) { return }
            let mål = toppFor(dato)
            sørgForUke(mål)
            withAnimation(.snappy) { toppUke = mål }
        }
    }

    /// Lager ukene på nytt hvis datoen ligger utenfor det som finnes
    private func sørgForUke(_ man: Date) {
        guard let første = uker.first, let siste = uker.last, man < CalendarMath.add(.weekOfYear, 10, to: første) || man > CalendarMath.add(.weekOfYear, -10, to: siste) else { return }
        uker = Self.lagUker(rundt: man)
    }
}

/// Én uke i månedsvisningen
struct MacUkeRad: View {
    let mandag: Date
    let høyde: CGFloat
    /// Måneden som vises (dagene utenfor er dempet)
    var måned: Date? = nil
    @EnvironmentObject var calendar: CalendarStore
    @EnvironmentObject var weather: WeatherStore
    @Environment(\.colorScheme) private var scheme
    @ObservedObject var ui = MacUI.shared

    private let topp: CGFloat = 24
    private let linje: CGFloat = 17

    var body: some View {
        let dager = (0..<7).map { CalendarMath.add(.day, $0, to: mandag) }
        let hendelser = dager.map { calendar.events(on: $0) }
        let spenn = MacSpenn.legg(hendelser, bånd: MacRegler.erBånd)
        let linjer = max(1, Int((høyde - topp - 4) / linje))

        HStack(spacing: 0) {
            Text("\(CalendarMath.weekNumber(mandag))")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.tertiary)
                .frame(width: 28, alignment: .center)
                .padding(.top, 6)
                .frame(maxHeight: .infinity, alignment: .top)
            GeometryReader { geo in
                let bredde = geo.size.width / 7
                ZStack(alignment: .topLeading) {
                    HStack(spacing: 0) {
                        ForEach(0..<7, id: \.self) { i in
                            let dekker = spenn.filter { $0.fra <= i && $0.til >= i }
                            let brukt = min((dekker.map { $0.linje + 1 }.max() ?? 0), linjer)
                            dagCelle(dager[i],
                                     tidsatte: hendelser[i].filter { !MacRegler.erBånd($0) },
                                     reservert: brukt,
                                     skjulteBånd: dekker.filter { $0.linje >= linjer }.count,
                                     linjer: linjer)
                                .frame(width: bredde, height: høyde)
                        }
                    }
                    ForEach(spenn.filter { $0.linje < linjer }) { s in
                        bånd(s, bredde: bredde)
                    }
                }
            }
        }
        .frame(height: høyde)
        .overlay(alignment: .bottom) { Divider() }
    }

    private func dagCelle(_ dag: Date, tidsatte: [CalEvent], reservert: Int, skjulteBånd: Int, linjer: Int) -> some View {
        let iMåned = CalendarMath.sameMonth(dag, måned ?? ui.dato)
        let iDag = CalendarMath.cal.isDateInToday(dag)
        let valgt = CalendarMath.cal.isDate(dag, inSameDayAs: ui.dato)
        let plass = max(0, linjer - reservert)
        let viste = tidsatte.count > plass ? Array(tidsatte.prefix(max(0, plass - 1))) : tidsatte
        let skjult = tidsatte.count - viste.count + skjulteBånd

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                if let w = weather.weather(on: dag) {
                    Image(systemName: w.icon).symbolRenderingMode(.multicolor).font(.caption2)
                        .help(w.temperatureText)
                }
                Spacer()
                Text(CalendarMath.day(dag) == 1 && !iMåned ? dag.formatted(.dateTime.day().month(.abbreviated).locale(Locale(identifier: "nb_NO"))) : "\(CalendarMath.day(dag))")
                    .font(.callout.weight(iDag ? .bold : .regular).monospacedDigit())
                    .foregroundStyle(iDag ? Color.white : iMåned ? Color.primary : Color.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background { if iDag { Capsule().fill(Color.red) } }
            }
            .frame(height: topp)
            .padding(.horizontal, 4)
            Color.clear.frame(height: CGFloat(reservert) * linje)
            ForEach(viste) { e in
                MacHendelseLinje(event: e, dag: dag)
                    .frame(height: linje)
            }
            if skjult > 0 {
                Text("\(skjult) til …")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 6)
                    .frame(height: linje)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(valgt ? Theme.accent.opacity(0.08) : iMåned ? Color.clear : Color.primary.opacity(0.025))
        .overlay(alignment: .leading) { Rectangle().fill(Color(nsColor: .separatorColor).opacity(0.6)).frame(width: 0.5) }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { ui.nyHendelse(dag) }
        .onTapGesture {
            ui.dato = dag
            ui.valgtHendelse = nil
        }
        .dropDestination(for: String.self) { ids, _ in
            guard let id = ids.first, let e = calendar.event(id) else { return false }
            let dager = CalendarMath.cal.dateComponents([.day], from: CalendarMath.cal.startOfDay(for: e.start), to: dag).day ?? 0
            MacFlytt.start(e, til: CalendarMath.add(.day, dager, to: e.start), calendar: calendar)
            return true
        }
    }

    private func bånd(_ s: MacSpenn, bredde: CGFloat) -> some View {
        let cal = calendar.calendar(s.event.calendarKey)
        let farge = cal?.color ?? Theme.accent
        let valgt = ui.valgtHendelse == s.event.id
        return Text(s.event.title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(valgt ? Color.white : (cal?.text(for: scheme) ?? farge))
            .lineLimit(1)
            .padding(.horizontal, 5)
            .frame(width: CGFloat(s.til - s.fra + 1) * bredde - 4, height: linje - 2, alignment: .leading)
            .background(valgt ? farge : farge.opacity(scheme == .dark ? 0.32 : 0.22), in: RoundedRectangle(cornerRadius: 4))
            .contentShape(Rectangle())
            .onTapGesture { ui.velg(s.event); ui.dato = CalendarMath.add(.day, s.fra, to: mandag) }
            .onTapGesture(count: 2) { ui.skjema = EventDraft.editing(s.event) }
            .draggable(s.event.id)
            .contextMenu { MacHendelseMeny(event: s.event) }
            .help(s.event.title)
            .offset(x: CGFloat(s.fra) * bredde + 2, y: topp + CGFloat(s.linje) * linje)
    }
}

/// Én hendelse med klokkeslett i en dagrute: prikk, tid og tittel
struct MacHendelseLinje: View {
    let event: CalEvent
    let dag: Date
    @EnvironmentObject var calendar: CalendarStore
    @ObservedObject var ui = MacUI.shared

    var body: some View {
        let farge = calendar.calendar(event.calendarKey)?.color ?? Theme.accent
        let valgt = ui.valgtHendelse == event.id
        HStack(spacing: 4) {
            Circle().fill(farge).frame(width: 6, height: 6)
            Text(MacRegler.tid.string(from: event.start))
                .font(.caption2.monospacedDigit())
                .foregroundStyle(valgt ? Color.white.opacity(0.85) : Color.secondary)
            Text(event.title)
                .font(.caption)
                .foregroundStyle(valgt ? Color.white : Color.primary)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 5)
        .background { if valgt { RoundedRectangle(cornerRadius: 4).fill(farge) } }
        .padding(.horizontal, 2)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { ui.skjema = EventDraft.editing(event) }
        .onTapGesture { ui.velg(event); ui.dato = dag }
        .draggable(event.id)
        .contextMenu { MacHendelseMeny(event: event) }
        .help("\(event.title)\n\(event.whenText)")
    }
}

/// Høyreklikk-menyen på en hendelse
struct MacHendelseMeny: View {
    let event: CalEvent
    @EnvironmentObject var calendar: CalendarStore
    @ObservedObject var ui = MacUI.shared

    var body: some View {
        Button("Rediger …") { ui.skjema = EventDraft.editing(event) }
        Button("Dupliser …") {
            var d = EventDraft.editing(event)
            d.existing = nil
            d.recurrence = nil
            ui.skjema = d
        }
        Button("Dupliser til andre dager …") { ui.dupliser = event }
        Button("Flytt til i morgen") {
            MacFlytt.start(event, til: CalendarMath.add(.day, 1, to: event.start), calendar: calendar)
        }
        Divider()
        Button("Kopier") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(event.title + "\n" + event.whenText.replacingOccurrences(of: "\n", with: " ")
                                           + ((event.location?.isEmpty == false) ? "\n" + event.location! : ""), forType: .string)
        }
        Divider()
        Button("Slett …", role: .destructive) {
            ui.valgtHendelse = event.id
            ui.slettValgt = true
        }
    }
}
