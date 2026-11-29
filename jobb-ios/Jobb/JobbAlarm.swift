import Foundation
import SwiftUI
import AlarmKit
import ActivityKit

/// Alarmer før oppmøte, satt med AlarmKit (ringer som en vanlig vekkeklokke, også i stille modus).
/// Det settes alltid to:
///  1. den dempede lyden «jobbalarm.wav» (spilt inn svakere – apper kan ikke stille volumet selv,
///     så den spilles i forhold til alarmvolumet på telefonen),
///  2. fem minutter etter med systemets vanlige alarmlyd, som reserve hvis den første ikke vekker
///     eller lydfila ikke virker.
/// Appen ser bare alarmer den har satt selv, ikke Klokke-appens.
struct JobbAlarmMeta: AlarmMetadata {}

/// Det Dagsverk ba om: oppmøtet alarmen gjelder, og om det er nattevakt (da foreslås 2 t før).
struct AlarmRequest: Identifiable {
    let id = UUID()
    let oppmote: Date
    let title: String
    let natt: Bool

    /// Valgene i rekkefølgen de vises (det foreslåtte først).
    var leads: [Int] { natt ? [2, 1] : [1, 2] }
}

@MainActor
enum JobbAlarm {
    static let backupMinutes = 5
    private static let idsKey = "alarm.ids", dateKey = "alarm.tid", oppmoteKey = "alarm.oppmote"

    struct State { let first: Date; let backup: Date; let oppmote: Date? }

    /// Alarmene appen har satt, hvis minst én fortsatt står og ikke har gått.
    static func current() -> State? {
        let d = UserDefaults.standard
        guard let ids = d.stringArray(forKey: idsKey)?.compactMap(UUID.init(uuidString:)), !ids.isEmpty,
              let first = d.object(forKey: dateKey) as? Date else { return nil }
        let backup = first.addingTimeInterval(TimeInterval(backupMinutes * 60))
        guard backup > Date() else { return nil }
        let alarms = (try? AlarmManager.shared.alarms) ?? []
        guard alarms.contains(where: { ids.contains($0.id) }) else { return nil }
        return State(first: first, backup: backup, oppmote: d.object(forKey: oppmoteKey) as? Date)
    }

    /// Setter alarm 1 (dempet) kl. `date` og alarm 2 (vanlig lyd) fem minutter etter.
    static func schedule(at date: Date, oppmote: Date, title: String) async throws {
        switch AlarmManager.shared.authorizationState {
        case .notDetermined:
            guard try await AlarmManager.shared.requestAuthorization() == .authorized else { throw err("Jobb har ikke lov til å sette alarmer") }
        case .denied:
            throw err("Jobb har ikke lov til å sette alarmer (Innstillinger › Apper › Jobb)")
        default: break
        }
        cancelAll()

        let backupDate = date.addingTimeInterval(TimeInterval(backupMinutes * 60))
        var ids: [String] = []
        do {
            let first = UUID()
            _ = try await AlarmManager.shared.schedule(id: first, configuration: config(at: date, title: title, soft: true))
            ids.append(first.uuidString)
            let backup = UUID()
            _ = try await AlarmManager.shared.schedule(id: backup, configuration: config(at: backupDate, title: "Alarm 2 – " + title, soft: false))
            ids.append(backup.uuidString)
        } catch {
            // Halvveis satt er verre enn ingenting: ta bort det som ble satt, og si fra.
            for s in ids { if let id = UUID(uuidString: s) { try? AlarmManager.shared.cancel(id: id) } }
            throw err("Alarmene ble ikke satt: \(error.localizedDescription)")
        }
        let d = UserDefaults.standard
        d.set(ids, forKey: idsKey)
        d.set(date, forKey: dateKey)
        d.set(oppmote, forKey: oppmoteKey)
    }

    private static func config(at date: Date, title: String, soft: Bool) -> AlarmManager.AlarmConfiguration<JobbAlarmMeta> {
        let stop = AlarmButton(text: "Stopp", textColor: .white, systemImageName: "stop.circle")
        let alert = AlarmPresentation.Alert(title: LocalizedStringResource(stringLiteral: title), stopButton: stop)
        let attributes = AlarmAttributes<JobbAlarmMeta>(presentation: AlarmPresentation(alert: alert), metadata: JobbAlarmMeta(), tintColor: .orange)
        return AlarmManager.AlarmConfiguration<JobbAlarmMeta>(schedule: .fixed(date), attributes: attributes, sound: soft ? .named("jobbalarm.wav") : .default)
    }

    /// Fjerner alle alarmer appen har satt (også den gamle enkeltalarmen fra før).
    private static func cancelAll() {
        let d = UserDefaults.standard
        var old = d.stringArray(forKey: idsKey) ?? []
        if let single = d.string(forKey: "alarm.id") { old.append(single); d.removeObject(forKey: "alarm.id") }
        for s in old { if let id = UUID(uuidString: s) { try? AlarmManager.shared.cancel(id: id) } }
        d.removeObject(forKey: idsKey)
    }

    private static func err(_ s: String) -> NSError { NSError(domain: "Jobb", code: 10, userInfo: [NSLocalizedDescriptionKey: s]) }
}
