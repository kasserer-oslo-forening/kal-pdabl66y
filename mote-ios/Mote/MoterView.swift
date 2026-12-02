import SwiftUI

/// Møtelista: kommende møter øverst, tidligere møter gruppert per måned. Som Mail/Påminnelser: liste til venstre, møtet til høyre på den indre skjermen.
struct MoterView: View {
    @Environment(Store.self) private var store
    @State private var valgt: String?
    @State private var nyttMote = false
    @State private var filter = "alle"

    var body: some View {
        NavigationSplitView {
            List(selection: $valgt) {
                if !kommende.isEmpty {
                    Section("Kommende") {
                        ForEach(kommende) { m in MoteRad(mote: m).tag(m.id) }
                    }
                }
                ForEach(tidligereGruppert, id: \.0) { maned, liste in
                    Section(maned) {
                        ForEach(liste) { m in MoteRad(mote: m).tag(m.id) }
                    }
                }
                if store.moter.isEmpty && !store.laster {
                    ContentUnavailableView("Ingen møter ennå", systemImage: "calendar",
                                           description: Text("Sakspapirer du deler til appen, og de daglige kjøringene, legger møtene inn her."))
                }
                if let f = store.feil { Text(f).font(.footnote).foregroundStyle(.red) }
            }
            .navigationTitle("Møter")
            .refreshable { await store.lastMoter() }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("Vis", systemImage: "line.3.horizontal.decrease.circle") {
                        Picker("Vis", selection: $filter) {
                            Text("Alle organer").tag("alle")
                            ForEach(organer, id: \.self) { Text($0).tag($0) }
                        }
                        Divider()
                        Button("Logg ut", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                            API.shared.signOut(); NotificationCenter.default.post(name: .loggetUt, object: nil)
                        }
                    }
                }
                ToolbarItem(placement: .bottomBar) {
                    Button("Nytt møte", systemImage: "plus") { nyttMote = true }
                        .buttonStyle(.borderedProminent)
                }
            }
            .sheet(isPresented: $nyttMote) { NyttMoteArk { valgt = $0 } }
        } detail: {
            if let valgt, store.mote(valgt) != nil {
                NavigationStack { MoteView(moteId: valgt) }.id(valgt)
                    .task(id: valgt) { await store.lastMote(valgt) }
            } else {
                ContentUnavailableView("Velg et møte", systemImage: "doc.text.magnifyingglass")
            }
        }
    }

    private var organer: [String] { Array(Set(store.moter.map(\.organ))).filter { !$0.isEmpty }.sorted() }
    private func passer(_ m: Mote) -> Bool { filter == "alle" || m.organ == filter }
    private var kommende: [Mote] { store.kommende.filter(passer) }
    private var tidligereGruppert: [(String, [Mote])] {
        let f = DateFormatter(); f.locale = Locale(identifier: "nb_NO"); f.dateFormat = "LLLL yyyy"
        var res: [(String, [Mote])] = []
        for m in store.tidligere.filter(passer) {
            let k = m.startDato.map { f.string(from: $0).capitalizedFirst } ?? "Uten dato"
            if let i = res.firstIndex(where: { $0.0 == k }) { res[i].1.append(m) } else { res.append((k, [m])) }
        }
        return res
    }
}

struct MoteRad: View {
    let mote: Mote
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(mote.tittel).font(.headline).lineLimit(1)
                Spacer()
                if mote.erKommende, !Dato.relativ(mote.startDato).isEmpty {
                    Text(Dato.relativ(mote.startDato)).font(.caption.bold()).foregroundStyle(.tint)
                }
            }
            Text("\(mote.organKort) · \(Dato.kort(mote.startDato))").font(.subheadline).foregroundStyle(.secondary)
            if let s = mote.sammendrag, !mote.erKommende {
                Text(s).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .padding(.vertical, 2)
    }
}

struct NyttMoteArk: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var lukk
    var laget: (String) -> Void
    @State private var tittel = ""
    @State private var organ = "Styret, Osloforeningen"
    @State private var start = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: .now.addingTimeInterval(86400)) ?? .now
    @State private var sted = "Møllergata 10"

    var body: some View {
        NavigationStack {
            Form {
                TextField("Tittel, f.eks. Styremøte 1-2027", text: $tittel)
                TextField("Organ", text: $organ)
                DatePicker("Tid", selection: $start)
                TextField("Sted", text: $sted)
            }
            .navigationTitle("Nytt møte")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Avbryt") { lukk() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Lag") {
                        Task {
                            if let m = await store.nyttMote(tittel: tittel, organ: organ, start: start, sted: sted) { laget(m.id) }
                            lukk()
                        }
                    }
                    .disabled(tittel.isEmpty)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

extension Notification.Name { static let loggetUt = Notification.Name("loggetUt") }
