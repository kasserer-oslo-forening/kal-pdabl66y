import Foundation
import AlarmKit

/// Alarmfunksjonen er fjernet (Tor 30.11.2026: stoler ikke på den).
/// Dette rydder bort alarmer som fortsatt står fra før, så de ikke ringer.
enum JobbAlarm {
    @MainActor
    static func removeAll() {
        for a in (try? AlarmManager.shared.alarms) ?? [] { try? AlarmManager.shared.cancel(id: a.id) }
        for k in ["alarm.ids", "alarm.tid", "alarm.oppmote", "alarm.info", "alarm.id"] { UserDefaults.standard.removeObject(forKey: k) }
    }
}
