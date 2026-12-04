import SwiftUI

// Brevs kalendertillegg oppå de felles kalenderskjermene (felles/KalenderSkjermer, 3.12.2026):
// invitasjoner og forslag fra e-post.

extension ProposedEvent {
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

}

extension Invitation {
    var proposal: ProposedEvent { ProposedEvent(title: title, start: start, end: end, allDay: allDay) }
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
        .task { await calendar.oppdaterFersk(around: month) }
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
    @State private var valgtDag = CalendarMath.cal.startOfDay(for: Date())
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            CalendarMonthView(newEvent: $newEvent, focus: focus, proposal: proposal, valgtDag: $valgtDag)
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

/// Forslag om kalenderhendelse øverst i en e-post.
struct SuggestionBanner: View {
    let suggestion: EventSuggestion
    /// Står alt i kalenderen under dette navnet: da vises det i stedet for «Legg til» (Tor 3.12.2026)
    var altIKalenderen: String? = nil
    /// Det som ellers står i kalenderen den dagen, på én linje (Tor 3.12.2026)
    var sammeDag: String? = nil
    /// Uka i kalenderen: lukket som standard, åpnes med «Vis uka» inni boblen (Tor 3.12.2026)
    var uke: AnyView? = nil
    let onAdd: () -> Void
    let onDismiss: () -> Void
    @State private var visUka = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "calendar.badge.plus")
                    .font(.title2)
                    .foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(suggestion.title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(2)
                    Text(suggestion.whenText + (suggestion.location.isEmpty ? "" : " · \(suggestion.location)"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    if let altIKalenderen {
                        Label("Står alt i kalenderen: «\(altIKalenderen)»", systemImage: "checkmark.circle.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.green)
                    } else if let sammeDag, !sammeDag.isEmpty {
                        Text("Samme dag: \(sammeDag)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 8) {
                if altIKalenderen != nil {
                    Button("OK", action: onDismiss)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                } else {
                    Button("Legg til", action: onAdd)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    Button("Nei takk", action: onDismiss)
                        .buttonStyle(.borderless)
                        .controlSize(.small)
                }
                Spacer(minLength: 0)
                if uke != nil {
                    Button {
                        withAnimation(.snappy) { visUka.toggle() }
                    } label: {
                        Label(visUka ? "Skjul uka" : "Vis uka", systemImage: visUka ? "chevron.up" : "chevron.down")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .sensoryFeedback(.selection, trigger: visUka)
                }
            }
            if visUka, let uke {
                uke.transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(12)
        .background(Theme.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal)
        .padding(.bottom, 10)
    }
}
