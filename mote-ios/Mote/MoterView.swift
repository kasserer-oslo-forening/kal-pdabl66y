import SwiftUI

/// Møtelista. Kommende: møtene fra de siste to ukene øverst («Nylig»), så alle kommende møter gruppert per måned.
/// Tidligere: hele historikken per måned, nyeste først. Hver rad har datoen tydelig til venstre, som i Kalender.
/// Som Mail/Påminnelser: liste til venstre, møtet til høyre på den indre skjermen.
struct MoterView: View {
    @Environment(Store.self) private var store
    @State private var valgt: String?
    @State private var nyttMote = false
    @State private var filter = "alle"
    @State private var visning = Visning.kommende

    enum Visning: String { case kommende, tidligere }
    static let utenMote = "opptak-uten-mote"

    #if os(macOS)
    /// Mac: Møter, Ta stilling, Spør eller Søk – valgt med knappene øverst (Tor 3.12.2026)
    var fane: Binding<String> = .constant("moter")
    init(fane: Binding<String> = .constant("moter")) { self.fane = fane }
    /// Mac (Tor 2.12.2026): når et møte åpnes, blir sakslista menyen til venstre, og saken åpnes til høyre.
    @State private var detalj: MacDetalj?
    /// Møtet som har sakslista i menyen (bare når visningen for møtet er «meny»)
    private var aapent: String? {
        guard let v = valgt, v != Self.utenMote, MacVisning.shared.visning(for: v) == .meny else { return nil }
        return v
    }
    #endif

    var body: some View {
        #if os(macOS)
        NavigationSplitView {
            if let a = aapent, store.mote(a) != nil {
                SaksMeny(moteId: a, detalj: $detalj) { lukkMote() }
            } else {
                moteliste
            }
        } detail: {
            if fane.wrappedValue == "stilling" {
                TaStillingView()
            } else if fane.wrappedValue == "spor" {
                SporView()
            } else if fane.wrappedValue == "sok" {
                SokView()
            } else if valgt == Self.utenMote && aapent == nil {
                NavigationStack { OpptakView(moteId: nil) }
            } else if let d = detalj {
                MacDetaljVisning(detalj: d).id(d)
            } else {
                ContentUnavailableView("Velg et møte", systemImage: "doc.text.magnifyingglass")
            }
        }
        .onChange(of: valgt) { _, ny in
            if ny != nil { fane.wrappedValue = "moter" }
            guard let ny, ny != Self.utenMote else { return }
            withAnimation { detalj = .oversikt(ny) }
        }
        .toolbar {
            // Fanene som knapper midt i verktøylinja, som Dag/Uke/Måned i Kalender
            ToolbarItem(placement: .principal) {
                Picker("Vis", selection: fane) {
                    Label("Møter", systemImage: "calendar").tag("moter")
                    Label("Ta stilling", systemImage: "checklist").tag("stilling")
                    Label("Spør", systemImage: "sparkles").tag("spor")
                    Label("Søk", systemImage: "magnifyingglass").tag("sok")
                }
                .pickerStyle(.segmented)
                .labelStyle(.titleAndIcon)
                .fixedSize()
            }
            ToolbarItem(placement: .primaryAction) { DesignVelger() }
        }
        .onChange(of: aapent) { _, ny in
            // Byttet til «folder seg ut i lista»: vis møtet til høyre, ikke en enkelt sak
            if ny == nil, let v = valgt, v != Self.utenMote { detalj = .oversikt(v) }
        }
        #else
        NavigationSplitView {
            moteliste
        } detail: {
            if valgt == Self.utenMote {
                NavigationStack { OpptakView(moteId: nil) }
            } else if let valgt, store.mote(valgt) != nil {
                NavigationStack { MoteView(moteId: valgt) }.id(valgt)
                    .task(id: valgt) { await store.lastMote(valgt) }
            } else {
                ContentUnavailableView("Velg et møte", systemImage: "doc.text.magnifyingglass")
            }
        }
        #endif
    }

    #if os(macOS)
    private func lukkMote() {
        withAnimation { valgt = nil }
    }
    #endif

    private var moteliste: some View {
            List(selection: $valgt) {
                if visning == .kommende {
                    // Møtet du er på nå, tydelig øverst (Tor 3.12.2026)
                    if !pagar.isEmpty {
                        Section {
                            ForEach(pagar) { m in PagarRad(mote: m).tag(m.id) }
                        } header: {
                            Label("Pågår nå", systemImage: "dot.radiowaves.left.and.right").foregroundStyle(.red)
                        }
                    }
                    if !nylig.isEmpty {
                        Section("Nylig") {
                            ForEach(nylig) { m in MoteRad(mote: m).tag(m.id) }
                        }
                    }
                    ForEach(perManed(kommende), id: \.0) { maned, liste in
                        Section(maned) {
                            ForEach(liste) { m in MoteRad(mote: m).tag(m.id) }
                        }
                    }
                    if kommende.isEmpty && !store.moter.isEmpty {
                        Text("Ingen kommende møter.").foregroundStyle(.secondary)
                    }
                    Section {
                        Button("Tidligere møter (\(tidligere.count))", systemImage: "clock.arrow.circlepath") {
                            withAnimation { visning = .tidligere }
                        }
                    }
                } else {
                    Section {
                        Button("Kommende møter (\(kommende.count))", systemImage: "calendar") {
                            withAnimation { visning = .kommende }
                        }
                    }
                    ForEach(perManed(tidligere), id: \.0) { maned, liste in
                        Section(maned) {
                            ForEach(liste) { m in MoteRad(mote: m).tag(m.id) }
                        }
                    }
                }
                // Opptak som ikke hører til et møte (Referat flyttet inn i Møter 2.12.2026)
                Section {
                    Label(OpptakStore.shared.erAktivt(forMote: nil) ? "Opptak uten møte · pågår" : "Opptak uten møte (\(OpptakStore.shared.utenMote.count))",
                          systemImage: "waveform").tag(Self.utenMote)
                }
                if store.moter.isEmpty && !store.laster {
                    ContentUnavailableView("Ingen møter ennå", systemImage: "calendar",
                                           description: Text("Sakspapirer du deler til appen, og de daglige kjøringene, legger møtene inn her."))
                }
                if let f = store.feil { Text(f).font(.footnote).foregroundStyle(.red) }
                if let t = store.utenNett {
                    Label("Uten nett – viser det som er lagret \(t.formatted(.relative(presentation: .named)))", systemImage: "wifi.slash")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle(visning == .kommende ? "Møter" : "Tidligere møter")
            .navigationSubtitle(filterNavn)
            .refreshable { await store.lastMoter(); await OpptakStore.shared.hent() }
            .task { await OpptakStore.shared.hent() }
            .toolbar {
                ToolbarItem(placement: .oppe) {
                    Menu("Vis", systemImage: "line.3.horizontal.decrease.circle") {
                        Picker("Møter", selection: $visning.animation()) {
                            Label("Kommende", systemImage: "calendar").tag(Visning.kommende)
                            Label("Tidligere", systemImage: "clock.arrow.circlepath").tag(Visning.tidligere)
                        }
                        Picker("Organ", selection: $filter) {
                            Text("Alle møter").tag("alle")
                            ForEach(kategorier) { k in
                                Section(k.navn) {
                                    Label("Alt i \(k.rawValue)", systemImage: "square.stack").tag("kat:\(k.rawValue)")
                                    ForEach(organer(i: k), id: \.self) { Text($0).tag($0) }
                                }
                            }
                        }
                        Divider()
                        Button("Logg ut", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                            API.shared.signOut(); NotificationCenter.default.post(name: .loggetUt, object: nil)
                        }
                    }
                }
                ToolbarItem(placement: .nede) {
                    Button("Nytt møte", systemImage: "plus") { nyttMote = true }
                        .buttonStyle(.borderedProminent)
                }
            }
            .sheet(isPresented: $nyttMote) { NyttMoteArk { valgt = $0 } }
            .onReceive(NotificationCenter.default.publisher(for: .nyttMote)) { _ in nyttMote = true }
    }

    private var filterNavn: String {
        if filter == "alle" { return "" }
        if filter.hasPrefix("kat:") { return Organkategori(rawValue: String(filter.dropFirst(4)))?.navn ?? "" }
        return filter
    }
    /// Organer per hovedkategori (NLF, LO, SV, Annet) – så filteret ikke blir én lang liste.
    private var kategorier: [Organkategori] { Organkategori.allCases.filter { !organer(i: $0).isEmpty } }
    private func organer(i k: Organkategori) -> [String] {
        Array(Set(store.moter.filter { $0.kategori == k }.map(\.organ))).filter { !$0.isEmpty }.sorted()
    }
    private func passer(_ m: Mote) -> Bool {
        if filter == "alle" { return true }
        if filter.hasPrefix("kat:") { return "kat:\(m.kategori.rawValue)" == filter }
        return m.organ == filter
    }
    /// Møter som pågår nå (vises bare én gang, øverst)
    private var pagar: [Mote] { store.moter.filter { $0.pagar() } }
    private var kommende: [Mote] { store.kommende.filter(passer).filter { !$0.pagar() } }
    /// Tidligere møter, nyeste først.
    private var tidligere: [Mote] {
        store.tidligere.filter(passer).sorted { ($0.startDato ?? .distantPast) > ($1.startDato ?? .distantPast) }
    }
    /// Møter som var de siste 14 dagene – så det du nettopp var på, er lett å finne.
    private var nylig: [Mote] {
        let grense = Date().addingTimeInterval(-14 * 86400)
        return tidligere.filter { ($0.startDato ?? .distantPast) >= grense && !$0.pagar() }
    }
    private func perManed(_ moter: [Mote]) -> [(String, [Mote])] {
        let f = DateFormatter(); f.locale = Locale(identifier: "nb_NO"); f.dateFormat = "LLLL yyyy"
        var res: [(String, [Mote])] = []
        for m in moter {
            let k = m.startDato.map { f.string(from: $0).capitalizedFirst } ?? "Uten dato"
            if let i = res.firstIndex(where: { $0.0 == k }) { res[i].1.append(m) } else { res.append((k, [m])) }
        }
        return res
    }
}

/// Møtet som pågår: stor tittel, hvor i programmet vi er, og hva som kommer
struct PagarRad: View {
    let mote: Mote
    var body: some View {
        TimelineView(.everyMinute) { ctx in
            let nn = mote.naaOgNeste(naa: ctx.date)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Circle().fill(.red).frame(width: 8, height: 8)
                    Text(mote.organKort).font(.subheadline).foregroundStyle(.secondary)
                    if OpptakStore.shared.erAktivt(forMote: mote.id) {
                        Text("Opptak pågår").font(.caption.bold()).foregroundStyle(.red)
                    }
                }
                Text(mote.tittel).font(.title2.bold())
                if let n = nn.naa { Text(n).font(.body.weight(.semibold)).foregroundStyle(.tint) }
                if let n = nn.neste { Text(n).font(.subheadline).foregroundStyle(.secondary) }
            }
            .padding(.vertical, 6)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Én rad i møtelista: datoen stort til venstre (ukedag over dagen, som i Kalender), tittel, organ og klokkeslett.
struct MoteRad: View {
    let mote: Mote
    private static let nb = Locale(identifier: "nb_NO")

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(spacing: 0) {
                Text(ukedag).font(.caption.weight(.semibold)).foregroundStyle(erIDag ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                Text(dag).font(.title2.weight(.semibold)).monospacedDigit()
                    .foregroundStyle(erIDag ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
            }
            .frame(minWidth: 40)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(mote.tittel).font(.headline).lineLimit(2)
                    Spacer(minLength: 4)
                    if mote.erKommende, !Dato.relativ(mote.startDato).isEmpty {
                        Text(Dato.relativ(mote.startDato)).font(.caption.bold()).foregroundStyle(.tint)
                    }
                }
                Text(undertekst).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                if let s = mote.sammendrag, !mote.erKommende {
                    Text(s).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                }
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(mote.tittel), \(Dato.medTid(mote.startDato)), \(mote.organ)")
    }

    private var erIDag: Bool { mote.startDato.map { Calendar.current.isDateInToday($0) } ?? false }
    private var ukedag: String {
        guard let d = mote.startDato else { return "–" }
        return d.formatted(.dateTime.weekday(.abbreviated).locale(Self.nb)).replacingOccurrences(of: ".", with: "").uppercased()
    }
    private var dag: String { mote.startDato.map { "\(Calendar.current.component(.day, from: $0))" } ?? "?" }
    private var undertekst: String {
        guard let d = mote.startDato else { return mote.organKort }
        let k = Calendar.current.dateComponents([.hour, .minute], from: d)
        let tid = String(format: "%02d:%02d", k.hour ?? 0, k.minute ?? 0)
        // Heldagsmøter uten klokkeslett er lagret kl. 12 – vis bare organet da.
        return Calendar.current.component(.hour, from: d) == 12 && Calendar.current.component(.minute, from: d) == 0
            ? mote.organKort : "\(mote.organKort) · kl. \(tid)"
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
            .innebygdTittel()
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
        .macArk()
    }
}

extension Notification.Name { static let loggetUt = Notification.Name("loggetUt") }
