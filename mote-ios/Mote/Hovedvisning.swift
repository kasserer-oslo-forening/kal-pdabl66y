import SwiftUI

// Felles for iPhone-appen (MoteApp.swift) og Mac-appen (mote-mac).

extension URL: @retroactive Identifiable { public var id: String { absoluteString } }

/// Fanene: Møter, Ta stilling, Spør + søk. På den indre skjermen blir de et sidepanel.
struct Hovedvisning: View {
    @Environment(Store.self) private var store
    @State private var fane = "moter"

    var body: some View {
        #if os(macOS)
        // Mac (Tor 3.12.2026): to kolonner, møtelista og møtet. Ta stilling, Spør og Søk er knapper øverst (som Dag/Uke/Måned i Kalender).
        MoterView(fane: $fane)
            .overlay(alignment: .bottom) { AngreBoble() }
            .onReceive(NotificationCenter.default.publisher(for: .visFane)) { n in
                if let f = n.object as? String { fane = f }
            }
        #else
        TabView(selection: $fane) {
            Tab("Møter", systemImage: "calendar", value: "moter") { MoterView() }
            Tab("Ta stilling", systemImage: "checklist", value: "stilling") { TaStillingView() }
            Tab("Spør", systemImage: "sparkles", value: "spor") { SporView() }
            Tab("Søk", systemImage: "magnifyingglass", value: "sok", role: .search) { SokView() }
        }
        .tabViewStyle(.sidebarAdaptable)
        .overlay(alignment: .bottom) { AngreBoble() }
        .onReceive(NotificationCenter.default.publisher(for: .visFane)) { n in
            if let f = n.object as? String { fane = f }
        }
        #endif
    }
}
