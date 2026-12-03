#if os(macOS)
import SwiftUI

/// Hvordan sakene vises på Mac (Tor 2.12.2026). Kan velges per møte; standarden står i Innstillinger.
enum SakVisning: String, CaseIterable, Identifiable {
    case meny   // sakslista blir menyen til venstre, saken åpnes til høyre
    case utvid  // saken folder seg ut i sakslista med alle detaljene under tittelen
    var id: String { rawValue }
    var navn: String {
        switch self {
        case .meny: "Sakslista i menyen til venstre"
        case .utvid: "Sakene folder seg ut i lista"
        }
    }
    var symbol: String { self == .meny ? "sidebar.left" : "list.bullet.indent" }
}

@MainActor @Observable
final class MacVisning {
    static let shared = MacVisning()
    private let d = UserDefaults.standard
    private static let standardNokkel = "mote.sakvisning.standard"
    private static let perMoteNokkel = "mote.sakvisning.permote"

    var standard: SakVisning { didSet { d.set(standard.rawValue, forKey: Self.standardNokkel) } }
    private(set) var perMote: [String: String] { didSet { d.set(perMote, forKey: Self.perMoteNokkel) } }

    private init() {
        standard = SakVisning(rawValue: d.string(forKey: Self.standardNokkel) ?? "") ?? .utvid
        perMote = (d.dictionary(forKey: Self.perMoteNokkel) as? [String: String]) ?? [:]
    }

    func visning(for moteId: String) -> SakVisning { perMote[moteId].flatMap(SakVisning.init(rawValue:)) ?? standard }
    func sett(_ v: SakVisning, for moteId: String) { perMote[moteId] = v == standard ? nil : v.rawValue }
    func binding(for moteId: String) -> Binding<SakVisning> {
        Binding(get: { self.visning(for: moteId) }, set: { self.sett($0, for: moteId) })
    }
}

extension OpptakLenke: Identifiable {
    var id: String { [moteId, opptakId, sakId].map { $0 ?? "-" }.joined(separator: "/") }
}

/// Velg visning for dette møtet (i verktøylinja)
struct SakVisningMeny: View {
    let moteId: String
    var body: some View {
        Menu("Visning", systemImage: MacVisning.shared.visning(for: moteId).symbol) {
            Picker("Vis sakene i dette møtet", selection: MacVisning.shared.binding(for: moteId)) {
                ForEach(SakVisning.allCases) { Label($0.navn, systemImage: $0.symbol).tag($0) }
            }
            .pickerStyle(.inline)
            Divider()
            Button("Bruk dette for alle møter", systemImage: "checkmark.circle") {
                MacVisning.shared.standard = MacVisning.shared.visning(for: moteId)
            }
        }
        .help("Hvordan sakene vises i dette møtet")
    }
}

/// Alt om saken, rett under tittelen i sakslista (visningen «utvid»)
struct SakUtvidet: View {
    @Environment(Store.self) private var store
    let sak: Sak
    let aapneOpptak: (OpptakLenke) -> Void
    let aapneSak: () -> Void
    @State private var notater = ""
    @State private var lagre: Task<Void, Never>?
    @State private var visHele = false
    @State private var visReferat: Set<String> = []
    @State private var gang: [Gangsteg] = []

    private var vedlegg: [Dokument] { (store.dokumenter[sak.mote_id] ?? []).filter { $0.sak_id == sak.id } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let s = sak.sammendrag { blokk("Kort fortalt") { Text(s) } }
            if !gang.isEmpty {
                blokk("Sakens gang") { ForEach(gang) { GangRad(steg: $0, denne: $0.sak_id == sak.id) } }
            }
            if let f = sak.forslag { blokk("Forslag til vedtak") { Text(f) } }
            if let v = sak.vedtak {
                blokk("Vedtak") {
                    Label { Text(v).bold() } icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                }
            }
            if let u = sak.utfall, !u.isEmpty { blokk("Fra referatet") { Text(u) } }

            if sak.skalVedtas {
                Picker("Mitt standpunkt", selection: Binding(
                    get: { sak.mitt_standpunkt.flatMap(Standpunkt.init(rawValue:)) },
                    set: { store.settStandpunkt(sak, $0) })) {
                    Text("Ikke valgt").tag(Standpunkt?.none)
                    ForEach(Standpunkt.allCases) { s in Label(s.navn, systemImage: s.symbol).tag(Optional(s)) }
                }
                .fixedSize()
            }

            ForEach(OpptakStore.shared.opptak(forSak: sak)) { o in
                blokk("Opptak og referat · \(Opptak.tid(o.dur))") {
                    if let r = o.summary?.somTekst, !r.isEmpty {
                        Text(visReferat.contains(o.id) ? r : (o.summary?.kortSammendrag ?? r))
                            .lineLimit(visReferat.contains(o.id) ? nil : 4)
                        Button(visReferat.contains(o.id) ? "Vis mindre" : "Les hele referatet") {
                            withAnimation { if visReferat.contains(o.id) { visReferat.remove(o.id) } else { visReferat.insert(o.id) } }
                        }
                        .buttonStyle(.link)
                    }
                    Button("Åpne opptaket og transkripsjonen", systemImage: "waveform") {
                        aapneOpptak(OpptakLenke(moteId: sak.mote_id, opptakId: o.id, sakId: sak.id))
                    }
                    .buttonStyle(.link)
                }
            }

            blokk("Mine notater") {
                TextField("Notater til saken …", text: $notater, axis: .vertical)
                    .lineLimit(2...12)
                    .textFieldStyle(.roundedBorder)
                    .onChange(of: notater) { _, ny in lagreNotat(ny) }
            }

            if !sak.tekst_md.isEmpty {
                blokk("Saksframstilling") {
                    let lang = sak.tekst_md.count > 1200
                    MarkdownTekst(tekst: lang && !visHele ? String(sak.tekst_md.prefix(1200)) + " …" : sak.tekst_md)
                    if lang {
                        Button(visHele ? "Vis mindre" : "Les hele saken") { withAnimation { visHele.toggle() } }
                            .buttonStyle(.link)
                    }
                }
            }

            if !vedlegg.isEmpty {
                blokk("Dokumenter til saken") { ForEach(vedlegg) { DokumentRad(dok: $0) } }
            }
            ForEach(gang.filter { $0.sak_id != sak.id }) { g in
                let dk = (store.dokumenter[g.mote_id] ?? []).filter { $0.sak_id == g.sak_id }
                if !dk.isEmpty { blokk("Dokumenter fra \(g.mote_tittel)") { ForEach(dk) { DokumentRad(dok: $0) } } }
            }

            HStack(spacing: 16) {
                Button("Åpne saken", systemImage: "arrow.up.forward.square", action: aapneSak)
                Button("Ta opp saken", systemImage: "waveform") {
                    aapneOpptak(OpptakLenke(moteId: sak.mote_id, opptakId: nil, sakId: sak.id))
                }
            }
            .buttonStyle(.link)
        }
        .textSelection(.enabled)
        .padding(.vertical, 8)
        .padding(.leading, 38)
        .onAppear {
            notater = sak.mine_notater
            if !sak.lest { store.oppdaterSak(sak, ["lest": true]) }
        }
        .task(id: sak.id) { gang = await store.sakensGang(sak.id) }
    }

    @ViewBuilder private func blokk<C: View>(_ tittel: String, @ViewBuilder _ innhold: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(tittel).font(.caption.weight(.semibold)).foregroundStyle(.secondary).textCase(.uppercase)
            innhold()
        }
    }

    private func lagreNotat(_ tekst: String) {
        lagre?.cancel()
        let s = sak
        lagre = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, tekst != store.sak(s.id)?.mine_notater else { return }
            store.oppdaterSak(s, ["mine_notater": tekst])
        }
    }
}

/// Mac (Tor 2.12.2026): når et møte åpnes, blir sakslista menyen til venstre,
/// og det du klikker på (møtet, en sak eller et opptak) vises til høyre.
enum MacDetalj: Hashable {
    case oversikt(String)                       // møtet: info, forrige møte, notater, dokumenter
    case sak(String)
    case opptak(moteId: String, opptakId: String?, sakId: String?)
}

/// Sakslista som meny til venstre, med opptakene rett under saken de hører til.
struct SaksMeny: View {
    @Environment(Store.self) private var store
    let moteId: String
    @Binding var detalj: MacDetalj?
    let tilbake: () -> Void

    private var mote: Mote? { store.mote(moteId) }
    private var saker: [Sak] { store.saker[moteId] ?? [] }
    private var o: OpptakStore { OpptakStore.shared }

    var body: some View {
        List(selection: $detalj) {
            Section {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Om møtet")
                        if let m = mote {
                            Text(Dato.medTid(m.startDato)).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                } icon: { Image(systemName: "info.circle") }
                .tag(MacDetalj.oversikt(moteId))

                let hele = o.opptak(forMote: moteId).filter { !$0.gjelderEn(av: saker) }
                ForEach(hele) { op in
                    OpptakRad(opptak: op).tag(MacDetalj.opptak(moteId: moteId, opptakId: op.id, sakId: nil))
                }
                if hele.isEmpty {
                    Label(o.erAktivt(forMote: moteId) && o.aktivt?.sak_id == nil ? "Opptak pågår" : "Ta opp møtet", systemImage: "waveform")
                        .tag(MacDetalj.opptak(moteId: moteId, opptakId: nil, sakId: nil))
                }
            }

            // Sakslista med tidene fra programmet flettet inn (Tor 3.12.2026)
            let fl = mote?.flettet(med: saker) ?? (dager: [], resten: saker)
            ForEach(fl.dager) { dag in
                Section(dag.tittel) {
                    ForEach(dag.linjer) { l in
                        switch l.art {
                        case .sak:
                            if let sak = l.sak { menySak(sak, klokke: l.klokke, naa: l.naa) }
                        case .fortsetter:
                            if let sak = l.sak { FortsetterRad(linje: l, sak: sak).tag(MacDetalj.sak(sak.id)) }
                        case .pause:
                            ProgramPauseRad(linje: l)
                        }
                    }
                }
            }
            if fl.dager.isEmpty || !fl.resten.isEmpty {
                Section {
                    ForEach(fl.resten) { sak in menySak(sak, klokke: nil, naa: false) }
                    if saker.isEmpty && store.lasterMote.contains(moteId) {
                        HStack { ProgressView(); Text("Henter sakslista …").foregroundStyle(.secondary) }
                    } else if saker.isEmpty {
                        Text("Ingen saksliste ennå.").foregroundStyle(.secondary)
                    }
                } header: {
                    Text(fl.dager.isEmpty ? "Saksliste" : "Saker uten tid i programmet")
                }
            }
        }
        .navigationTitle(mote?.tittel ?? "Møte")
        .navigationSubtitle(mote?.organKort ?? "")
        .refreshable { await store.lastMote(moteId); await o.hent() }
        .task(id: moteId) {
            Task { await o.hent() }
            await store.lastMote(moteId)
        }
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button("Alle møter", systemImage: "chevron.backward", action: tilbake)
                    .keyboardShortcut("[", modifiers: .command)
                    .help("Tilbake til alle møter (⌘[)")
            }
            ToolbarItem(placement: .primaryAction) { SakVisningMeny(moteId: moteId) }
        }
    }

    @ViewBuilder private func menySak(_ sak: Sak, klokke: String?, naa: Bool) -> some View {
            SakRad(sak: sak, klokke: klokke, naa: naa)
                .tag(MacDetalj.sak(sak.id))
                .contextMenu {
                    ForEach(Standpunkt.allCases) { s in
                        Button(s.navn, systemImage: s.symbol) { store.settStandpunkt(sak, s) }
                    }
                    Button(sak.lest ? "Merk som ulest" : "Merk som lest", systemImage: sak.lest ? "circle.fill" : "circle") {
                        store.oppdaterSak(sak, ["lest": !sak.lest])
                    }
                    Button(sak.status == "trukket" ? "Ta saken inn igjen" : "Stryk saken", systemImage: sak.status == "trukket" ? "arrow.uturn.backward" : "strikethrough") {
                        store.oppdaterSak(sak, ["status": sak.status == "trukket" ? "aktiv" : "trukket"])
                    }
                    Divider()
                    Button("Ta opp denne saken", systemImage: "waveform") {
                        detalj = .opptak(moteId: moteId, opptakId: nil, sakId: sak.id)
                    }
                }
            ForEach(o.opptak(forSak: sak)) { op in
                OpptakRad(opptak: op)
                    .padding(.leading, 34)
                    .tag(MacDetalj.opptak(moteId: moteId, opptakId: op.id, sakId: sak.id))
            }
    }

}

/// Det som vises til høyre på Mac
struct MacDetaljVisning: View {
    @Environment(Store.self) private var store
    let detalj: MacDetalj
    @AppStorage(MoteDesign.nokkel) private var design = MoteDesign.klassisk.rawValue

    var body: some View {
        NavigationStack {
            switch detalj {
            case .oversikt(let id):
                // Designet Tor har valgt i sidemenyen (Tor 3.12.2026)
                switch MoteDesign(rawValue: design) ?? .klassisk {
                case .klassisk:
                    // Sakslista og opptakene står i menyen bare når møtet vises med «sakslista i menyen» (feil i 0.3.3–0.3.4: alltid skjult)
                    MoteView(moteId: id, sakslisteIMenyen: MacVisning.shared.visning(for: id) == .meny)
                case .tidslinje: TidslinjeDesign(moteId: id)
                case .kalender: KalenderDesign(moteId: id)
                case .fokus: FokusDesign(moteId: id)
                }
            case .sak(let id):
                SakView(sakId: id)
            case .opptak(let moteId, let opptakId, let sakId):
                OpptakView(moteId: moteId, opptakId: opptakId, sakId: sakId)
            }
        }
    }
}
#endif
