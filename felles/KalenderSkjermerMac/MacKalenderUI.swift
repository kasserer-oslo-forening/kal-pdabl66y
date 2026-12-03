import SwiftUI

// FELLES KALENDERSKJERMER FOR MAC (felles/KalenderSkjermerMac, 3.12.2026): brukes av Almanakk for Mac og Brev for Mac.
// Tilstanden for kalendervinduet (MacUI) og flytting ved dra og slipp.

/// Visningene i hovedvinduet
enum Visning: String, CaseIterable, Identifiable {
    case dag, uke, maaned
    var id: String { rawValue }
    var tittel: String {
        switch self {
        case .dag: return "Dag"
        case .uke: return "Uke"
        case .maaned: return "Måned"
        }
    }
}

/// En hendelse som er dratt til en ny dag eller tid og venter på svar (deltakere)
struct Flytting: Identifiable {
    let id = UUID()
    let event: CalEvent
    let start: Date
    let end: Date
}

/// Tilstanden i hovedvinduet (delt med menylinja, så hurtigtastene virker)
@MainActor
final class MacUI: ObservableObject {
    static let shared = MacUI()

    @Published var visning: Visning {
        didSet {
            UserDefaults.standard.set(visning.rawValue, forKey: "almanakk.mac.visning")
            valgtForslag = nil
        }
    }
    /// Møteforslaget som vises i midten (nil = kalenderen)
    @Published var valgtForslag: UUID?
    @Published var nyttForslag = false
    /// Dagen som er valgt (styrer hvilken uke/måned som vises og dagslista i panelet)
    @Published var dato = CalendarMath.cal.startOfDay(for: Date())
    @Published var valgtHendelse: String?
    /// Måneden som fyller mest av månedsvisningen mens du ruller (tittelen følger den)
    @Published var synligMåned: Date?
    @Published var skjema: EventDraft?
    /// Hendelsen som dupliseres til andre dager (arket med kalenderen)
    @Published var dupliser: CalEvent?
    /// Kalenderen skjemaet skal starte med (fra «/jobb» i hurtigvinduet)
    @Published var skjemaKalender: String?
    @Published var hurtig = false
    @Published var søk = ""
    @Published var søkAktiv = false
    @Published var visPanel = true
    @Published var slettValgt = false
    @Published var flytting: Flytting?
    /// Innloggingsark for synk (vises ved oppstart når innloggingen mangler, og fra linja nederst i sidemenyen)
    @Published var visSynkInnlogging = false

    private init() {
        visning = Visning(rawValue: UserDefaults.standard.string(forKey: "almanakk.mac.visning") ?? "") ?? .maaned
    }

    func iDag() {
        dato = CalendarMath.cal.startOfDay(for: Date())
        valgtForslag = nil
    }

    func bla(_ retning: Int) {
        valgtForslag = nil
        switch visning {
        case .dag: dato = CalendarMath.add(.day, retning, to: dato)
        case .uke: dato = CalendarMath.add(.day, 7 * retning, to: dato)
        case .maaned:
            // Har du rullet til en annen måned, blar pilene fra den du ser
            if let s = synligMåned, !CalendarMath.sameMonth(s, dato) {
                dato = CalendarMath.add(.month, retning, to: s)
            } else {
                dato = CalendarMath.add(.month, retning, to: dato)
            }
        }
    }

    func velg(_ e: CalEvent) {
        valgtHendelse = e.id
        visPanel = true
    }

    func nyHendelse(_ dag: Date? = nil, time: Int? = nil) {
        let d = dag ?? dato
        if let time {
            let start = CalendarMath.cal.date(bySettingHour: time, minute: 0, second: 0, of: d) ?? d
            skjema = EventDraft(start: start, end: start.addingTimeInterval(3600))
        } else {
            skjema = EventDraft.at(d)
        }
    }

    var tittel: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "nb_NO")
        switch visning {
        case .dag:
            f.dateFormat = "EEEE d. MMMM yyyy"
            return f.string(from: dato).capitalizedFirst
        case .uke:
            let man = CalendarMath.monday(of: dato)
            let søn = CalendarMath.add(.day, 6, to: man)
            f.dateFormat = CalendarMath.sameMonth(man, søn) ? "MMMM yyyy" : "MMM"
            let måned = CalendarMath.sameMonth(man, søn)
                ? f.string(from: man)
                : f.string(from: man) + "–" + { f.dateFormat = "MMM yyyy"; return f.string(from: søn) }()
            return "Uke \(CalendarMath.weekNumber(dato)) · " + måned
        case .maaned:
            f.dateFormat = "LLLL yyyy"
            return f.string(from: synligMåned ?? dato).capitalizedFirst
        }
    }
}

/// Flytte en hendelse som er dratt til en annen dag eller tid
enum MacFlytt {
    /// Spør først når hendelsen har deltakere. Gjentakende: bare denne forekomsten.
    @MainActor
    static func start(_ e: CalEvent, til start: Date, calendar: CalendarStore) {
        let varighet = e.end.timeIntervalSince(e.start)
        let slutt = start.addingTimeInterval(varighet)
        guard abs(start.timeIntervalSince(e.start)) >= 60 else { return }
        if e.attendees.contains(where: { !$0.isSelf }) {
            MacUI.shared.flytting = Flytting(event: e, start: start, end: slutt)
        } else {
            utfør(e, start: start, end: slutt, send: false, calendar: calendar)
        }
    }

    @MainActor
    static func utfør(_ e: CalEvent, start: Date, end: Date, send: Bool, calendar: CalendarStore) {
        guard let cal = calendar.calendar(e.calendarKey) else { return }
        var d = EventDraft.editing(e)
        d.start = start
        // Heldags: skjemaet bruker siste dag, ikke dagen etter
        d.end = e.allDay ? max(start, CalendarMath.add(.day, -1, to: end)) : end
        Task {
            do { _ = try await calendar.save(d, in: cal, scope: .this, send: send) }
            catch { calendar.error = KalenderApp.beskriv(error) }
        }
    }
}

