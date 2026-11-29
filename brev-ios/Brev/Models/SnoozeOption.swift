import Foundation

/// Valgene for «Utsett», som i Spark og Apple Mail («Påminn meg»)
struct SnoozeOption: Identifiable {
    let title: String
    let icon: String
    let date: Date
    var id: String { title }

    static func options(now: Date = Date()) -> [SnoozeOption] {
        let cal = CalendarMath.cal
        let hour = cal.component(.hour, from: now)
        func at(_ h: Int, daysAhead: Int = 0) -> Date {
            let day = cal.date(byAdding: .day, value: daysAhead, to: cal.startOfDay(for: now)) ?? now
            return cal.date(bySettingHour: h, minute: 0, second: 0, of: day) ?? now
        }
        var list: [SnoozeOption] = []
        if hour < 20 {
            list.append(SnoozeOption(title: "Senere i dag", icon: "clock",
                                     date: now.addingTimeInterval(3 * 3600)))
        }
        if hour < 17 {
            list.append(SnoozeOption(title: "I kveld", icon: "moon", date: at(18)))
        }
        list.append(SnoozeOption(title: "I morgen", icon: "sunrise", date: at(8, daysAhead: 1)))
        // Mandag = 2 i gregoriansk kalender; helgen er lørdag 09:00
        let weekday = cal.component(.weekday, from: now)
        if weekday != 7 && weekday != 1 {
            let toSaturday = (7 - weekday + 7) % 7
            list.append(SnoozeOption(title: "Denne helgen", icon: "sofa", date: at(9, daysAhead: toSaturday)))
        }
        let toMonday = ((2 - weekday) + 7) % 7
        list.append(SnoozeOption(title: "Neste uke", icon: "calendar",
                                 date: at(8, daysAhead: toMonday == 0 ? 7 : toMonday)))
        return list
    }

    var whenText: String { SnoozeOption.describe(date) }

    static func describe(_ date: Date) -> String {
        let cal = CalendarMath.cal
        let time = date.formatted(.dateTime.hour().minute().locale(Locale(identifier: "nb_NO")))
        if cal.isDateInToday(date) { return "i dag \(time)" }
        if cal.isDateInTomorrow(date) { return "i morgen \(time)" }
        return date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute()
            .locale(Locale(identifier: "nb_NO")))
    }
}
