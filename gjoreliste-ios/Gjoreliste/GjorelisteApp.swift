import Felles
import SwiftUI
import EventKit
import AppIntents
import UserNotifications

@main
struct GjorelisteApp: App {
    @StateObject private var store = Store.shared

    init() { VarselKnapper.registrer(); Krasjrapport.start(app: "gjoreliste"); Klokke.shared.start() }
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            Group {
                if store.loggedIn { MainView() } else { LoginView() }
            }
            .environmentObject(store)
            .task { if store.loggedIn { await store.load() } }
            .onChange(of: phase) { _, p in
                if p == .active { KomboAktivitet.ryddUtlopt() }
                if p == .active, store.loggedIn { Task { await store.load(); await store.merkeVedAapning() } }
                if p == .background { store.oppdaterMerke() }
            }
            .onOpenURL { store.handle($0) }
            .onReceive(NotificationCenter.default.publisher(for: .EKEventStoreChanged)) { _ in
                store.scheduleSync()
            }
        }
    }
}

// MARK: - Siri og Snarveier (design-review 30.11.2026)

/// «Legg til i Gjøreliste»: ny oppgave uten å åpne appen. Lagres i den lokale køen og sendes når det er nett.
struct AddTaskIntent: AppIntent {
    static var title: LocalizedStringResource = "Legg til i Gjøreliste"
    static var description = IntentDescription("Legger til en ny oppgave i gjørelista.")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "Oppgave", requestValueDialog: "Hva vil du legge til?")
    var text: String

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return .result(dialog: "Jeg fikk ikke med meg noe å legge til.") }
        await Store.shared.add(t, undo: false)
        return .result(dialog: "La til «\(t)».")
    }
}

/// «Hvor mange poeng har jeg?»: dagens poeng og hvor langt det er til dagsmålet.
struct PointsTodayIntent: AppIntent {
    static var title: LocalizedStringResource = "Poeng i dag"
    static var description = IntentDescription("Forteller hvor mange poeng du har i dag.")
    static var openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let s = Store.shared
        let st = s.todayStats()
        let rest = s.goal - st.p
        let tekst = rest > 0
            ? "Du har \(st.p) poeng og \(st.n) gjort i dag. \(rest) igjen til dagsmålet."
            : "Du har \(st.p) poeng i dag. Dagsmålet er nådd – alt nå er bonus!"
        return .result(dialog: IntentDialog(stringLiteral: tekst))
    }
}

struct GjorelisteShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: AddTaskIntent(),
                    phrases: ["Legg til i \(.applicationName)", "Ny oppgave i \(.applicationName)"],
                    shortTitle: "Ny oppgave", systemImageName: "plus.circle")
        AppShortcut(intent: PointsTodayIntent(),
                    phrases: ["Hvor mange poeng har jeg i \(.applicationName)", "Poeng i \(.applicationName)"],
                    shortTitle: "Poeng i dag", systemImageName: "star.circle")
    }
}

// MARK: - Knapper i varslene: «Gjort» og «I morgen» (design-review 30.11.2026)

@MainActor
final class VarselKnapper: NSObject, UNUserNotificationCenterDelegate {
    static let oppgave = "oppgave"
    static let delegat = VarselKnapper()

    static func registrer() {
        let gjort = UNNotificationAction(identifier: "gjort", title: "Gjort", options: [],
                                         icon: UNNotificationActionIcon(systemImageName: "checkmark.circle"))
        let imorgen = UNNotificationAction(identifier: "imorgen", title: "I morgen", options: [],
                                           icon: UNNotificationActionIcon(systemImageName: "arrow.turn.up.right"))
        let kategori = UNNotificationCategory(identifier: oppgave, actions: [gjort, imorgen], intentIdentifiers: [])
        let senter = UNUserNotificationCenter.current()
        senter.setNotificationCategories([kategori])
        senter.delegate = delegat
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let id = response.notification.request.identifier
        let handling = response.actionIdentifier
        await MainActor.run {
            let store = Store.shared
            guard let t = store.tasks.first(where: { $0.id == id }) else { return }
            Task {
                switch handling {
                case "gjort": await store.complete(t)
                case "imorgen": await store.snooze(t, to: Day.add(Day.today, 1))
                default: break
                }
            }
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}
