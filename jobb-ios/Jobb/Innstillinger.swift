import SwiftUI

/// Innstillinger: rekkefølge og skjuling av sidene, og hva Tog-fanen viser fra FIDO.
/// Lagres på telefonen (UserDefaults).
@MainActor
final class Innstillinger: ObservableObject {
    static let shared = Innstillinger()
    private let d = UserDefaults.standard

    /// Sidene i den rekkefølgen de står i menyen. Innstillinger står alltid sist.
    @Published var rekkefolge: [Site] { didSet { d.set(rekkefolge.map(\.rawValue), forKey: "innst.rekkefolge") } }
    @Published var skjult: Set<Site> { didSet { d.set(skjult.map(\.rawValue), forKey: "innst.skjult") } }
    /// Tog-fanen: merker fra FIDO per stasjon
    @Published var fidoKpluss: Bool { didSet { d.set(fidoKpluss, forKey: "innst.fido.kpluss"); endret() } }
    @Published var fidoUbetjent: Bool { didSet { d.set(fidoUbetjent, forKey: "innst.fido.ubetjent"); endret() } }
    @Published var fidoKunngjoringer: Bool { didSet { d.set(fidoKunngjoringer, forKey: "innst.fido.kunngj"); endret() } }
    var onChange: (() -> Void)?

    private init() {
        let alle = Site.allCases.filter { $0 != .innstillinger }
        let lagret = (d.stringArray(forKey: "innst.rekkefolge") ?? []).compactMap(Site.init(rawValue:)).filter { $0 != .innstillinger }
        rekkefolge = lagret + alle.filter { !lagret.contains($0) }
        // Sirkulærer er skjult som standard, så menyen har like mange sider som før Innstillinger kom
        skjult = Set((d.stringArray(forKey: "innst.skjult") ?? ["sirkulaerer"]).compactMap(Site.init(rawValue:)))
        fidoKpluss = d.object(forKey: "innst.fido.kpluss") as? Bool ?? true
        fidoUbetjent = d.object(forKey: "innst.fido.ubetjent") as? Bool ?? false
        fidoKunngjoringer = d.object(forKey: "innst.fido.kunngj") as? Bool ?? false
    }

    var synlige: [Site] { rekkefolge.filter { !skjult.contains($0) } + [.innstillinger] }
    private func endret() { onChange?() }
}

struct InnstillingerPage: View {
    @ObservedObject var store: WebStore
    @ObservedObject var innst = Innstillinger.shared

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(innst.rekkefolge) { site in
                        Toggle(isOn: Binding(
                            get: { !innst.skjult.contains(site) },
                            set: { vis in
                                if vis { innst.skjult.remove(site) } else { innst.skjult.insert(site) }
                                if !vis, store.selected == site { store.selected = innst.synlige.first ?? .dagsverk }
                            })) {
                            Label(site.title, systemImage: site.symbol)
                        }
                    }
                    .onMove { innst.rekkefolge.move(fromOffsets: $0, toOffset: $1) }
                } header: {
                    Text("Sider i menyen")
                } footer: {
                    Text("Dra i håndtaket for å endre rekkefølgen. Slå av en side for å skjule den. Innstillinger står alltid nederst.")
                }

                Section {
                    Toggle(isOn: $innst.fidoKpluss) { Label("K+", systemImage: "k.circle") }
                    Toggle(isOn: $innst.fidoUbetjent) { Label("Ubetjent stasjon (△)", systemImage: "triangle") }
                    Toggle(isOn: $innst.fidoKunngjoringer) { Label("Kunngjøringer", systemImage: "exclamationmark.bubble") }
                    if !store.fidoStatus.isEmpty {
                        Text(store.fidoStatus).font(.footnote).foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Tog: vis fra FIDO ved stasjonene")
                } footer: {
                    Text("Leses fra ruta i FIDO-fanen for toget ditt. Står det feil, send et skjermbilde av ruta i FIDO.")
                }

                Section {
                    Button { store.stederFokus = "" } label: { Label("Koder og telefonnumre", systemImage: "key") }
                }
            }
            .listStyle(.insetGrouped)
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Innstillinger")
        }
    }
}
