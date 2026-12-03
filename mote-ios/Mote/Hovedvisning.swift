import SwiftUI

// Felles for iPhone-appen (MoteApp.swift) og Mac-appen (mote-mac).

extension URL: @retroactive Identifiable { public var id: String { absoluteString } }

/// Fanene: Møter, Ta stilling, Spør + søk. På den indre skjermen blir de et sidepanel.
struct Hovedvisning: View {
    @Environment(Store.self) private var store
    @State private var fane = "moter"

    var body: some View {
        TabView(selection: $fane) {
            Tab("Møter", systemImage: "calendar", value: "moter") { MoterView() }
            Tab("Ta stilling", systemImage: "checklist", value: "stilling") { TaStillingView() }
            Tab("Spør", systemImage: "sparkles", value: "spor") { SporView() }
            Tab("Søk", systemImage: "magnifyingglass", value: "sok", role: .search) { SokView() }
        }
        .tabViewStyle(.sidebarAdaptable)
        #if os(macOS)
        // Bytt mellom møtedesignene (Tor 3.12.2026)
        .tabViewSidebarBottomBar { DesignVelger() }
        #endif
        .overlay(alignment: .bottom) { AngreBoble() }
        .onReceive(NotificationCenter.default.publisher(for: .visFane)) { n in
            if let f = n.object as? String { fane = f }
        }
    }
}
