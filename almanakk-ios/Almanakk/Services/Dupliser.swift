import SwiftUI

/// Dupliser en hendelse til én eller flere andre dager (Tor 2.12.2026).
/// Felles for iPhone og Mac: en stor månedskalender med store piler for å bla,
/// prikker for hendelsene du allerede har, og samme klokkeslett som originalen.
struct DupliserArk: View {
    let event: CalEvent
    var onFerdig: (() -> Void)? = nil

    @EnvironmentObject var calendar: CalendarStore
    @Environment(\.dismiss) private var dismiss
    @State private var måned: Date
    @State private var valgte: Set<Date> = []
    @State private var kalenderKey: String
    @State private var medDeltakere = false

    init(event: CalEvent, onFerdig: (() -> Void)? = nil) {
        self.event = event
        self.onFerdig = onFerdig
        _måned = State(initialValue: CalendarMath.startOfMonth(event.start))
        _kalenderKey = State(initialValue: event.calendarKey)
    }

    private static let ukedager = ["man", "tir", "ons", "tor", "fre", "lør", "søn"]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    månedsHode
                    rutenett
                    valg
                    Text(forklaring)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
            }
            .navigationTitle("Dupliser «\(event.title)»")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Avbryt", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(valgte.count > 1 ? "Legg til \(valgte.count)" : "Legg til") { lagre() }
                        .disabled(valgte.isEmpty)
                }
            }
            .task(id: måned) { await calendar.ensureLoaded(around: måned) }
            .sensoryFeedback(.selection, trigger: valgte)
        }
        #if os(iOS)
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        #else
        .frame(minWidth: 420, minHeight: 560)
        #endif
    }

    // MARK: Måned med store piler

    private var månedsHode: some View {
        HStack(spacing: 8) {
            Button { bla(-1) } label: {
                Image(systemName: "chevron.left")
                    .font(.title2.weight(.semibold))
                    .frame(width: 52, height: 52)
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.circle)
            .accessibilityLabel("Forrige måned")

            Spacer()
            Text(månedsnavn)
                .font(.title3.weight(.bold))
                .contentTransition(.numericText())
            Spacer()

            Button { bla(1) } label: {
                Image(systemName: "chevron.right")
                    .font(.title2.weight(.semibold))
                    .frame(width: 52, height: 52)
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.circle)
            .accessibilityLabel("Neste måned")
        }
        .padding(.top, 6)
    }

    private func bla(_ n: Int) {
        withAnimation(.snappy) { måned = CalendarMath.add(.month, n, to: måned) }
    }

    private var månedsnavn: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "nb_NO")
        f.dateFormat = "LLLL yyyy"
        return f.string(from: måned).capitalizedFirst
    }

    // MARK: Rutenettet

    private var dager: [Date] {
        let start = CalendarMath.monday(of: måned)
        let neste = CalendarMath.add(.month, 1, to: måned)
        var liste: [Date] = []
        var d = start
        while d < neste || liste.count % 7 != 0 {
            liste.append(d)
            d = CalendarMath.add(.day, 1, to: d)
        }
        return liste
    }

    private var rutenett: some View {
        let kolonner = Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)
        let originalDag = CalendarMath.cal.startOfDay(for: event.start)
        let iDag = CalendarMath.cal.startOfDay(for: Date())
        return LazyVGrid(columns: kolonner, spacing: 4) {
            ForEach(Self.ukedager, id: \.self) { u in
                Text(u).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
            ForEach(dager, id: \.self) { dag in
                dagRute(dag, iMåned: CalendarMath.sameMonth(dag, måned),
                        original: dag == originalDag, iDag: dag == iDag)
            }
        }
    }

    private func dagRute(_ dag: Date, iMåned: Bool, original: Bool, iDag: Bool) -> some View {
        let valgt = valgte.contains(dag)
        // Prikkene leses fra det som allerede er hentet (et oppslag per dag), så arket blir ikke tregt
        let farger = calendar.events(on: dag).prefix(3).map { calendar.calendar($0.calendarKey)?.color ?? Theme.accent }
        return Button {
            if valgt { valgte.remove(dag) } else { valgte.insert(dag) }
        } label: {
            VStack(spacing: 4) {
                Text("\(CalendarMath.day(dag))")
                    .font(.body.weight(valgt || iDag ? .bold : .regular))
                    .foregroundStyle(valgt ? Color.white : (original ? Theme.accent : (iMåned ? Color.primary : Color.secondary)))
                    .frame(width: 38, height: 38)
                    .background {
                        if valgt { Circle().fill(Theme.accent) }
                        else if original { Circle().strokeBorder(Theme.accent, lineWidth: 1.5) }
                    }
                HStack(spacing: 3) {
                    ForEach(Array(farger.enumerated()), id: \.offset) { _, f in
                        Circle().fill(f).frame(width: 5, height: 5)
                    }
                }
                .frame(height: 5)
            }
            .frame(maxWidth: .infinity, minHeight: 54)
            .contentShape(Rectangle())
            .opacity(iMåned ? 1 : 0.45)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tilgjengelig(dag) + (valgt ? ", valgt" : ""))
    }

    private func tilgjengelig(_ dag: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "nb_NO")
        f.dateFormat = "EEEE d. MMMM"
        let n = calendar.events(on: dag).count
        return f.string(from: dag) + (n > 0 ? ", \(n) hendelser" : "")
    }

    // MARK: Tid, kalender, deltakere

    @ViewBuilder
    private var valg: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Tid")
                Spacer()
                Text(tidTekst).foregroundStyle(.secondary)
            }
            .padding(.vertical, 10)
            Divider()
            Picker("Kalender", selection: $kalenderKey) {
                ForEach(calendar.writableCalendars) { c in
                    Text(c.name).tag(c.id)
                }
            }
            .padding(.vertical, 4)
            if event.attendees.contains(where: { !$0.isSelf }) {
                Divider()
                Toggle("Ta med deltakerne (de får invitasjon)", isOn: $medDeltakere)
                    .padding(.vertical, 6)
            }
        }
        .padding(.horizontal, 14)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
    }

    private var tidTekst: String {
        if event.allDay { return "Hele dagen (som før)" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "nb_NO")
        f.dateFormat = "HH:mm"
        return "\(f.string(from: event.start))–\(f.string(from: event.end)) (som før)"
    }

    private var forklaring: String {
        if valgte.isEmpty { return "Velg én eller flere dager. Tittel, sted, notater og vedlegg kopieres." }
        let f = DateFormatter()
        f.locale = Locale(identifier: "nb_NO")
        f.dateFormat = "EEEE d. MMMM"
        let tekst = valgte.sorted().prefix(4).map { f.string(from: $0) }.joined(separator: ", ")
        let mer = valgte.count > 4 ? " og \(valgte.count - 4) til" : ""
        return "Lager en kopi " + tekst + mer + ". Tittel, sted, notater og vedlegg kopieres."
    }

    // MARK: Lagre

    private func lagre() {
        guard let mål = calendar.calendar(kalenderKey) ?? calendar.defaultCalendar else { return }
        for d in Self.utkast(event, til: valgte.sorted(), medDeltakere: medDeltakere) {
            calendar.lagreIBakgrunnen(d, in: mål, scope: .this, send: medDeltakere)
        }
        onFerdig?()
        dismiss()
    }

    /// Ett nytt utkast per valgt dag, med samme klokkeslett og varighet som originalen
    static func utkast(_ e: CalEvent, til dager: [Date], medDeltakere: Bool) -> [EventDraft] {
        let originalDag = CalendarMath.cal.startOfDay(for: e.start)
        return dager.compactMap { dag in
            guard let skift = CalendarMath.cal.dateComponents([.day], from: originalDag, to: dag).day else { return nil }
            var d = EventDraft.editing(e)
            d.existing = nil
            d.recurrence = nil
            d.sourceItemID = nil
            d.start = CalendarMath.add(.day, skift, to: d.start)
            d.end = CalendarMath.add(.day, skift, to: d.end)
            d.attendees = medDeltakere ? e.attendees : []
            return d
        }
    }
}
