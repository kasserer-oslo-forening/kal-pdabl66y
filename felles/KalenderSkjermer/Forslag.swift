import SwiftUI

// FELLES KALENDERSKJERMER: invitasjoner og forslag som vises i måneden (fra Brev, felles fra 3.12.2026).
// Almanakk bruker dem ikke ennå, men månedsvisningen kan vise dem. Brevs egne deler (sjekk mot egne
// kalendere, invitasjonsuka) ligger i brev-ios/Brev/Views/Kalenderforslag.swift.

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

