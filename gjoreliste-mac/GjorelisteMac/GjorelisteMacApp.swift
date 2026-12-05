import Felles
import SwiftUI
import UserNotifications

/// Gjøreliste for Mac. Deler data- og logikkoden med iPhone-appen (Store, Score, API, Ko),
/// men skjermene er egne Mac-skjermer: tre kolonner som Påminnelser, menyer og hurtigtaster.
@main
struct GjorelisteMacApp: App {
    @StateObject private var store = Store.shared
    @StateObject private var ui = MacUI.shared
    @Environment(\.scenePhase) private var phase

    init() {
        VarselKnapper.registrer()
        Krasjrapport.start(app: "gjoreliste-mac")
    }

    var body: some Scene {
        WindowGroup("Gjøreliste", id: "main") {
            Group {
                if store.loggedIn { MacMainView() } else { MacLoginView() }
            }
            .environmentObject(store)
            .environmentObject(ui)
            .frame(minWidth: 860, minHeight: 520)
            .task { if store.loggedIn { await store.load() } }
            .onChange(of: phase) { _, p in
                if p == .active, store.loggedIn { Task { await store.load(); await store.merkeVedAapning() } }
            }
            .onOpenURL { store.handle($0) }
        }
        .defaultSize(width: 1180, height: 760)
        .commands { GjorelisteCommands(store: store, ui: ui) }

        Settings {
            MacSettingsView()
                .environmentObject(store)
                .environmentObject(ui)
        }
    }
}

/// Valg og tilstand for vinduet, delt med menyene (hurtigtastene virker på oppgaven som er valgt).
@MainActor
final class MacUI: ObservableObject {
    static let shared = MacUI()
    @Published var liste: MacListe? = .idag
    @Published var selectedId: String?
    @Published var showNew = false
    @Published var showSort = false
    @Published var search = ""
}

/// Menyene og hurtigtastene.
struct GjorelisteCommands: Commands {
    @ObservedObject var store: Store
    @ObservedObject var ui: MacUI

    private var valgt: TaskRow? {
        guard let id = ui.selectedId else { return nil }
        return store.tasks.first { $0.id == id && $0.done != true && $0.dropped != true }
    }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Ny oppgave") { ui.showNew = true }
                .keyboardShortcut("n")
                .disabled(!store.loggedIn)
            Button("Sorter nye oppgaver …") { ui.showSort = true }
                .keyboardShortcut("s", modifiers: [.command, .shift])
                .disabled(!store.loggedIn || store.sorteringsListe().isEmpty)
        }
        CommandGroup(replacing: .undoRedo) {
            Button(store.undoItem.map { "Angre: \($0.text)" } ?? "Angre") {
                if let u = store.undoItem { Task { await store.undo(u) } }
            }
            .keyboardShortcut("z")
            .disabled(store.undoItem == nil)
        }
        CommandMenu("Oppgave") {
            Button("Gjort") { if let t = valgt { Task { await store.complete(t) } } }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(valgt == nil)
            Button("Utsett til i morgen") { if let t = valgt { Task { await store.snooze(t, to: Day.add(store.today, 1)) } } }
                .keyboardShortcut("t")
                .disabled(valgt == nil)
            Button("Utsett til mandag") { if let t = valgt { Task { await store.snooze(t, to: Day.nextMonday(store.today)) } } }
                .keyboardShortcut("t", modifiers: [.command, .shift])
                .disabled(valgt == nil)
            Button("Hent tilbake til i dag") { if let t = valgt { Task { await store.bringBack(t) } } }
                .disabled(valgt?.snooze == nil)
            Divider()
            Button(valgt.map { store.prioritet($0) == .hevet } == true ? "Normal prioritet" : "Hev prioriteten") {
                if let t = valgt { Task { await store.hev(t) } }
            }
            .keyboardShortcut(.upArrow, modifiers: [.command, .option])
            .disabled(valgt == nil)
            Button(valgt.map { store.prioritet($0) == .dempet } == true ? "Normal prioritet" : "Demp prioriteten") {
                if let t = valgt { Task { await store.demp(t) } }
            }
            .keyboardShortcut(.downArrow, modifiers: [.command, .option])
            .disabled(valgt == nil)
            Button(valgt?.star == 1 ? "Ikke viktig for meg" : "Viktig for meg") { if let t = valgt { Task { await store.star(t, 1) } } }
                .keyboardShortcut("s", modifiers: [.command, .option])
                .disabled(valgt == nil)
            Divider()
            Button("Stryk") { if let t = valgt { Task { await store.drop(t) } } }
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(valgt == nil)
        }
        CommandMenu("Husarbeid") {
            ForEach(Chains.groups, id: \.id) { g in
                Menu(g.name) {
                    ForEach(Chains.chains(in: g.id), id: \.id) { c in
                        let run = store.displayRun(c)
                        ForEach(c.steps, id: \.id) { s in
                            Button("\(s.title)  +\(store.stepPoints(s))") { Task { await store.logStep(s.id) } }
                                .disabled(store.stepKind(s.id, run: run) != nil)
                        }
                        Divider()
                    }
                }
            }
        }
        CommandGroup(after: .sidebar) {
            Button("Oppdater") { Task { await store.load() } }
                .keyboardShortcut("r")
            Divider()
            ForEach(Array(MacListe.faste.enumerated()), id: \.offset) { i, l in
                Button(l.title) { ui.liste = l }
                    .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: .command)
            }
        }
    }
}

/// Varsler med «Gjort» og «I morgen» rett i varselet, som på iPhone.
final class VarselKnapper: NSObject, UNUserNotificationCenterDelegate {
    static let oppgave = "oppgave"
    static let delegat = VarselKnapper()

    static func registrer() {
        let gjort = UNNotificationAction(identifier: "gjort", title: "Gjort", options: [])
        let imorgen = UNNotificationAction(identifier: "imorgen", title: "I morgen", options: [])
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
                default: MacUI.shared.selectedId = id
                }
            }
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}

/// På Mac synkes ikke Påminnelser – det gjør iPhone-appen, så lista ikke får doble oppgaver.
final class RemindersSync {
    static let shared = RemindersSync()
    func run(store: Store) async {}
}
