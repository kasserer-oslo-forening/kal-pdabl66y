import SwiftUI

extension BudsjettKategori.Status {
    var farge: Color {
        switch self {
        case .negativ: return .red
        case .kreditt: return .orange
        case .underfinansiert: return .yellow
        case .ok: return .green
        case .null: return .secondary
        }
    }
}

struct BudsjettView: View {
    @EnvironmentObject var store: Store
    @State var valgt: BudsjettKategori?
    @State var visOmMetoden = false
    @State var visInnboks = false
    @State var fordelt = 0
    @Environment(\.horizontalSizeClass) private var bredde
    @AppStorage("sammenslatteGrupper") var sammenslattRa = "Kredittkortbetalinger"

    private var sammenslatte: Set<String> { Set(sammenslattRa.split(separator: "|").map(String.init)) }
    private func veksle(_ navn: String) {
        var s = sammenslatte
        if s.contains(navn) { s.remove(navn) } else { s.insert(navn) }
        sammenslattRa = s.sorted().joined(separator: "|")
    }

    /// Vanlige grupper først, kredittkortbetalingene nederst (som en egen, sammenslått del).
    private var grupper: [Gruppe] {
        let alle = (store.oversikt?.grupper ?? []).filter { !($0.kategorier ?? []).isEmpty }
        return alle.filter { $0.navn != "Kredittkortbetalinger" } + alle.filter { $0.navn == "Kredittkortbetalinger" }
    }
    private var tilGjennomgang: Int { store.oversikt?.ikke_godkjent ?? 0 }
    private var utlopt: Bool {
        (store.oversikt?.koblinger ?? []).contains { k in
            k.status == "utlopt" || (Fmt.datoFraTid(k.gyldig_til).map { $0.timeIntervalSinceNow < 7 * 86400 } ?? false)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if let t = store.frakoblet {
                    // Uten nett: tallene er fra telefonen (30.11.2026)
                    Section {
                        Label((t == .distantPast ? "Uten nett – viser det som er lagret på telefonen"
                              : "Uten nett – tallene er fra \(t.formatted(.relative(presentation: .named).locale(Locale(identifier: "nb_NO"))))")
                              + (store.ko.isEmpty ? "" : ". \(store.ko.count) endring(er) er regnet ut her og sendes når nettet er tilbake."),
                              systemImage: "wifi.slash")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                Section {
                    KlarTilFordeling(belop: store.oversikt?.klar_til_fordeling ?? 0, pengealder: store.oversikt?.pengealder)
                        .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 12))
                        .listRowSeparator(.hidden)
                    // Kolonnetitlene er første rad i lista, ikke en egen linje som tar plass (Tor 30.11.2026)
                    Kolonnetitler()
                        .listRowInsets(EdgeInsets())
                        .listRowSeparator(.hidden)
                }
                ForEach(grupper) { g in
                    let lukket = sammenslatte.contains(g.navn)
                    Section {
                        if !lukket {
                            ForEach(g.kategorier ?? []) { k in
                                Button { valgt = k } label: { RegnearkRad(kategori: k) }
                                    .buttonStyle(.plain)
                                    .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 12))
                                    .swipeActions(edge: .leading, allowsFullSwipe: true) {
                                        if let b = k.mal_behov, b > 0.5 {
                                            Button { Task { await store.fordel(k.id, k.fordelt + b); fordelt += 1 } } label: {
                                                Label("Fyll målet", systemImage: "target")
                                            }.tint(.green)
                                        } else if k.tilgjengelig < 0 {
                                            Button { Task { await store.fordel(k.id, k.fordelt - k.tilgjengelig); fordelt += 1 } } label: {
                                                Label("Dekk", systemImage: "bandage")
                                            }.tint(.orange)
                                        }
                                    }
                                    .contextMenu {
                                        if let b = k.mal_behov, b > 0.5 {
                                            Button { Task { await store.fordel(k.id, k.fordelt + b) } } label: {
                                                Label("Fyll målet (\(Fmt.belop(b)))", systemImage: "target")
                                            }
                                        }
                                        if k.tilgjengelig < 0 {
                                            Button { Task { await store.fordel(k.id, k.fordelt - k.tilgjengelig) } } label: {
                                                Label("Dekk overforbruket", systemImage: "bandage")
                                            }
                                        }
                                        Button { valgt = k } label: { Label("Åpne", systemImage: "square.and.pencil") }
                                    }
                            }
                        }
                    } header: {
                        GruppeRad(gruppe: g, lukket: lukket) { withAnimation(.snappy) { veksle(g.navn) } }
                    } footer: {
                        if g.navn == "Kredittkortbetalinger" && !lukket {
                            Text("Når du handler med kort fra en kategori som har penger, flyttes beløpet hit, så det ligger klart når kortregningen kommer.")
                        }
                    }
                }
                if grupper.isEmpty && !store.laster {
                    ContentUnavailableView("Ingen kategorier", systemImage: "square.grid.2x2",
                                           description: Text("Legg til kategorier under Kontoer → Innstillinger."))
                }
            }
            .listStyle(.plain)
            .environment(\.defaultMinListRowHeight, 40)
            .navigationTitle(Fmt.manedNavn(store.maned))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // Innboksen med systemets merke (badge)
                ToolbarItem(placement: .topBarTrailing) {
                    Button { visInnboks = true } label: {
                        Image(systemName: utlopt ? "exclamationmark.triangle" : "tray")
                    }
                    .accessibilityLabel("Til gjennomgang, \(tilGjennomgang)")
                }
                .badge(tilGjennomgang)
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button(role: .destructive) { Task { await store.autoFordel("null") } } label: { Label("Nullstill fordelingen", systemImage: "arrow.counterclockwise") }
                        Divider()
                        Button { visOmMetoden = true } label: { Label("Slik virker budsjettet", systemImage: "questionmark.circle") }
                    } label: { Image(systemName: "ellipsis") }
                        .accessibilityLabel("Mer")
                }
                // «Fordel automatisk» uthevet nederst i søylen, der tommelen hviler (Tor 30.11.2026)
                ToolbarItemGroup(placement: .bottomBar) {
                    Spacer()
                    Menu {
                        Button { Task { await store.autoFordel("mal"); fordelt += 1 } } label: { Label("Fyll opp alle mål", systemImage: "target") }
                        Button { Task { await store.autoFordel("forrige"); fordelt += 1 } } label: { Label("Som forrige måned", systemImage: "arrow.uturn.backward") }
                        Button { Task { await store.autoFordel("brukt_forrige"); fordelt += 1 } } label: { Label("Det som ble brukt forrige måned", systemImage: "cart") }
                        Button { Task { await store.fordelSnitt12(); fordelt += 1 } } label: { Label("Snitt siste 12 måneder", systemImage: "chart.line.flattrend.xyaxis") }
                    } label: {
                        Image(systemName: "wand.and.stars")
                    }
                    .menuStyle(.button)
                    .buttonStyle(.glassProminent)
                    .accessibilityLabel("Fordel automatisk")
                }
            }
            // Måneden er tittelen; trykk på den for å bytte måned (Tor 30.11.2026)
            .toolbarTitleMenu {
                Button { store.byttManed(-1) } label: { Label("Forrige måned", systemImage: "chevron.left") }
                Button { store.byttManed(1) } label: { Label("Neste måned", systemImage: "chevron.right") }
                Button { store.gaTilDenneManed() } label: { Label("Denne måneden", systemImage: "calendar") }
            }
            .sensoryFeedback(.selection, trigger: store.maned)
            .refreshable { await store.synk() }
            // Ytre skjerm: kategorien i et ark. Indre skjerm (bred): i et panel til høyre, som i Apples apper (Tor 30.11.2026)
            .sheet(item: Binding(get: { bredde == .regular ? nil : valgt }, set: { valgt = $0 })) { k in
                KategoriDetalj(kategoriId: k.id)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
            .inspector(isPresented: Binding(get: { bredde == .regular && valgt != nil }, set: { if !$0 { valgt = nil } })) {
                if let k = valgt {
                    KategoriDetalj(kategoriId: k.id)
                        .id(k.id)
                        .inspectorColumnWidth(min: 300, ideal: 340, max: 420)
                }
            }
            .sheet(isPresented: $visOmMetoden) { OmMetoden() }
            .sheet(isPresented: $visInnboks, onDismiss: { Task { await store.last() } }) {
                NavigationStack {
                    InnboksView()
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Ferdig") { visInnboks = false } } }
                }
            }
            .sensoryFeedback(.success, trigger: fordelt)
            .overlay { if store.laster && store.oversikt == nil { ProgressView() } }
        }
    }
}

/// Kolonnetitlene ligger fast øverst, som i et regneark.
struct Kolonnetitler: View {
    var body: some View {
        HStack(spacing: 0) {
            Text("KATEGORI").frame(maxWidth: .infinity, alignment: .leading)
            Text("FORDELT").frame(width: Kolonne.bredde, alignment: .trailing)
            Text("BRUKT").frame(width: Kolonne.bredde, alignment: .trailing)
            Text("TILGJENGELIG").frame(width: Kolonne.tilgjengelig, alignment: .trailing)
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .overlay(alignment: .bottom) { Divider() }
        .accessibilityHidden(true)
    }
}

enum Kolonne {
    static let bredde: CGFloat = 62
    static let tilgjengelig: CGFloat = 92
}

/// Grupperaden: fet, med summer i hver kolonne. Trykk for å slå sammen eller åpne.
struct GruppeRad: View {
    let gruppe: Gruppe
    let lukket: Bool
    let veksle: () -> Void
    private var kat: [BudsjettKategori] { gruppe.kategorier ?? [] }
    var body: some View {
        Button(action: veksle) {
            HStack(spacing: 0) {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.bold))
                        .rotationEffect(.degrees(lukket ? 0 : 90))
                        .foregroundStyle(.secondary)
                    Text(gruppe.navn == "Kredittkortbetalinger" ? "Kredittkort" : gruppe.navn)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(Fmt.kolonne(kat.reduce(0) { $0 + $1.fordelt })).frame(width: Kolonne.bredde, alignment: .trailing)
                Text(Fmt.kolonne(kat.reduce(0) { $0 + $1.aktivitet })).frame(width: Kolonne.bredde, alignment: .trailing)
                Text(Fmt.kolonne(kat.reduce(0) { $0 + $1.tilgjengelig })).frame(width: Kolonne.tilgjengelig, alignment: .trailing)
            }
            .font(.footnote.weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(.primary)
            .textCase(nil)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(gruppe.navn), \(lukket ? "lukket" : "åpen")")
    }
}

/// Én kategori som en rad i et regneark: navn, fordelt, brukt og tilgjengelig (farget som i YNAB).
struct RegnearkRad: View {
    let kategori: BudsjettKategori
    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Text(kategori.navn).font(.subheadline).lineLimit(1)
                if let f = kategori.malFremdrift {
                    ProgressView(value: f)
                        .tint(f >= 1 ? Color.green : Color.yellow)
                        .scaleEffect(x: 1, y: 0.6, anchor: .leading)
                        .frame(maxWidth: 120)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(Fmt.kolonne(kategori.fordelt))
                .frame(width: Kolonne.bredde, alignment: .trailing)
                .foregroundStyle(abs(kategori.fordelt) < 0.5 ? Color.secondary.opacity(0.6) : Color.primary)
            Text(Fmt.kolonne(kategori.aktivitet))
                .frame(width: Kolonne.bredde, alignment: .trailing)
                .foregroundStyle(abs(kategori.aktivitet) < 0.5 ? Color.secondary.opacity(0.6) : Color.secondary)
            HStack {
                Spacer(minLength: 0)
                Text(Fmt.kolonne(kategori.tilgjengelig))
                    .fontWeight(.semibold)
                    .foregroundStyle(kategori.status == .null ? Color.secondary : (kategori.status == .underfinansiert ? Color.primary : Color.white))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(kategori.status == .null ? Color.secondary.opacity(0.12) : kategori.status.farge.opacity(kategori.status == .underfinansiert ? 0.55 : 0.9),
                                in: Capsule())
            }
            .frame(width: Kolonne.tilgjengelig, alignment: .trailing)
        }
        .font(.subheadline)
        .monospacedDigit()
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

struct KlarTilFordeling: View {
    let belop: Double
    let pengealder: Int?
    // En rolig linje under tittelen, ikke et helfarget felt (Tor 30.11.2026)
    var body: some View {
        let farge: Color = belop < -0.5 ? .red : (belop > 0.5 ? .green : .secondary)
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Circle().fill(farge).frame(width: 8, height: 8).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
            Text(belop < -0.5 ? "Fordelt for mye" : "Klar til fordeling")
                .font(.subheadline.weight(.medium))
            Text(Fmt.belop(belop))
                .font(.headline)
                .monospacedDigit()
                .foregroundStyle(farge)
                .contentTransition(.numericText(value: belop))
            Spacer()
            if let a = pengealder {
                Text("Pengealder \(a) d").font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct OmMetoden: View {
    @Environment(\.dismiss) var dismiss
    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Budsjettet bygger på de fire reglene fra You Need A Budget. Du budsjetterer bare penger du faktisk har, og bestemmer hva hver krone skal brukes til før du bruker den.")
                }
                Section("1. Gi hver krone en jobb") {
                    Text("Når lønna kommer, havner den i «Klar til fordeling». Fordel alt ut på kategoriene til det står 0 kr igjen. Penger du ikke trenger nå, får jobben buffer eller sparing.")
                }
                Section("2. Planlegg for de sanne utgiftene") {
                    Text("Jul, ferie, tannlege og årsavgifter kommer ikke som overraskelser. Gi kategoriene et mål («spar 6 000 kr innen desember»), så viser appen hva du må sette av hver måned.")
                }
                Section("3. Tilpass deg når livet skjer") {
                    Text("Brukte du mer enn planlagt? Flytt penger fra en annen kategori. Det er ikke å feile, det er å budsjettere. Sveip på en rød kategori for å dekke den.")
                }
                Section("4. La pengene eldes") {
                    Text("Pengealderen viser hvor mange dager det går fra en krone kommer inn til den brukes. Målet er å leve på forrige måneds lønn, ca. 30 dager.")
                }
                Section("Kredittkort") {
                    Text("Når du handler med kort fra en kategori som har penger, flyttes beløpet automatisk til kortets betalingskategori. Da står pengene klare når fakturaen kommer. Handler du uten dekning, blir det oransje: det er ny gjeld.")
                }
            }
            .navigationTitle("Slik virker budsjettet")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Ferdig") { dismiss() } } }
        }
    }
}
