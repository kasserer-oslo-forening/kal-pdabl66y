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
    @State var fordelt = 0

    private var grupper: [Gruppe] { (store.oversikt?.grupper ?? []).filter { !($0.kategorier ?? []).isEmpty } }
    private var utlopte: [Kobling] {
        (store.oversikt?.koblinger ?? []).filter { k in
            k.status == "utlopt" || (Fmt.datoFraTid(k.gyldig_til).map { $0.timeIntervalSinceNow < 7 * 86400 } ?? false)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    KlarTilFordeling(belop: store.oversikt?.klar_til_fordeling ?? 0, pengealder: store.oversikt?.pengealder)
                }
                if let n = store.oversikt?.ikke_godkjent, n > 0 {
                    Section {
                        NavigationLink { InnboksView() } label: {
                            Label("\(n) \(n == 1 ? "transaksjon" : "transaksjoner") til gjennomgang", systemImage: "tray.full")
                        }
                    }
                }
                if !utlopte.isEmpty {
                    Section {
                        NavigationLink { InnstillingerView() } label: {
                            Label(utlopte.count == 1 ? "Bankkoblingen til \(utlopte[0].aspsp) må fornyes" : "\(utlopte.count) bankkoblinger må fornyes",
                                  systemImage: "exclamationmark.triangle")
                                .foregroundStyle(.orange)
                        }
                    }
                }
                ForEach(grupper) { g in
                    Section(g.navn) {
                        ForEach(g.kategorier ?? []) { k in
                            Button { valgt = k } label: { KategoriRad(kategori: k) }
                                .buttonStyle(.plain)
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
                }
                if grupper.isEmpty && !store.laster {
                    ContentUnavailableView("Ingen kategorier", systemImage: "square.grid.2x2",
                                           description: Text("Legg til kategorier under Kontoer → Innstillinger."))
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle(Fmt.manedNavn(store.maned))
            .toolbar {
                ToolbarItemGroup(placement: .topBarLeading) {
                    Button { Task { await store.byttManed(-1) } } label: { Image(systemName: "chevron.left") }
                        .accessibilityLabel("Forrige måned")
                    Button { Task { await store.byttManed(1) } } label: { Image(systemName: "chevron.right") }
                        .accessibilityLabel("Neste måned")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Section("Fordel automatisk") {
                            Button { Task { await store.autoFordel("mal"); fordelt += 1 } } label: { Label("Fyll opp alle mål", systemImage: "target") }
                            Button { Task { await store.autoFordel("forrige"); fordelt += 1 } } label: { Label("Som forrige måned", systemImage: "arrow.uturn.backward") }
                            Button { Task { await store.autoFordel("brukt_forrige"); fordelt += 1 } } label: { Label("Det som ble brukt forrige måned", systemImage: "cart") }
                        }
                        Button(role: .destructive) { Task { await store.autoFordel("null") } } label: { Label("Nullstill fordelingen", systemImage: "arrow.counterclockwise") }
                        Divider()
                        if !Calendar.current.isDate(store.maned, equalTo: Date(), toGranularity: .month) {
                            Button { store.maned = Date().forsteIManed; Task { await store.last() } } label: { Label("Gå til denne måneden", systemImage: "calendar") }
                        }
                        Button { visOmMetoden = true } label: { Label("Slik virker budsjettet", systemImage: "questionmark.circle") }
                    } label: { Image(systemName: "wand.and.stars") }
                        .accessibilityLabel("Fordel")
                }
            }
            .refreshable { await store.synk() }
            .sheet(item: $valgt) { k in
                KategoriDetalj(kategoriId: k.id)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
            .sheet(isPresented: $visOmMetoden) { OmMetoden() }
            .sensoryFeedback(.success, trigger: fordelt)
            .overlay { if store.laster && store.oversikt == nil { ProgressView() } }
        }
    }
}

struct KlarTilFordeling: View {
    let belop: Double
    let pengealder: Int?
    var body: some View {
        VStack(spacing: 6) {
            Text(Fmt.belop(belop))
                .font(.system(.largeTitle, design: .rounded).weight(.bold))
                .monospacedDigit()
                .foregroundStyle(belop < -0.5 ? Color.red : (belop > 0.5 ? Color.green : Color.primary))
                .contentTransition(.numericText(value: belop))
            Text(belop < -0.5 ? "Du har fordelt mer enn du har" : "Klar til fordeling")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
            if belop > 0.5 {
                Text("Gi hver krone en jobb")
                    .font(.footnote).foregroundStyle(.tertiary)
            } else if belop < -0.5 {
                Text("Flytt penger tilbake fra en kategori")
                    .font(.footnote).foregroundStyle(.tertiary)
            }
            if let a = pengealder {
                Label("Pengealder: \(a) dager", systemImage: "hourglass")
                    .font(.footnote).foregroundStyle(.secondary).padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }
}

struct KategoriRad: View {
    let kategori: BudsjettKategori
    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(kategori.navn).foregroundStyle(.primary)
                if let f = kategori.malFremdrift {
                    ProgressView(value: f)
                        .tint(f >= 1 ? Color.green : Color.yellow)
                        .frame(maxWidth: 160)
                }
                if let b = kategori.mal_behov, b > 0.5 {
                    Text("Trenger \(Fmt.belop(b)) til")
                        .font(.caption).foregroundStyle(.secondary)
                } else if kategori.status == .kreditt {
                    Text("Brukt på kort uten dekning")
                        .font(.caption).foregroundStyle(.orange)
                }
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                Text(Fmt.belop(kategori.tilgjengelig))
                    .font(.body.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(kategori.status == .null ? Color.secondary : kategori.status.farge)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(kategori.status.farge.opacity(kategori.status == .null ? 0.1 : 0.16), in: Capsule())
                if abs(kategori.fordelt) > 0.5 {
                    Text("Fordelt \(Fmt.belop(kategori.fordelt))")
                        .font(.caption2).foregroundStyle(.tertiary).monospacedDigit()
                }
            }
        }
        .contentShape(Rectangle())
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Tilgjengelig")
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
