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
    @State private var lagrede = Innlogginger.alle()
    @State private var bekreftSlett = false
    @State private var visAdresser = false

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

                Section {
                    // Knapp (ikke NavigationLink): lista står i redigeringsmodus, og da er lenker slått av
                    Button { visAdresser = true } label: {
                        HStack {
                            Label("Interne adresser", systemImage: "link")
                            Spacer()
                            Text(Oppsett.komplett ? "Lagt inn" : "Mangler").foregroundStyle(Oppsett.komplett ? Color.secondary : Color.orange)
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                        }
                    }
                }

                Section {
                    Toggle(isOn: Binding(get: { Innlogginger.automatisk }, set: { Innlogginger.automatisk = $0; lagrede = Innlogginger.alle() })) {
                        Label("Logg inn automatisk", systemImage: "person.badge.key")
                    }
                    ForEach(lagrede, id: \.self) { host in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(host)
                                Text(Innlogginger.hent(host)?.user ?? "").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Glem", role: .destructive) { Innlogginger.slett(host); lagrede = Innlogginger.alle() }
                                .buttonStyle(.borderless)
                        }
                    }
                } header: {
                    Text("Innlogginger")
                } footer: {
                    Text("Appen husker brukernavn og passord du logger inn med på sidene i appen, og fyller dem inn selv neste gang (for eksempel når TPO har logget deg ut). Lagres bare i nøkkelringen på telefonen. Trykk Glem for å fjerne en innlogging.")
                }

                Section {
                    Button("Slett alt på denne telefonen", role: .destructive) { bekreftSlett = true }
                        .confirmationDialog("Slette alt Jobb har lagret?", isPresented: $bekreftSlett, titleVisibility: .visible) {
                            Button("Slett alt", role: .destructive) {
                                Task { await Personvern.slettAlt(); lagrede = Innlogginger.alle(); store.selected = .dagsverk }
                            }
                        } message: {
                            Text("Telefonlisten, TPO-kopien, innlogginger, innstillinger og innloggingen på jobbsidene fjernes. Du må logge inn på nytt.")
                        }
                } header: {
                    Text("Personvern")
                } footer: {
                    Text("Alt Jobb lagrer, ligger bare på denne telefonen: ikke i iCloud-sikkerhetskopien, ikke på noen server. Telefonlisten og TPO-kopien er kryptert når telefonen er låst. Krasjer appen, sendes en anonym krasjrapport (uten innhold) til utvikleren.")
                }
            }
            .listStyle(.insetGrouped)
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Innstillinger")
            .navigationDestination(isPresented: $visAdresser) { InterneAdresser(store: store) }
            .onAppear { lagrede = Innlogginger.alle() }
        }
    }
}

/// Skjemalenke, SharePoint-område og mappe. Står ikke i koden (repoet er offentlig), bare i nøkkelringen.
struct InterneAdresser: View {
    @ObservedObject var store: WebStore
    @State private var skjema = Oppsett.skjema
    @State private var omrade = Oppsett.spOmrade
    @State private var mappe = Oppsett.voMappe
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            Section {
                TextField("https://forms.cloud.microsoft/…", text: $skjema, axis: .vertical)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
            } header: { Text("Skjema «Lok til stamme»") } footer: { Text("Hele lenken til Forms-skjemaet.") }
            Section {
                TextField("Navnet etter /sites/", text: $omrade)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
            } header: { Text("SharePoint-område") }
            Section {
                TextField("Mappenavn", text: $mappe)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
            } header: { Text("Mappe for vognopptak") } footer: {
                Text("Mappen i «Delte dokumenter» der vognopptakene ligger. Alt her lagres bare i nøkkelringen på telefonen.")
            }
        }
        .navigationTitle("Interne adresser")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Lagre") {
                    Oppsett.skjema = skjema; Oppsett.spOmrade = omrade; Oppsett.voMappe = mappe
                    store.oppsettEndret()
                    dismiss()
                }
            }
        }
    }
}
