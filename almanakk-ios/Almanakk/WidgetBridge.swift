import Foundation
import WidgetKit

/// Skriver kalenderdata og vær til widgetene når noe endres i appen.
@MainActor
final class WidgetBridge {
    static let shared = WidgetBridge()

    weak var calendar: CalendarStore?
    var weather: [Date: DayWeather] = [:]
    private var pending = false

    /// Samler opp endringer og skriver én gang
    func scheduleWrite() {
        guard !pending else { return }
        pending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.pending = false
            self?.write()
        }
    }

    private func write() {
        guard let store = calendar else { return }
        let settings = store.settings
        let cal = CalendarMath.cal
        let from = CalendarMath.add(.day, -1, to: cal.startOfDay(for: Date()))
        let to = CalendarMath.add(.day, 32, to: from)

        var seen = Set<String>()
        var events: [WidgetSnapshot.Event] = []
        for (day, list) in store.byDay where day >= from && day < to {
            for e in list where !store.erSkjult(e) && seen.insert(e.id).inserted {
                events.append(.init(id: e.id, calendarKey: e.calendarKey, title: e.title,
                                    start: e.start, end: e.end, allDay: e.allDay,
                                    location: e.location, birthday: e.isBirthday))
            }
        }
        events.sort { $0.start < $1.start }

        let snapshot = WidgetSnapshot(
            updated: Date(),
            calendars: store.calendars.map { .init(key: $0.id, name: $0.name, colorHex: $0.colorHex) },
            sets: settings.calendarSets.map { .init(id: $0.id.uuidString, name: $0.name, keys: $0.calendarKeys) },
            activeSetID: settings.activeCalendarSet?.uuidString,
            hideBirthdays: settings.hideBirthdays,
            events: events,
            weather: settings.showWeather
                ? weather.map { .init(day: $0.key, icon: $0.value.icon, high: $0.value.high, low: $0.value.low) }
                : []
        )
        snapshot.save()
        WidgetCenter.shared.reloadAllTimelines()
    }
}
