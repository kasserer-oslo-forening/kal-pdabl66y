import SwiftUI

// MARK: - Ta stilling

/// Alle saker det skal fattes vedtak i på kommende møter, så Tor kan ta stilling på forhånd. Sveip for For/Mot.
struct TaStillingView: View {
    @Environment(Store.self) private var store
    @State private var saker: [SakMedMote] = []
    @State private var bareUten = true
    @State private var laster = false

    private var gruppert: [(String, [SakMedMote])] {
        var res: [(String, [SakMedMote])] = []
        let liste = saker
            .filter { !bareUten || $0.mitt_standpunkt == nil }
            .sorted { ($0.mote_moter.start ?? "") < ($1.mote_moter.start ?? "") }
        for s in liste {
            let k = "\(s.mote_moter.tittel) – \(Dato.kort(Dato.les(s.mote_moter.start)))"
            if let i = res.firstIndex(where: { $0.0 == k }) { res[i].1.append(s) } else { res.append((k, [s])) }
        }
        return res
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(gruppert, id: \.0) { tittel, liste in
                    Section(tittel) {
                        ForEach(liste) { s in
                            NavigationLink(value: s.id) {
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        if let nr = s.nr { Text(nr).font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
                                        StatusMerke(status: s.status)
                                        Spacer()
                                        if let st = s.mitt_standpunkt.flatMap(Standpunkt.init(rawValue:)) {
                                            Label(st.kort, systemImage: st.symbol).font(.caption.bold()).foregroundStyle(farge(st))
                                        }
                                    }
                                    Text(s.tittel).font(.body.weight(.semibold))
                                    if let f = s.forslag { Text("Forslag: \(f)").font(.footnote).foregroundStyle(.secondary).lineLimit(3) }
                                    else if let sm = s.sammendrag { Text(sm).font(.footnote).foregroundStyle(.secondary).lineLimit(3) }
                                }
                            }
                            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                                Button("For", systemImage: "hand.thumbsup.fill") { sett(s, .for_) }.tint(.green)
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button("Mot", systemImage: "hand.thumbsdown.fill") { sett(s, .mot) }.tint(.red)
                                Button("Usikker", systemImage: "questionmark.circle") { sett(s, .usikker) }.tint(.gray)
                            }
                            .contextMenu {
                                ForEach(Standpunkt.allCases) { st in
                                    Button(st.navn, systemImage: st.symbol) { sett(s, st) }
                                }
                                Button("Fjern standpunkt", systemImage: "xmark.circle") { sett(s, nil) }
                            }
                        }
                    }
                }
                if gruppert.isEmpty && !laster {
                    ContentUnavailableView(bareUten ? "Du har tatt stilling til alt" : "Ingen vedtakssaker",
                                           systemImage: "checkmark.seal",
                                           description: Text("Her kommer sakene som skal vedtas på kommende møter."))
                }
            }
            .navigationTitle("Ta stilling")
            .navigationDestination(for: String.self) { SakView(sakId: $0) }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Toggle(isOn: $bareUten) { Label("Bare uten standpunkt", systemImage: "line.3.horizontal.decrease") }
                        .toggleStyle(.button)
                }
            }
            .refreshable { await last() }
            .task { await last() }
            .sensoryFeedback(.selection, trigger: saker.map(\.mitt_standpunkt))
        }
    }

    private func last() async {
        laster = true
        defer { laster = false }
        if let s = try? await store.taStilling() { saker = s }
        // Last sakene inn i lageret, så SakView finner dem
        for id in Set(saker.map(\.mote_id)) where store.saker[id] == nil { await store.lastMote(id) }
    }

    private func sett(_ s: SakMedMote, _ st: Standpunkt?) {
        if let i = saker.firstIndex(where: { $0.id == s.id }) { saker[i].mitt_standpunkt = st?.rawValue }
        if let sak = store.sak(s.id) { store.settStandpunkt(sak, st) } else { Task { await store.settStandpunkt(sakId: s.id, st) } }
    }
}

// MARK: - Spør

/// Spør Claude om alt i møtehistorikken: «Hva vedtok vi sist om …», «Oppsummer siste styremøte».
struct SporView: View {
    @Environment(Store.self) private var store
    @State private var samtaler: [Samtale] = []
    @State private var tekst = ""
    @State private var venter = false
    @State private var feil: String?

    private let forslag = [
        "Hva vedtok vi sist om frikjøpet?",
        "Oppsummer siste styremøte",
        "Hvilke saker har gått igjen i flere møter i år?",
        "Hva har vi bevilget penger til i 2026?",
    ]

    var body: some View {
        NavigationStack {
            ScrollViewReader { rull in
                List {
                    if samtaler.isEmpty && !venter {
                        Section {
                            ForEach(forslag, id: \.self) { f in Button(f) { Task { await send(f) } } }
                        } header: { Text("Prøv for eksempel") } footer: {
                            Text("Claude søker i alle møtene, sakene, vedtakene og notatene dine.")
                        }
                    }
                    ForEach(samtaler) { s in Section { SamtaleBoble(s: s) }.id(s.id) }
                    if venter { Section { HStack { ProgressView(); Text("Claude leter i møtene …").foregroundStyle(.secondary) } }.id("venter") }
                    if let feil { Section { Text(feil).foregroundStyle(.red).font(.footnote) } }
                    Section {
                        TextField("Spør om møtene dine …", text: $tekst, axis: .vertical)
                            .lineLimit(1...5)
                            .onSubmit { Task { await send(tekst) } }
                        Button("Send", systemImage: "paperplane") { Task { await send(tekst) } }
                            .disabled(tekst.trimmingCharacters(in: .whitespaces).isEmpty || venter)
                    }
                    .id("bunn")
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: samtaler.count) { _, _ in withAnimation { rull.scrollTo("bunn") } }
            }
            .navigationTitle("Spør")
            .task { samtaler = await store.samtaler() }
        }
    }

    private func send(_ q: String) async {
        let q = q.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, !venter else { return }
        tekst = ""; venter = true; feil = nil
        defer { venter = false }
        do { samtaler.append(try await store.spor(q)) } catch { feil = error.localizedDescription }
    }
}

// MARK: - Søk

struct SokView: View {
    @Environment(Store.self) private var store
    @State private var q = ""
    @State private var treff: [Sokestreff] = []

    var body: some View {
        NavigationStack {
            List {
                ForEach(treff) { t in
                    NavigationLink(value: t.sak_id) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(t.tittel).font(.body.weight(.semibold))
                            Text("\(t.mote_tittel) · \(Dato.kort(Dato.les(t.start)))\(t.nr.map { " · sak \($0)" } ?? "")")
                                .font(.caption).foregroundStyle(.secondary)
                            if let v = t.vedtak { Text("Vedtak: \(v)").font(.footnote).lineLimit(2) }
                            else if let u = t.utdrag { Text(u).font(.footnote).foregroundStyle(.secondary).lineLimit(2) }
                        }
                    }
                }
                if treff.isEmpty && !q.isEmpty {
                    ContentUnavailableView.search(text: q)
                }
            }
            .navigationTitle("Søk")
            .navigationDestination(for: String.self) { id in
                SakView(sakId: id).task {
                    if store.sak(id) == nil, let m = treff.first(where: { $0.sak_id == id })?.mote_id { await store.lastMote(m) }
                }
            }
            .searchable(text: $q, prompt: "Saker, vedtak, personer …")
            .task(id: q) {
                guard q.count >= 2 else { treff = []; return }
                try? await Task.sleep(for: .milliseconds(300))
                if !Task.isCancelled, let t = try? await store.sok(q) { treff = t }
            }
        }
    }
}
