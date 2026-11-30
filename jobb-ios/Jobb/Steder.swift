import SwiftUI
import Security

/// Koder og telefonnumre per sted (dørkoder, toalettkoder, nøkkelskap, skifter, porter …).
/// Lagres bare i nøkkelringen på telefonen – aldri i koden (repoet er offentlig).
/// Dagsverk viser dem ved oppgavene som går til eller fra stedet.
struct StedFelt: Codable, Identifiable, Hashable {
    var id = UUID()
    var navn: String
    var type: String      // "kode" eller "tlf"
    var verdi: String = ""
}

struct Sted: Codable, Identifiable, Hashable {
    var id = UUID()
    var navn: String
    var felt: [StedFelt]
}

enum StedLager {
    private static let service = "no.sparhell.jobb.steder"

    /// Stedene Tor nevnte 30.11.2026, med tomme felt han fyller ut selv.
    static let mal: [Sted] = [
        Sted(navn: "Ål", felt: [StedFelt(navn: "Dørkode", type: "kode")]),
        Sted(navn: "Kongsvinger", felt: [StedFelt(navn: "Toalettkode", type: "kode")]),
        Sted(navn: "Sørli", felt: [StedFelt(navn: "Toalettkode", type: "kode")]),
        Sted(navn: "Hove", felt: [StedFelt(navn: "Toalettkode", type: "kode")]),
        Sted(navn: "Kristiansand", felt: [
            StedFelt(navn: "Ekspedisjonsbygget", type: "kode"),
            StedFelt(navn: "Nøkkelskap", type: "kode"),
            StedFelt(navn: "Skifteren", type: "tlf"),
            StedFelt(navn: "Ekspedisjonsbygget", type: "tlf"),
            StedFelt(navn: "Indre port", type: "tlf"),
            StedFelt(navn: "Ytre port", type: "tlf"),
            StedFelt(navn: "TXP Kristiansand", type: "tlf"),
        ]),
    ]

    static func load() -> [Sted] {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data,
              let list = try? JSONDecoder().decode([Sted].self, from: d) else { return mal }
        return list
    }

    static func save(_ list: [Sted]) {
        guard let d = try? JSONEncoder().encode(list) else { return }
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service]
        let attrs: [String: Any] = [kSecValueData as String: d, kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock]
        if SecItemUpdate(base as CFDictionary, attrs as CFDictionary) == errSecItemNotFound {
            SecItemAdd(base.merging(attrs) { $1 } as CFDictionary, nil)
        }
    }
}

/// Ark for å legge inn og endre koder og telefonnumre. `fokus`: stedet som skal vises først.
struct StederSheet: View {
    @ObservedObject var store: WebStore
    var fokus: String?
    @Environment(\.dismiss) private var dismiss
    @State private var nyttSted = false
    @State private var nyttStedNavn = ""
    @State private var nyttFelt: (sted: UUID, type: String)?
    @State private var nyttFeltNavn = ""

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                List {
                    ForEach($store.steder) { $sted in
                        Section {
                            ForEach($sted.felt) { $f in
                                HStack {
                                    Label(f.navn, systemImage: f.type == "tlf" ? "phone" : "key")
                                        .foregroundStyle(.primary)
                                    Spacer()
                                    TextField(f.type == "tlf" ? "Nummer" : "Kode", text: $f.verdi)
                                        .multilineTextAlignment(.trailing)
                                        .keyboardType(f.type == "tlf" ? .phonePad : .numbersAndPunctuation)
                                        .font(.body.monospacedDigit())
                                        .frame(maxWidth: 160)
                                }
                                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                    Button(role: .destructive) { sted.felt.removeAll { $0.id == f.id } } label: { Label("Slett", systemImage: "trash") }
                                }
                            }
                            Menu {
                                Button { nyttFelt = (sted.id, "kode") } label: { Label("Kode", systemImage: "key") }
                                Button { nyttFelt = (sted.id, "tlf") } label: { Label("Telefonnummer", systemImage: "phone") }
                            } label: { Label("Legg til", systemImage: "plus.circle") }
                        } header: {
                            Text(sted.navn)
                        }
                        .id(sted.navn)
                    }
                }
                .listStyle(.insetGrouped)
                .onAppear { if let fokus { proxy.scrollTo(fokus, anchor: .top) } }
            }
            .navigationTitle("Koder og telefonnumre")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button { nyttSted = true } label: { Label("Nytt sted", systemImage: "plus") } }
                ToolbarItem(placement: .confirmationAction) { Button("Ferdig") { dismiss() } }
            }
            .alert("Nytt sted", isPresented: $nyttSted) {
                TextField("Stasjon, f.eks. Hamar", text: $nyttStedNavn)
                Button("Legg til") {
                    let n = nyttStedNavn.trimmingCharacters(in: .whitespaces)
                    if !n.isEmpty { store.steder.append(Sted(navn: n, felt: [])) }
                    nyttStedNavn = ""
                }
                Button("Avbryt", role: .cancel) { nyttStedNavn = "" }
            }
            .alert(nyttFelt?.type == "tlf" ? "Nytt telefonnummer" : "Ny kode",
                   isPresented: Binding(get: { nyttFelt != nil }, set: { if !$0 { nyttFelt = nil } })) {
                TextField("Hva gjelder det, f.eks. Toalett", text: $nyttFeltNavn)
                Button("Legg til") {
                    if let nf = nyttFelt, let i = store.steder.firstIndex(where: { $0.id == nf.sted }) {
                        let n = nyttFeltNavn.trimmingCharacters(in: .whitespaces)
                        store.steder[i].felt.append(StedFelt(navn: n.isEmpty ? (nf.type == "tlf" ? "Telefon" : "Kode") : n, type: nf.type))
                    }
                    nyttFeltNavn = ""; nyttFelt = nil
                }
                Button("Avbryt", role: .cancel) { nyttFeltNavn = ""; nyttFelt = nil }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .onDisappear { store.saveSteder() }
    }
}
