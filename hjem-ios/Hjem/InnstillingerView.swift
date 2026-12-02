import SwiftUI
import EventKit

struct InnstillingerView: View {
    @EnvironmentObject var store: Store
    @ObservedObject private var varsler = Varsler.shared
    @Environment(\.dismiss) private var dismiss
    @State private var henter = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Hvem bruker den", selection: $store.hvem) {
                        Text("Tor").tag("Tor")
                        Text("Elisabeth").tag("Elisabeth")
                    }
                    Picker("Visning", selection: $store.visning) {
                        Text("Vanlig").tag("auto")
                        Text("Veggskjerm").tag("vegg")
                    }
                } header: {
                    Text("Denne enheten")
                } footer: {
                    Text("Veggskjerm holder skjermen på og viser alle uleste beskjeder som nye. På iPaden kan du låse den til appen med Veiledet tilgang (Innstillinger → Tilgjengelighet).")
                }

                Section {
                    if let s = store.sted {
                        LabeledContent("Posisjon", value: s.navn ?? "Lagret")
                    }
                    Button {
                        Task { henter = true; await store.settPosisjon(); henter = false }
                    } label: {
                        HStack { Text("Bruk posisjonen til denne enheten"); if henter { Spacer(); ProgressView() } }
                    }
                } header: {
                    Text("Været")
                } footer: {
                    Text("Trykk her mens du er hjemme. Posisjonen deles av alle enhetene. Værdata fra MET Norway (yr).")
                }

                Section {
                    Toggle("Nye beskjeder og ting på listene", isOn: $varsler.pa)
                    if let f = varsler.feil { Text(f).font(.footnote).foregroundStyle(.red) }
                } header: {
                    Text("Varsler")
                } footer: {
                    Text("Du får varsel når noen legger igjen en beskjed til deg eller legger noe på handle- eller huskelista. Det du legger til selv, varsles ikke.")
                }

                KalenderValg()

                Section {
                    LabeledContent("Innlogget som", value: API.shared.email ?? "")
                    Button("Logg ut", role: .destructive) { store.loggUt(); dismiss() }
                }

                Section {
                    LabeledContent("Versjon", value: (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "") + " (" + (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") + ")")
                }
            }
            .navigationTitle("Innstillinger")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Ferdig") { dismiss() } }
            }
        }
    }
}

/// Hvilke kalendere på denne enheten som vises på veggen (design-review 1.12.2026)
struct KalenderValg: View {
    @State private var kalendere: [EKCalendar] = []
    @State private var skjult = Set(UserDefaults.standard.stringArray(forKey: "skjulteKalendere") ?? [])

    var body: some View {
        Section {
            if kalendere.isEmpty {
                Text("Ingen kalendere funnet, eller Hjem har ikke tilgang ennå.").foregroundStyle(.secondary)
            }
            ForEach(kalendere, id: \.calendarIdentifier) { k in
                Toggle(isOn: Binding(get: { !skjult.contains(k.calendarIdentifier) }, set: { vis in
                    if vis { skjult.remove(k.calendarIdentifier) } else { skjult.insert(k.calendarIdentifier) }
                    UserDefaults.standard.set(Array(skjult), forKey: "skjulteKalendere")
                    NotificationCenter.default.post(name: .EKEventStoreChanged, object: nil)
                })) {
                    Label { Text(k.title) } icon: { Circle().fill(Color(cgColor: k.cgColor)).frame(width: 12, height: 12) }
                }
            }
        } header: {
            Text("Kalendere på veggen")
        } footer: {
            Text("Gjelder kalenderen på iPaden. Kalenderne hentes fra kontoene som er lagt inn på denne enheten.")
        }
        .task {
            if EKEventStore.authorizationStatus(for: .event) == .fullAccess {
                kalendere = EKEventStore().calendars(for: .event).sorted { $0.title < $1.title }
            }
        }
    }
}
