import Foundation
import SwiftUI
import AlarmKit
import ActivityKit

/// Alarm én time før oppmøte, satt med AlarmKit (ringer som en vanlig vekkeklokke, også i
/// stille modus). Lyden «jobbalarm.wav» er spilt inn på 25 % styrke – apper kan ikke stille
/// volumet på en alarm selv. Appen ser bare alarmer den har satt selv, ikke Klokke-appens.
struct JobbAlarmMeta: AlarmMetadata {}

@MainActor
enum JobbAlarm {
    private static let idKey = "alarm.id", dateKey = "alarm.tid"

    /// Alarmen appen har satt, hvis den fortsatt står og ikke har gått.
    static func current() -> Date? {
        guard let s = UserDefaults.standard.string(forKey: idKey), let id = UUID(uuidString: s),
              let date = UserDefaults.standard.object(forKey: dateKey) as? Date else { return nil }
        guard date > Date() else { return nil }
        let alarms = (try? AlarmManager.shared.alarms) ?? []
        return alarms.contains { $0.id == id } ? date : nil
    }

    static func schedule(at date: Date, title: String) async throws {
        switch AlarmManager.shared.authorizationState {
        case .notDetermined:
            guard try await AlarmManager.shared.requestAuthorization() == .authorized else { throw err("Jobb har ikke lov til å sette alarmer") }
        case .denied:
            throw err("Jobb har ikke lov til å sette alarmer (Innstillinger › Apper › Jobb)")
        default: break
        }
        // Bytt ut en eventuell gammel alarm fra appen
        if let s = UserDefaults.standard.string(forKey: idKey), let old = UUID(uuidString: s) {
            try? AlarmManager.shared.cancel(id: old)
        }
        let stop = AlarmButton(text: "Stopp", textColor: .white, systemImageName: "stop.circle")
        let alert = AlarmPresentation.Alert(title: LocalizedStringResource(stringLiteral: title), stopButton: stop)
        let attributes = AlarmAttributes<JobbAlarmMeta>(presentation: AlarmPresentation(alert: alert), metadata: JobbAlarmMeta(), tintColor: .orange)
        let config = AlarmManager.AlarmConfiguration<JobbAlarmMeta>(
            schedule: .fixed(date), attributes: attributes, sound: .named("jobbalarm.wav"))
        let id = UUID()
        _ = try await AlarmManager.shared.schedule(id: id, configuration: config)
        UserDefaults.standard.set(id.uuidString, forKey: idKey)
        UserDefaults.standard.set(date, forKey: dateKey)
    }

    private static func err(_ s: String) -> NSError { NSError(domain: "Jobb", code: 10, userInfo: [NSLocalizedDescriptionKey: s]) }
}
