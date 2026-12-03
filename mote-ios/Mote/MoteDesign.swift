#if os(macOS)
import SwiftUI

// Tre nye møtedesign på Mac som Tor kan bytte mellom i sidemenyen (Tor 3.12.2026, prøveordning):
// A · Tidslinje, B · Kalenderdag med inspektør, C · Nå-fokus og sakskort. «Klassisk» er den gamle lista.
// Skissene ligger på lerretet «Møter – nytt design» (claude.ai/artifact/3gTaTn7EHVroq4xttWwAvM).

enum MoteDesign: String, CaseIterable, Identifiable {
    case klassisk, tidslinje, kalender, fokus
    static let nokkel = "mote.design"
    var id: String { rawValue }
    var navn: String {
        switch self {
        case .klassisk: "Klassisk liste"
        case .tidslinje: "A · Tidslinje"
        case .kalender: "B · Kalenderdag"
        case .fokus: "C · Nå-fokus"
        }
    }
    var symbol: String {
        switch self {
        case .klassisk: "list.bullet"
        case .tidslinje: "timeline.selection"
        case .kalender: "calendar.day.timeline.left"
        case .fokus: "square.grid.2x2"
        }
    }
}

/// Menyknappen for møtedesign i verktøylinja
struct DesignVelger: View {
    @AppStorage(MoteDesign.nokkel) private var design = MoteDesign.klassisk.rawValue
    var body: some View {
        Menu {
            Picker("Møtedesign", selection: $design) {
                ForEach(MoteDesign.allCases) { d in Label(d.navn, systemImage: d.symbol).tag(d.rawValue) }
            }
            .pickerStyle(.inline)
        } label: {
            Label("Design", systemImage: "paintpalette")
        }
        .help("Møtedesign: \((MoteDesign(rawValue: design) ?? .klassisk).navn)")
        .accessibilityLabel("Velg møtedesign")
    }
}

// MARK: - Felles hjelpere

/// Store tall og titler som følger Dynamic Type (skaleres med tekststørrelsen)
struct StorSkrift: ViewModifier {
    @ScaledMetric(relativeTo: .largeTitle) private var skala: CGFloat = 1
    let storrelse: CGFloat
    let vekt: Font.Weight
    func body(content: Content) -> some View { content.font(Font.system(size: storrelse * skala, weight: vekt)) }
}
extension View {
    func storSkrift(_ storrelse: CGFloat, _ vekt: Font.Weight = .heavy) -> some View { modifier(StorSkrift(storrelse: storrelse, vekt: vekt)) }
}

enum DesignFarge {
    /// Flaten bak kort og felt
    static let flate = Color.primary.opacity(0.07)
    static func organ(_ organ: String) -> Color {
        let o = organ.lowercased()
        if o.contains("osloforeningen") { return .orange }
        switch Organkategori(organ: organ) {
        case .nlf: return .red
        case .sv: return .pink
        case .lo: return .blue
        case .annet: return .gray
        }
    }
    static func sak(_ s: Sak) -> Color {
        if s.skalVedtas && s.mitt_standpunkt == nil && !s.vedtatt { return .orange }
        switch s.type {
        case "diskusjon": return .indigo
        case "orientering": return .teal
        case "vedtak", "valg": return .orange
        default: return .gray
        }
    }
}

extension Mote {
    /// Hele programmet per dag, også etter at møtet er over (til kalender- og fokusvisningen)
    func programAlle(naa: Date = Date()) -> [Programdag] {
        guard let plan = tidsplan, !plan.isEmpty else { return [] }
        let punkter = plan.compactMap { p in Dato.les(p.tid).map { (p, $0) } }.sorted { $0.1 < $1.1 }
        let kal = Calendar.current
        var dager: [Programdag] = []
        for (p, d) in punkter {
            if let i = dager.firstIndex(where: { kal.isDate($0.dato, inSameDayAs: d) }) { dager[i].punkter.append(.init(punkt: p, tid: d)) }
            else { dager.append(Programdag(nr: dager.count + 1, dato: d, punkter: [.init(punkt: p, tid: d)])) }
        }
        let over = (sluttDato ?? punkter.last?.1 ?? naa).addingTimeInterval(30 * 60)
        if naa <= over, let naaIdx = punkter.lastIndex(where: { $0.1 <= naa }) {
            let naaTid = punkter[naaIdx].1
            for i in dager.indices { for j in dager[i].punkter.indices where dager[i].punkter[j].tid == naaTid { dager[i].punkter[j].naa = true } }
        }
        return dager
    }
}

/// Alt designene trenger om ett møte
@MainActor
struct DesignData {
    let mote: Mote
    let saker: [Sak]
    let dager: [Programdag]
    let opptak: [Opptak]

    init(mote: Mote, saker: [Sak], naa: Date = Date()) {
        self.mote = mote
        self.saker = saker
        self.dager = mote.programAlle(naa: naa)
        self.opptak = OpptakStore.shared.opptak(forMote: mote.id)
    }

    func saker(i l: Programdag.Linje) -> [Sak] { (l.punkt.saker ?? []).compactMap { nr in saker.first { $0.nr == nr } } }
    var naaLinje: Programdag.Linje? { dager.flatMap(\.punkter).first { $0.naa } }
    var nesteLinjer: [Programdag.Linje] {
        let alle = dager.flatMap(\.punkter)
        guard let i = alle.firstIndex(where: { $0.naa }) else { return Array(alle.filter { $0.tid > Date() }.prefix(2)) }
        return Array(alle.dropFirst(i + 1).filter { $0.punkt.erSak }.prefix(2))
    }
    var naaSak: Sak? { naaLinje.flatMap { saker(i: $0).first } }
    var taStilling: [Sak] { saker.filter { $0.skalVedtas && $0.mitt_standpunkt == nil && !$0.vedtatt } }
    func slutt(for l: Programdag.Linje, i dag: Programdag) -> Date {
        if let i = dag.punkter.firstIndex(of: l), i + 1 < dag.punkter.count { return dag.punkter[i + 1].tid }
        return l.tid.addingTimeInterval(30 * 60)
    }
    var datoTekst: String {
        let f = DateFormatter(); f.locale = Locale(identifier: "nb_NO"); f.dateFormat = "d. MMMM"
        guard let s = mote.startDato else { return "" }
        if let e = mote.sluttDato, !Calendar.current.isDate(s, inSameDayAs: e) {
            let d = DateFormatter(); d.locale = f.locale; d.dateFormat = "d."
            return "\(d.string(from: s))–\(f.string(from: e))"
        }
        let k = DateFormatter(); k.dateFormat = "HH:mm"
        return f.string(from: s) + " kl. " + k.string(from: s)
    }
}

/// Opptaksknappen: «Ta opp» eller «Opptak pågår 12:34»
struct DesignOpptaksknapp: View {
    let moteId: String
    var sakId: String? = nil
    var stor = false
    let aapne: (OpptakLenke) -> Void
    private var o: OpptakStore { OpptakStore.shared }

    var body: some View {
        let aktiv = o.erAktivt(forMote: moteId)
        Button {
            aapne(OpptakLenke(moteId: moteId, opptakId: aktiv ? o.aktivt?.id : nil, sakId: aktiv ? o.aktivt?.sak_id : sakId))
        } label: {
            HStack(spacing: 10) {
                Image(systemName: aktiv ? "waveform" : "mic.fill")
                    .font(stor ? .title2.bold() : .headline)
                    .frame(width: stor ? 40 : 28, height: stor ? 40 : 28)
                    .background(.white.opacity(0.22), in: .circle)
                    .symbolEffect(.variableColor.iterative, isActive: aktiv)
                VStack(alignment: .leading, spacing: 0) {
                    Text(aktiv ? "Opptak pågår" : "Ta opp").font(stor ? .title3.bold() : .headline)
                    Text(aktiv ? Opptak.tid(o.sekunder) : "Claude følger med").font(.caption).opacity(0.85)
                }
            }
            .padding(.leading, 10).padding(.trailing, 20).padding(.vertical, stor ? 12 : 8)
            .foregroundStyle(.white)
            .background(Color.red.gradient, in: .capsule)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(aktiv ? "Opptak pågår, åpne" : "Ta opp møtet")
    }
}

/// Ta opp rett til en sak (Tor 3.12.2026). Går et opptak i møtet allerede, flyttes opptaket hit («Vi er her»),
/// så hele møtet blir ett opptak delt opp per sak.
struct SakOpptaksknapp: View {
    let sak: Sak
    let aapne: (OpptakLenke) -> Void
    @State private var trykk = 0
    private var o: OpptakStore { OpptakStore.shared }
    private var merket: String { "SAK " + (sak.nr.map { $0 + ": " } ?? "") + sak.tittel }

    var body: some View {
        let aktiv = o.erAktivt(forMote: sak.mote_id)
        let her = aktiv && o.aktivt?.notes.last(where: { $0.erSak })?.text == merket
        Button {
            if aktiv { if !her { o.viErHer(sak); trykk += 1 } }
            else { aapne(OpptakLenke(moteId: sak.mote_id, opptakId: nil, sakId: sak.id)) }
        } label: {
            Label(her ? "Tar opp" : (aktiv ? "Flytt opptaket hit" : "Ta opp saken"),
                  systemImage: her ? "waveform" : (aktiv ? "mappin.and.ellipse" : "mic.fill"))
                .font(.caption.bold())
                .symbolEffect(.variableColor.iterative, isActive: her)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .foregroundStyle(her || !aktiv ? Color.white : Color.red)
                .background(her ? AnyShapeStyle(Color.red) : (aktiv ? AnyShapeStyle(Color.red.opacity(0.18)) : AnyShapeStyle(Color.red.opacity(0.85))), in: .capsule)
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: trykk)
        .help(aktiv ? "Merk at opptaket nå handler om sak \(sak.nr ?? "")" : "Start et opptak for sak \(sak.nr ?? "")")
        .accessibilityLabel(her ? "Tar opp sak \(sak.nr ?? "")" : (aktiv ? "Flytt opptaket til sak \(sak.nr ?? "")" : "Ta opp sak \(sak.nr ?? "")"))
    }
}

/// Toppen av møtet: organisasjon, stor tittel, tid og sted
struct DesignHelt: View {
    let d: DesignData
    var storrelse: CGFloat = 40
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Merke(tekst: d.mote.organKort, farge: DesignFarge.organ(d.mote.organ))
                if d.mote.pagar() { Merke(tekst: "● Pågår", farge: .red) }
                else if d.mote.status == "avholdt" { Merke(tekst: "Avholdt", farge: .green) }
            }
            Text(d.mote.tittel).storSkrift(storrelse, .heavy).lineLimit(2).minimumScaleFactor(0.6)
            HStack(spacing: 16) {
                Label(d.datoTekst, systemImage: "calendar")
                if let s = d.mote.sted, !s.isEmpty { Label(s, systemImage: "mappin.and.ellipse") }
                Label("\(d.saker.count) saker" + (d.dager.count > 1 ? " · \(d.dager.count) dager" : ""), systemImage: "list.number")
            }
            .font(.callout).foregroundStyle(.secondary)
        }
    }
}

struct Merke: View {
    let tekst: String
    let farge: Color
    var body: some View {
        Text(tekst).font(.caption.bold()).foregroundStyle(farge)
            .padding(.horizontal, 10).padding(.vertical, 3)
            .background(farge.opacity(0.18), in: .capsule)
    }
}

/// Notater og dokumenter til møtet (samme som i den klassiske visningen)
struct DesignNotaterOgDokumenter: View {
    @Environment(Store.self) private var store
    let moteId: String
    @State private var notater = ""
    @State private var lagre: Task<Void, Never>?
    var body: some View {
        let dok = store.dokumenter[moteId] ?? []
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Mine notater").font(.headline)
                TextField("Notater til møtet …", text: $notater, axis: .vertical)
                    .lineLimit(4...14).textFieldStyle(.plain)
                    .padding(12).background(DesignFarge.flate, in: .rect(cornerRadius: 12))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .leading, spacing: 8) {
                Text("Dokumenter · \(dok.count)").font(.headline)
                ForEach(dok.prefix(6)) { DokumentRad(dok: $0) }
                if dok.isEmpty { Text("Ingen dokumenter ennå.").foregroundStyle(.secondary) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear { notater = store.mote(moteId)?.mine_notater ?? "" }
        .onChange(of: notater) { _, ny in
            lagre?.cancel()
            lagre = Task {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, ny != store.mote(moteId)?.mine_notater else { return }
                store.oppdaterMote(moteId, ["mine_notater": ny])
            }
        }
    }
}

/// Felles ramme: henter møtet, åpner saker og opptak i ark (som den klassiske visningen på Mac)
struct DesignRamme<Innhold: View>: View {
    @Environment(Store.self) private var store
    let moteId: String
    @ViewBuilder let innhold: (DesignData, _ aapneSak: @escaping (String) -> Void, _ aapneOpptak: @escaping (OpptakLenke) -> Void) -> Innhold
    @State private var macSak: String?
    @State private var macOpptak: OpptakLenke?
    @State private var visKI = false
    @State private var visProgram = false

    var body: some View {
        Group {
            if let m = store.mote(moteId) {
                TimelineView(.periodic(from: .now, by: 60)) { t in
                    innhold(DesignData(mote: m, saker: store.saker[moteId] ?? [], naa: t.date), { macSak = $0 }, { macOpptak = $0 })
                }
            } else {
                ContentUnavailableView("Fant ikke møtet", systemImage: "questionmark.folder")
            }
        }
        .task(id: moteId) { await store.lastMote(moteId) }
        .toolbar {
            ToolbarItemGroup {
                SakVisningMeny(moteId: moteId)
                Button("Endre program og saker", systemImage: "clock.arrow.2.circlepath") { visProgram = true }
                Button("Spør om møtet", systemImage: "sparkles") { visKI = true }
            }
        }
        .sheet(item: $macOpptak) { l in
            NavigationStack { OpptakView(moteId: l.moteId, opptakId: l.opptakId, sakId: l.sakId) }
                .frame(minWidth: 560, minHeight: 620)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Lukk") { macOpptak = nil } } }
        }
        .sheet(item: Binding(get: { macSak.map { SakLenke(id: $0) } }, set: { macSak = $0?.id })) { l in
            NavigationStack { SakView(sakId: l.id) }
                .frame(minWidth: 560, minHeight: 620)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Lukk") { macSak = nil } } }
        }
        .sheet(isPresented: $visProgram) {
            NavigationStack { ProgramRedigering(moteId: moteId) }.environment(store)
        }
        .sheet(isPresented: $visKI) {
            KIArk(moteId: moteId, sakId: nil, tittel: store.mote(moteId)?.tittel ?? "Spør om møtet", forslag: [
                "Hva er de viktigste sakene?", "Hva har vi vedtatt tidligere om dette?", "Hva bør jeg forberede meg på?",
            ], startSporsmal: nil).environment(store)
        }
    }
}

// MARK: - A · Tidslinje

struct TidslinjeDesign: View {
    let moteId: String
    var body: some View {
        DesignRamme(moteId: moteId) { d, aapneSak, aapneOpptak in
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    HStack(alignment: .bottom, spacing: 24) {
                        DesignHelt(d: d)
                        Spacer(minLength: 0)
                        DesignOpptaksknapp(moteId: moteId, stor: true, aapne: aapneOpptak)
                    }
                    Faktakort(d: d)
                    if d.dager.isEmpty {
                        VStack(spacing: 8) { ForEach(d.saker) { s in SakKort(sak: s, d: d, taOpp: aapneOpptak) { aapneSak(s.id) } } }
                    } else {
                        ForEach(d.dager) { dag in
                            VStack(alignment: .leading, spacing: 10) {
                                Text(dag.tittel.capitalized(with: Locale(identifier: "nb_NO"))).font(.title2.bold())
                                ForEach(dag.punkter) { l in tidslinjeRad(l, d: d, aapneSak: aapneSak, aapneOpptak: aapneOpptak) }
                            }
                        }
                    }
                    OpptakListe(d: d, aapne: aapneOpptak)
                    DesignNotaterOgDokumenter(moteId: moteId)
                }
                .padding(.horizontal, 36).padding(.vertical, 28)
                .frame(maxWidth: 1100, alignment: .leading)
            }
        }
    }

    @ViewBuilder private func tidslinjeRad(_ l: Programdag.Linje, d: DesignData, aapneSak: @escaping (String) -> Void, aapneOpptak: @escaping (OpptakLenke) -> Void) -> some View {
        let saker = d.saker(i: l)
        HStack(alignment: .top, spacing: 14) {
            Text(l.klokke).font(.title3.monospacedDigit().bold())
                .foregroundStyle(l.naa ? AnyShapeStyle(.red) : (l.punkt.erSak ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary)))
                .frame(width: 64, alignment: .leading).padding(.top, l.punkt.erSak ? 12 : 2)
            Circle().fill(l.naa ? Color.red : Color.secondary.opacity(0.4)).frame(width: l.naa ? 12 : 8, height: l.naa ? 12 : 8)
                .padding(.top, l.punkt.erSak ? 18 : 6)
            if l.punkt.erSak && !saker.isEmpty {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: min(2, saker.count)), spacing: 8) {
                    ForEach(saker) { s in SakKort(sak: s, d: d, tekst: saker.count == 1 && l.punkt.tekst != s.tittel ? l.punkt.tekst : nil, naa: l.naa, taOpp: aapneOpptak) { aapneSak(s.id) } }
                }
            } else {
                Label(l.punkt.tekst, systemImage: l.punkt.symbol).font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 2)
                    .overlay(alignment: .top) { Divider() }
            }
        }
    }
}

/// Tre korte faktakort i stedet for én tekstbolk
struct Faktakort: View {
    let d: DesignData
    var body: some View {
        let sammendrag = d.mote.sammendrag?.components(separatedBy: ". ").first.map { $0.hasSuffix(".") ? $0 : $0 + "." }
        let fraOpptak = d.opptak.first?.summary?.keyPoints?.first ?? d.opptak.first?.summary?.kortSammendrag ?? d.saker.compactMap(\.utfall).first
        HStack(alignment: .top, spacing: 12) {
            kort("HOVEDSAKEN", sammendrag ?? d.saker.first(where: { $0.type == "diskusjon" })?.tittel ?? "–", .indigo)
            kort("DU MÅ TA STILLING", d.taStilling.isEmpty ? "Ingen saker venter på standpunkt" : d.taStilling.prefix(3).map(\.tittel).joined(separator: " · "), .orange)
            kort("FRA OPPTAK OG REFERAT", fraOpptak ?? "Ingen opptak ennå", .green)
        }
    }
    private func kort(_ tittel: String, _ tekst: String, _ farge: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(tittel).font(.caption.bold()).foregroundStyle(farge)
            Text(tekst).font(.callout.weight(.semibold)).lineLimit(4).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .padding(14)
        .background(DesignFarge.flate, in: .rect(cornerRadius: 14))
    }
}

/// En sak som kort med stort nummer
struct SakKort: View {
    let sak: Sak
    let d: DesignData
    var tekst: String? = nil
    var naa = false
    var taOpp: ((OpptakLenke) -> Void)? = nil
    let aapne: () -> Void
    var body: some View {
        let farge = DesignFarge.sak(sak)
        let opp = OpptakStore.shared.opptak(forSak: sak)
        Button(action: aapne) {
            HStack(alignment: .top, spacing: 12) {
                Text(sak.nr ?? "•").storSkrift(28, .heavy).foregroundStyle(farge).frame(minWidth: 30, alignment: .leading)
                VStack(alignment: .leading, spacing: 3) {
                    Text(sak.tittel).font(.headline).multilineTextAlignment(.leading)
                    if let tekst { Text(tekst).font(.subheadline).foregroundStyle(.secondary).lineLimit(2) }
                    else if let u = sak.utfall ?? sak.sammendrag { Text(u).font(.subheadline).foregroundStyle(.secondary).lineLimit(2) }
                    HStack(spacing: 10) {
                        if !opp.isEmpty { Label(opp.contains { $0.summary != nil } ? "Referat" : "Opptak", systemImage: "waveform").foregroundStyle(.red) }
                        if sak.vedtatt { Label("Vedtatt", systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
                        else if sak.skalVedtas && sak.mitt_standpunkt == nil { Text("Ta stilling ›").foregroundStyle(.orange).bold() }
                        if sak.fra_sak != nil { Label("Utsatt fra før", systemImage: "arrow.turn.down.right").foregroundStyle(.secondary) }
                    }
                    .font(.caption)
                }
                Spacer(minLength: 0)
                if naa { Text("NÅ").font(.caption2.bold()).foregroundStyle(.white).padding(.horizontal, 8).padding(.vertical, 3).background(.red, in: .capsule) }
            }
            .padding(14)
            .padding(.bottom, taOpp == nil ? 0 : 18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(naa ? AnyShapeStyle(Color.indigo.opacity(0.2)) : AnyShapeStyle(DesignFarge.flate), in: .rect(cornerRadius: 14))
            .overlay { if naa { RoundedRectangle(cornerRadius: 14).strokeBorder(Color.indigo, lineWidth: 1.5) } }
            .contentShape(.rect(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Sak \(sak.nr ?? ""): \(sak.tittel)")
        .overlay(alignment: .bottomTrailing) {
            if let taOpp { SakOpptaksknapp(sak: sak, aapne: taOpp).padding(10) }
        }
    }
}

/// Opptakene for hele møtet
struct OpptakListe: View {
    let d: DesignData
    let aapne: (OpptakLenke) -> Void
    var body: some View {
        if !d.opptak.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Opptak og referat").font(.headline)
                ForEach(d.opptak) { o in
                    Button { aapne(OpptakLenke(moteId: d.mote.id, opptakId: o.id, sakId: nil)) } label: {
                        OpptakRad(opptak: o).frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12).background(DesignFarge.flate, in: .rect(cornerRadius: 12))
                            .contentShape(.rect(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

// MARK: - B · Kalenderdag med inspektør

struct KalenderDesign: View {
    let moteId: String
    @State private var valgt: String?
    private let timeHoyde: CGFloat = 64

    var body: some View {
        DesignRamme(moteId: moteId) { d, aapneSak, aapneOpptak in
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .center, spacing: 16) {
                        DesignHelt(d: d, storrelse: 32)
                        Spacer(minLength: 0)
                        DesignOpptaksknapp(moteId: moteId, aapne: aapneOpptak)
                    }
                    .padding(.horizontal, 28).padding(.top, 20).padding(.bottom, 14)
                    Divider()
                    if d.dager.isEmpty {
                        ScrollView {
                            VStack(spacing: 8) { ForEach(d.saker) { s in SakKort(sak: s, d: d, taOpp: aapneOpptak) { valgt = s.id } } }.padding(24)
                        }
                    } else {
                        ScrollView([.vertical]) { kalender(d, aapneOpptak: aapneOpptak) .padding(.horizontal, 16).padding(.vertical, 12) }
                    }
                }
                .frame(maxWidth: .infinity)
                Divider()
                Inspektor(d: d, sak: d.saker.first { $0.id == (valgt ?? d.naaSak?.id ?? d.saker.first?.id) }, aapneSak: aapneSak, aapneOpptak: aapneOpptak)
                    .frame(width: 380)
            }
        }
    }

    @ViewBuilder private func kalender(_ d: DesignData, aapneOpptak: @escaping (OpptakLenke) -> Void) -> some View {
        let kal = Calendar.current
        let fra = d.dager.flatMap(\.punkter).map { kal.component(.hour, from: $0.tid) }.min() ?? 9
        let til = max(fra + 1, min(24, (d.dager.flatMap { dag in dag.punkter.map { d.slutt(for: $0, i: dag) } }.map { kal.component(.hour, from: $0) + 1 }.max() ?? 18)))
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .trailing, spacing: 0) {
                Color.clear.frame(height: 24)
                ForEach(fra..<til, id: \.self) { t in
                    Text(String(format: "%02d", t)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        .frame(height: timeHoyde, alignment: .top)
                }
            }
            .frame(width: 28)
            ForEach(d.dager) { dag in
                VStack(alignment: .leading, spacing: 0) {
                    Text("Dag \(dag.nr) · " + dag.dato.formatted(.dateTime.weekday(.abbreviated).day()))
                        .font(.subheadline.bold()).foregroundStyle(kal.isDateInToday(dag.dato) ? .red : .primary)
                        .frame(height: 24, alignment: .top)
                    ZStack(alignment: .topLeading) {
                        VStack(spacing: 0) { ForEach(fra..<til, id: \.self) { _ in Divider().frame(height: timeHoyde, alignment: .top) } }
                        ForEach(dag.punkter) { l in blokk(l, dag: dag, d: d, fra: fra, aapneOpptak: aapneOpptak) }
                        if kal.isDateInToday(dag.dato) {
                            let naaY = y(for: Date(), fra: fra)
                            if naaY > 0 && naaY < CGFloat(til - fra) * timeHoyde {
                                Rectangle().fill(.red).frame(height: 2).offset(y: naaY)
                            }
                        }
                    }
                    .frame(height: CGFloat(til - fra) * timeHoyde, alignment: .top)
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func y(for t: Date, fra: Int) -> CGFloat {
        let k = Calendar.current.dateComponents([.hour, .minute], from: t)
        return (CGFloat((k.hour ?? 0) - fra) + CGFloat(k.minute ?? 0) / 60) * timeHoyde
    }

    @ViewBuilder private func blokk(_ l: Programdag.Linje, dag: Programdag, d: DesignData, fra: Int, aapneOpptak: @escaping (OpptakLenke) -> Void) -> some View {
        let start = y(for: l.tid, fra: fra)
        let h = max(16, y(for: d.slutt(for: l, i: dag), fra: fra) - start - 2)
        let saker = d.saker(i: l)
        let farge = saker.first.map(DesignFarge.sak) ?? .gray
        let erValgt = saker.contains { $0.id == (valgt ?? d.naaSak?.id) }
        Group {
            if l.punkt.erSak && !saker.isEmpty {
                Button { valgt = saker.first?.id } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(saker.compactMap(\.nr).joined(separator: " · ") + "  " + (saker.count == 1 ? saker[0].tittel : l.punkt.tekst))
                            .font(.caption.bold()).lineLimit(h > 40 ? 2 : 1)
                        if h > 44 { Text(l.klokke + (l.naa ? " · nå" : "")).font(.caption2).opacity(0.8) }
                    }
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .background(farge.opacity(erValgt ? 0.75 : 0.3), in: .rect(cornerRadius: 8))
                    .overlay { if l.naa { RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.8), lineWidth: 1.5) } }
                    .contentShape(.rect(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .contextMenu {
                    ForEach(saker) { s in
                        Button("Ta opp sak \(s.nr ?? "")", systemImage: "mic.fill") {
                            let o = OpptakStore.shared
                            if o.erAktivt(forMote: s.mote_id) { o.viErHer(s) } else { aapneOpptak(OpptakLenke(moteId: s.mote_id, opptakId: nil, sakId: s.id)) }
                        }
                    }
                }
            } else {
                Label(l.punkt.tekst, systemImage: l.punkt.symbol).font(.caption2).foregroundStyle(.secondary)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .background(DesignFarge.flate, in: .rect(cornerRadius: 6))
            }
        }
        .frame(height: h)
        .offset(y: start)
        .padding(.horizontal, 3)
    }
}

/// Inspektøren til høyre: saken du har valgt
struct Inspektor: View {
    @Environment(Store.self) private var store
    let d: DesignData
    let sak: Sak?
    let aapneSak: (String) -> Void
    let aapneOpptak: (OpptakLenke) -> Void
    @State private var notat = ""
    @State private var lagre: Task<Void, Never>?

    var body: some View {
        ScrollView {
            if let sak {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(alignment: .top, spacing: 14) {
                        Text(sak.nr ?? "•").storSkrift(52, .heavy).foregroundStyle(DesignFarge.sak(sak))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(sak.type.capitalized).font(.caption).foregroundStyle(.secondary)
                            Text(sak.tittel).font(.title3.bold())
                        }
                    }
                    ForEach(OpptakStore.shared.opptak(forSak: sak)) { o in
                        Button { aapneOpptak(OpptakLenke(moteId: sak.mote_id, opptakId: o.id, sakId: sak.id)) } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "waveform").font(.title2).foregroundStyle(.red)
                                VStack(alignment: .leading) {
                                    Text("Opptak · \(Opptak.tid(o.dur))").font(.headline)
                                    Text(o.summary != nil ? "Referat klart" : "Uten referat").font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text("Åpne").foregroundStyle(.tint)
                            }
                            .padding(12).background(DesignFarge.flate, in: .rect(cornerRadius: 12)).contentShape(.rect(cornerRadius: 12))
                        }
                        .buttonStyle(.plain)
                    }
                    if let t = sak.vedtak { blokk("VEDTAK", t, .green) }
                    if let t = sak.utfall { blokk("FRA REFERATET", t, .indigo) }
                    else if let t = sak.sammendrag { blokk("KORT FORTALT", t, .indigo) }
                    if let t = sak.forslag { blokk("FORSLAG TIL VEDTAK", t, .orange) }
                    if sak.skalVedtas {
                        Picker("Mitt standpunkt", selection: Binding(
                            get: { sak.mitt_standpunkt.flatMap(Standpunkt.init(rawValue:)) },
                            set: { store.settStandpunkt(sak, $0) })) {
                            Text("Ikke valgt").tag(Standpunkt?.none)
                            ForEach(Standpunkt.allCases) { s in Label(s.navn, systemImage: s.symbol).tag(Optional(s)) }
                        }
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("MINE NOTATER").font(.caption.bold()).foregroundStyle(.secondary)
                        TextField("Notater til saken …", text: $notat, axis: .vertical).lineLimit(3...10).textFieldStyle(.plain)
                            .padding(10).background(DesignFarge.flate, in: .rect(cornerRadius: 10))
                    }
                    HStack {
                        Button("Åpne hele saken", systemImage: "arrow.up.forward.square") { aapneSak(sak.id) }
                        Spacer()
                        SakOpptaksknapp(sak: sak, aapne: aapneOpptak).controlSize(.large)
                    }
                }
                .padding(22)
                .onAppear { notat = sak.mine_notater }
                .onChange(of: sak.id) { _, _ in notat = sak.mine_notater }
                .onChange(of: notat) { _, ny in
                    lagre?.cancel()
                    lagre = Task {
                        try? await Task.sleep(for: .seconds(1))
                        guard !Task.isCancelled, ny != sak.mine_notater else { return }
                        store.oppdaterSak(sak, ["mine_notater": ny])
                    }
                }
            } else {
                ContentUnavailableView("Velg en sak", systemImage: "hand.tap")
            }
        }
        .background(.background.secondary)
    }

    private func blokk(_ tittel: String, _ tekst: String, _ farge: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(tittel).font(.caption.bold()).foregroundStyle(farge)
            Text(tekst).font(.callout).textSelection(.enabled)
        }
    }
}

// MARK: - C · Nå-fokus og sakskort

struct FokusDesign: View {
    let moteId: String
    var body: some View {
        DesignRamme(moteId: moteId) { d, aapneSak, aapneOpptak in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(alignment: .top, spacing: 18) {
                        NaaKort(d: d, aapneSak: aapneSak)
                        Opptakssenter(d: d, aapneOpptak: aapneOpptak).frame(width: 380)
                    }
                    if !d.dager.isEmpty { Framdrift(d: d, aapneSak: aapneSak) }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 12)], spacing: 12) {
                        ForEach(d.saker) { s in FokusKort(sak: s, d: d, taOpp: aapneOpptak) { aapneSak(s.id) } }
                    }
                    OpptakListe(d: d, aapne: aapneOpptak)
                    DesignNotaterOgDokumenter(moteId: moteId)
                }
                .padding(.horizontal, 32).padding(.vertical, 24)
            }
        }
    }
}

struct NaaKort: View {
    let d: DesignData
    let aapneSak: (String) -> Void
    var body: some View {
        let sak = d.naaSak
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Circle().fill(DesignFarge.organ(d.mote.organ)).frame(width: 8, height: 8)
                Text(d.mote.tittel).bold()
                if let l = d.naaLinje, let dag = d.dager.first(where: { $0.punkter.contains(l) }) {
                    Text("· Dag \(dag.nr) av \(d.dager.count)").foregroundStyle(.secondary)
                }
            }
            .font(.callout)
            if let sak, let l = d.naaLinje {
                Button { aapneSak(sak.id) } label: {
                    HStack(alignment: .bottom, spacing: 18) {
                        Text(sak.nr ?? "•").storSkrift(110, .heavy).foregroundStyle(.indigo).minimumScaleFactor(0.5)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("NÅ · \(l.klokke)").font(.callout.bold()).foregroundStyle(.indigo)
                            Text(l.punkt.tekst == "" ? sak.tittel : l.punkt.tekst).storSkrift(30, .heavy).lineLimit(3)
                            if l.punkt.tekst != sak.tittel { Text(sak.tittel).foregroundStyle(.secondary) }
                        }
                        .padding(.bottom, 10)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            } else if let l = d.naaLinje {
                Label(l.punkt.tekst, systemImage: l.punkt.symbol).storSkrift(30, .heavy)
            } else {
                DesignHelt(d: d, storrelse: 36)
            }
            HStack(spacing: 8) {
                ForEach(d.nesteLinjer) { n in
                    let ss = d.saker(i: n)
                    Text("\(n.klokke) · " + (ss.isEmpty ? n.punkt.tekst : ss.map { ($0.nr.map { $0 + " " } ?? "") + $0.tittel }.joined(separator: " · ")))
                        .font(.callout).lineLimit(1)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(ss.contains { $0.skalVedtas && $0.mitt_standpunkt == nil } ? AnyShapeStyle(Color.orange.opacity(0.22)) : AnyShapeStyle(DesignFarge.flate), in: .capsule)
                }
            }
        }
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.indigo.opacity(0.14), in: .rect(cornerRadius: 22))
    }
}

struct Opptakssenter: View {
    let d: DesignData
    let aapneOpptak: (OpptakLenke) -> Void
    private var o: OpptakStore { OpptakStore.shared }
    var body: some View {
        let aktiv = o.erAktivt(forMote: d.mote.id)
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 16) {
                Button {
                    aapneOpptak(OpptakLenke(moteId: d.mote.id, opptakId: aktiv ? o.aktivt?.id : nil, sakId: aktiv ? o.aktivt?.sak_id : d.naaSak?.id))
                } label: {
                    Image(systemName: aktiv ? "waveform" : "mic.fill")
                        .storSkrift(30, .bold).foregroundStyle(.white)
                        .symbolEffect(.variableColor.iterative, isActive: aktiv)
                        .frame(width: 84, height: 84)
                        .background(Color.red.gradient, in: .circle)
                        .overlay(Circle().stroke(Color.red.opacity(0.25), lineWidth: 8).padding(-6))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(aktiv ? "Åpne opptaket" : "Start opptak")
                VStack(alignment: .leading, spacing: 2) {
                    Text(aktiv ? "Tar opp · \(Opptak.tid(o.sekunder))" : (d.naaSak.map { "Ta opp sak \($0.nr ?? "")" } ?? "Ta opp møtet"))
                        .font(.title3.bold()).monospacedDigit()
                    Text(aktiv ? "Trykk for å se teksten og referatet" : "Referatet skrives mens du lytter").font(.callout).foregroundStyle(.secondary)
                }
            }
            if aktiv, let s = d.naaSak {
                Button("Vi er her: sak \(s.nr ?? "")", systemImage: "mappin.and.ellipse") { o.viErHer(s) }
            }
            Label("\(d.opptak.count) opptak i dette møtet", systemImage: "waveform.circle").font(.callout).foregroundStyle(.secondary)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.red.opacity(aktiv ? 0.2 : 0.1), in: .rect(cornerRadius: 22))
    }
}

/// Programmet som én framdriftslinje over alle dagene
struct Framdrift: View {
    let d: DesignData
    let aapneSak: (String) -> Void
    var body: some View {
        let biter: [(Programdag.Linje, Double)] = d.dager.flatMap { dag in dag.punkter.map { ($0, max(10, d.slutt(for: $0, i: dag).timeIntervalSince($0.tid) / 60)) } }
        let total = biter.map(\.1).reduce(0, +)
        GeometryReader { geo in
            HStack(spacing: 3) {
                ForEach(biter, id: \.0.id) { l, minutter in
                    let ss = d.saker(i: l)
                    let ferdig = l.tid < Date() && !l.naa
                    Button { if let s = ss.first { aapneSak(s.id) } } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(l.klokke).font(.caption2.monospacedDigit())
                            Text(ss.isEmpty ? (l.punkt.erSak ? "•" : "") : ss.compactMap(\.nr).joined(separator: "·")).font(.caption.bold())
                        }
                        .padding(.horizontal, 5).padding(.vertical, 4)
                        .frame(width: max(18, (geo.size.width - CGFloat(biter.count) * 3) * CGFloat(minutter / total)), height: 44, alignment: .topLeading)
                        .background(l.naa ? AnyShapeStyle(Color.indigo) : (l.punkt.erSak ? AnyShapeStyle((ss.first.map(DesignFarge.sak) ?? .gray).opacity(ferdig ? 0.15 : 0.35)) : AnyShapeStyle(DesignFarge.flate)), in: .rect(cornerRadius: 6))
                        .foregroundStyle(ferdig ? .secondary : .primary)
                        .clipped()
                    }
                    .buttonStyle(.plain)
                    .disabled(ss.isEmpty)
                }
            }
        }
        .frame(height: 44)
    }
}

struct FokusKort: View {
    let sak: Sak
    let d: DesignData
    var taOpp: ((OpptakLenke) -> Void)? = nil
    let aapne: () -> Void
    var body: some View {
        let typeFarge = DesignFarge.sak(sak)
        let naa = d.naaSak?.id == sak.id
        let opp = OpptakStore.shared.opptak(forSak: sak)
        Button(action: aapne) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(sak.nr ?? "•").storSkrift(30, .heavy).foregroundStyle(typeFarge)
                    Spacer()
                    if naa { Text("● nå").font(.caption.bold()).foregroundStyle(.red) }
                    else if sak.vedtatt { Text("✓ vedtatt").font(.caption).foregroundStyle(.green) }
                    else if opp.contains(where: { $0.summary != nil }) { Text("✓ referat").font(.caption).foregroundStyle(.green) }
                    else if sak.skalVedtas && sak.mitt_standpunkt == nil { Text("ta stilling").font(.caption.bold()).foregroundStyle(.orange) }
                }
                Text(sak.tittel).font(.headline).multilineTextAlignment(.leading).lineLimit(2)
                if let u = sak.utfall ?? sak.sammendrag { Text(u).font(.caption).foregroundStyle(.secondary).lineLimit(3) }
                if let s = sak.mitt_standpunkt.flatMap(Standpunkt.init(rawValue:)) { Label(s.navn, systemImage: s.symbol).font(.caption).foregroundStyle(farge(s)) }
            }
            .padding(14)
            .padding(.bottom, taOpp == nil ? 0 : 34)
            .frame(maxWidth: .infinity, minHeight: 120, alignment: .topLeading)
            .background(naa ? AnyShapeStyle(Color.indigo.opacity(0.22)) : (sak.skalVedtas && sak.mitt_standpunkt == nil && !sak.vedtatt ? AnyShapeStyle(Color.orange.opacity(0.12)) : AnyShapeStyle(DesignFarge.flate)), in: .rect(cornerRadius: 16))
            .overlay { if naa { RoundedRectangle(cornerRadius: 16).strokeBorder(Color.indigo, lineWidth: 2) } }
            .contentShape(.rect(cornerRadius: 16))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Sak \(sak.nr ?? ""): \(sak.tittel)")
        .overlay(alignment: .bottomLeading) {
            if let taOpp { SakOpptaksknapp(sak: sak, aapne: taOpp).padding(12) }
        }
    }
}
#endif
