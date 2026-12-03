import Felles
import SwiftUI
import AppKit

@main
struct HjemMacApp: App {
    @StateObject private var store = Store.shared
    @StateObject private var data = MacData.shared
    @StateObject private var varsler = Varsler.shared
    @StateObject private var synk = Synk.shared
    @AppStorage("menylinje") private var menylinje = true

    init() {
        Krasjrapport.start(app: "hjem")
        Synk.shared.start()
    }

    var body: some Scene {
        Window("Hjem", id: "hoved") {
            HovedVindu()
                .environmentObject(store)
                .environmentObject(data)
                .environmentObject(synk)
                .frame(minWidth: 820, minHeight: 560)
        }
        .defaultSize(width: 1180, height: 780)
        .commands { HjemKommandoer(store: store, synk: synk) }

        Settings {
            InnstillingerVindu()
                .environmentObject(store)
                .environmentObject(data)
                .environmentObject(varsler)
        }

        MenuBarExtra("Hjem", systemImage: "house.fill", isInserted: $menylinje) {
            Menylinje()
                .environmentObject(store)
                .environmentObject(data)
                .environmentObject(synk)
        }
        .menuBarExtraStyle(.window)
    }
}

/// Henter alt hvert 20. sekund så lenge appen kjører (også uten vindu, fra menylinjen).
@MainActor
final class Synk: ObservableObject {
    static let shared = Synk()
    @Published var henter = false
    @Published var visNyBeskjed = false
    @Published var valgt: Seksjon? = .oversikt
    private var startet = false

    func start() {
        guard !startet else { return }
        startet = true
        Varsler.shared.start()
        Task {
            while !Task.isCancelled {
                await oppdater()
                try? await Task.sleep(for: .seconds(20))
            }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in await Synk.shared.oppdater() }
        }
    }

    func oppdater() async {
        guard !henter, Store.shared.innlogget else { return }
        henter = true
        defer { henter = false }
        await Store.shared.last()
        Varsler.shared.sjekk(Store.shared)
        await MacData.shared.lastAlt()
    }
}

struct HjemKommandoer: Commands {
    @ObservedObject var store: Store
    @ObservedObject var synk: Synk

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Ny beskjed …") { synk.visNyBeskjed = true }
                .keyboardShortcut("n", modifiers: [.command, .shift])
        }
        CommandGroup(after: .undoRedo) {
            Button("Angre sletting") { store.angreSletting() }
                .keyboardShortcut("z", modifiers: [.command, .option])
                .disabled(store.angreRad == nil)
        }
        CommandMenu("Vis") {
            ForEach(Array(Seksjon.allCases.enumerated()), id: \.element) { i, s in
                if i < 9 {
                    Button(s.navn) { synk.valgt = s }
                        .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: .command)
                } else {
                    Button(s.navn) { synk.valgt = s }
                }
            }
            Divider()
            Button("Oppdater") { Task { await synk.oppdater() } }
                .keyboardShortcut("r")
        }
    }
}
