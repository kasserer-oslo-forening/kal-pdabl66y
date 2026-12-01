import SwiftUI
import EventKit

struct HjemView: View {
    @EnvironmentObject var store: Store
    @Environment(\.horizontalSizeClass) var bredde
    @State private var visTegn = false
    @State private var visInnst = false

    var body: some View {
        NavigationStack {
            Group {
                if bredde == .regular {
                    // iPad på veggen: store fliser som leses med et blikk (Tor 30.11.2026, se hjem-ios/DESIGN.md)
                    VeggView()
                } else {
                    List {
                        FrakobletSeksjon()
                        VaerSeksjon()
                        HuskSeksjon()
                        BeskjedSeksjon()
                        ListeSeksjon()
                    }
                    .listStyle(.insetGrouped)
                }
            }
            .refreshable { await store.last() }
            .navigationTitle(bredde == .regular ? "" : Dato.overskrift())
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { visInnst = true } label: { Label("Innstillinger", systemImage: "gearshape") }
                }
                // «Ny beskjed» uthevet nederst i søylen, der tommelen hviler (Tor 30.11.2026, se DESIGN.md)
                ToolbarItemGroup(placement: .bottomBar) {
                    Spacer()
                    Button { visTegn = true } label: { Label("Ny beskjed", systemImage: "pencil.and.scribble") }
                        .buttonStyle(.glassProminent)
                }
            }
            .overlay(alignment: .bottom) {
                if let r = store.angreRad {
                    HStack(spacing: 12) {
                        Text("«\(r.tekst)» er slettet").font(.subheadline).lineLimit(1)
                        Button("Angre") { store.angreSletting() }.font(.subheadline.bold()).frame(minHeight: 44)
                    }
                    .padding(.horizontal, 18)
                    .glassEffect(.regular.interactive(), in: .capsule)
                    .padding(.bottom, 8)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .sheet(isPresented: $visTegn) { TegneView().environmentObject(store) }
            .sheet(isPresented: $visInnst) { InnstillingerView().environmentObject(store) }
        }
    }
}

// MARK: - Uten nett

/// Vises øverst når siste henting feilet: hvor gamle dataene er, og om noe venter på å bli sendt.
struct FrakobletSeksjon: View {
    @EnvironmentObject var store: Store

    var body: some View {
        if let grunn = store.frakoblet {
            Section {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(grunn).font(.headline)
                        Group {
                            if let t = store.oppdatert {
                                Text("Viser det som var oppdatert \(t.formatted(.relative(presentation: .named).locale(Dato.norsk))).")
                            } else {
                                Text("Har ikke hentet noe ennå.")
                            }
                            if !store.ventende.isEmpty {
                                Text(store.ventende.count == 1 ? "1 endring sendes når nettet er tilbake." : "\(store.ventende.count) endringer sendes når nettet er tilbake.")
                            }
                        }
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "wifi.slash").foregroundStyle(.orange)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

// MARK: - Klokke (iPad)

struct KlokkeSeksjon: View {
    var stor: Bool
    var body: some View {
        Section {
            TimelineView(.everyMinute) { ctx in
                VStack(alignment: .leading, spacing: 2) {
                    Text(ctx.date, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute().locale(Dato.norsk))
                        .font(.system(size: stor ? 64 : 34, weight: .bold))
                        .monospacedDigit()
                    Text(Dato.overskrift(ctx.date))
                        .font(stor ? .title3 : .body)
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
        }
    }
}

// MARK: - Vær

struct VaerSeksjon: View {
    @EnvironmentObject var store: Store

    var body: some View {
        Section("Været") {
            if store.sted == nil {
                Text("Velg hvor været skal vises fra.").foregroundStyle(.secondary)
                Button("Bruk posisjonen til denne enheten") { Task { await store.settPosisjon() } }
            } else if let v = store.vaer, let naa = naaTime(v) {
                let idag = resten(v)
                HStack(spacing: 14) {
                    Image(systemName: VaerTjeneste.sfSymbol(naa.symbol))
                        .symbolRenderingMode(.multicolor)
                        .font(.system(size: 48))
                        .frame(width: 64)
                    Text("\(Int(naa.temp.rounded()))°")
                        .font(.system(size: 48, weight: .light))
                        .monospacedDigit()
                    VStack(alignment: .leading, spacing: 2) {
                        Text(VaerTjeneste.navn(naa.symbol))
                        Text(oppsummering(idag)).font(.subheadline).foregroundStyle(.secondary)
                        Text("Vind \(Int(naa.vind.rounded())) m/s").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
                .accessibilityElement(children: .combine)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 0) {
                        ForEach(Array(timeliste(v).enumerated()), id: \.element.id) { i, t in
                            VStack(spacing: 6) {
                                Text(i == 0 ? "Nå" : t.tid.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).locale(Dato.norsk)))
                                    .font(.footnote).foregroundStyle(.secondary)
                                Image(systemName: VaerTjeneste.sfSymbol(t.symbol))
                                    .symbolRenderingMode(.multicolor)
                                    .font(.title3)
                                    .frame(height: 26)
                                Text("\(Int(t.temp.rounded()))°").monospacedDigit()
                                Text(t.nedbor.map { $0 > 0 ? String(format: "%.1f", $0).replacingOccurrences(of: ".", with: ",") : " " } ?? " ")
                                    .font(.caption2).foregroundStyle(.tint)
                            }
                            .frame(width: 52)
                        }
                    }
                }
                .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
            } else {
                HStack { ProgressView(); Text("Henter været …").foregroundStyle(.secondary) }
            }
        }
    }

    private func naaTime(_ v: Vaer) -> Vaer.Time? { v.timer.first { $0.tid > Date().addingTimeInterval(-3600) } }
    private func resten(_ v: Vaer) -> [Vaer.Time] {
        let slutt = Calendar.current.date(bySettingHour: 23, minute: 59, second: 0, of: Date())!
        return v.timer.filter { $0.tid > Date().addingTimeInterval(-3600) && $0.tid <= slutt }
    }
    private func timeliste(_ v: Vaer) -> [Vaer.Time] {
        Array(v.timer.filter { $0.tid > Date().addingTimeInterval(-3600) }.prefix(24))
    }
    private func oppsummering(_ t: [Vaer.Time]) -> String {
        guard let lo = t.map(\.temp).min(), let hi = t.map(\.temp).max() else { return "" }
        let mm = t.compactMap(\.nedbor).reduce(0, +)
        let regn = mm >= 0.1 ? String(format: "%.1f mm", mm).replacingOccurrences(of: ".", with: ",") : "oppholdsvær"
        return "Resten av dagen \(Int(lo.rounded()))° til \(Int(hi.rounded()))°, \(regn)"
    }
}

// MARK: - Husk i dag

struct HuskSeksjon: View {
    @EnvironmentObject var store: Store

    var body: some View {
        let huske = store.liste.filter { !$0.done && $0.liste == "huske" && ($0.frist ?? "9") <= Dato.idag }
        let handle = store.liste.filter { !$0.done && $0.liste == "handle" }
        let nye = store.beskjeder.filter { $0.sett_at == nil && store.erTilMeg($0) }
        Section("Husk i dag") {
            ForEach(huske) { r in ListeRadView(rad: r, visFrist: false) }
            if !handle.isEmpty {
                Label {
                    Text("**Handle:** \(handleTekst(handle))")
                } icon: {
                    Image(systemName: "cart.fill").foregroundStyle(.green)
                }
            }
            if !nye.isEmpty {
                Label(nye.count == 1 ? "Ny beskjed fra \(nye[0].fra ?? "")" : "\(nye.count) nye beskjeder", systemImage: "heart.fill")
                    .foregroundStyle(.pink)
            }
            if huske.isEmpty && handle.isEmpty && nye.isEmpty {
                Text("Ingenting å huske i dag.").foregroundStyle(.secondary)
            }
        }
    }
}

private func handleTekst(_ h: [ListeRad]) -> String {
    h.prefix(4).map(\.tekst).joined(separator: ", ") + (h.count > 4 ? " og \(h.count - 4) til" : "")
}

// MARK: - Lister

struct ListeSeksjon: View {
    @EnvironmentObject var store: Store
    @AppStorage("valgtListe") private var valgt = "handle"
    @State private var ny = ""
    @State private var frist: String? = Dato.idag
    @State private var velgDato = false
    @State private var dato = Date()
    @FocusState private var fokus: Bool

    var body: some View {
        Section {
            Picker("Liste", selection: $valgt) {
                Text("Handleliste").tag("handle")
                Text("Huskeliste").tag("huske")
            }
            .pickerStyle(.segmented)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
        }
        Section {
            ForEach(rader) { r in ListeRadView(rad: r, visFrist: true) }
            HStack(spacing: 12) {
                Image(systemName: "plus.circle.fill")
                    .font(.title2)
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
                TextField(valgt == "handle" ? "Legg til vare" : "Legg til noe å huske", text: $ny)
                    .focused($fokus)
                    .submitLabel(.done)
                    .onSubmit {
                        let t = ny; ny = ""
                        Task { await store.leggTil(t, liste: valgt, frist: frist) }
                        fokus = true
                    }
                if valgt == "huske" {
                    Menu {
                        Button("I dag") { frist = Dato.idag }
                        Button("I morgen") { frist = Dato.imorgen }
                        Button("Velg dato …") { velgDato = true }
                        Button("Ingen dato") { frist = nil }
                    } label: {
                        Label(frist.map { Dato.fristTekst($0) } ?? "Dato", systemImage: "calendar")
                            .font(.subheadline)
                    }
                }
            }
            .frame(minHeight: 44)
        }
        .sheet(isPresented: $velgDato) {
            NavigationStack {
                DatePicker("Frist", selection: $dato, in: Date()..., displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .environment(\.locale, Dato.norsk)
                    .padding()
                    .navigationTitle("Velg dato")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("Ferdig") { frist = Dato.dag(dato); velgDato = false } }
                        ToolbarItem(placement: .cancellationAction) { Button("Avbryt") { velgDato = false } }
                    }
            }
            .presentationDetents([.medium, .large])
        }
    }

    private var rader: [ListeRad] {
        store.liste.filter { $0.liste == valgt }.sorted { a, b in
            if a.done != b.done { return !a.done }
            let fa = a.frist ?? "9", fb = b.frist ?? "9"
            if fa != fb { return fa < fb }
            return a.created_at < b.created_at
        }
    }
}

struct ListeRadView: View {
    @EnvironmentObject var store: Store
    let rad: ListeRad
    let visFrist: Bool

    var body: some View {
        HStack(spacing: 12) {
            Button {
                Task { await store.veksle(rad) }
            } label: {
                Image(systemName: rad.done ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(rad.done ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(rad.done ? "Merk som ikke ferdig" : "Kryss av")
            Text(rad.tekst)
                .foregroundStyle(rad.done ? .secondary : .primary)
                .frame(maxWidth: .infinity, alignment: .leading)
            if visFrist, let f = rad.frist {
                Text(Dato.fristTekst(f))
                    .font(.subheadline)
                    .foregroundStyle(!rad.done && f <= Dato.idag ? Color.red : Color.secondary)
            }
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .sensoryFeedback(.success, trigger: rad.done) { _, ny in ny }
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button(role: .destructive) { Task { await store.slett(rad) } } label: { Label("Slett", systemImage: "trash") }
        }
        .contextMenu {
            Button { Task { await store.veksle(rad) } } label: {
                Label(rad.done ? "Ikke ferdig" : "Ferdig", systemImage: rad.done ? "arrow.uturn.backward" : "checkmark")
            }
            Button(role: .destructive) { Task { await store.slett(rad) } } label: { Label("Slett", systemImage: "trash") }
        }
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button { Task { await store.veksle(rad) } } label: {
                Label(rad.done ? "Ikke ferdig" : "Ferdig", systemImage: rad.done ? "arrow.uturn.backward" : "checkmark")
            }
            .tint(.green)
        }
    }
}

// MARK: - Beskjeder

struct BeskjedSeksjon: View {
    @EnvironmentObject var store: Store

    var body: some View {
        Section("Beskjeder") {
            if store.beskjeder.isEmpty {
                Text("Ingen beskjeder. Trykk på blyanten for å skrive eller tegne en.").foregroundStyle(.secondary)
            }
            ForEach(store.beskjeder) { b in
                let ny = b.sett_at == nil && (store.erTilMeg(b) || store.erVegg)
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Fra \(b.fra ?? "?") til \(b.til == "Alle" ? "alle" : (b.til ?? "alle"))")
                        Spacer()
                        Text(Dato.naar(b.created_at) + (b.fra == store.hvem && b.sett_at != nil ? " · Sett" : ""))
                    }
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    if let t = b.tekst, !t.isEmpty {
                        Text(t).font(store.erVegg ? .title2 : .title3)
                    }
                    if let t = b.tegning, !t.strokes.isEmpty {
                        TegningVisning(tegning: t)
                            .frame(maxHeight: store.erVegg ? 340 : 260)
                    }
                }
                .padding(.vertical, 6)
                .listRowBackground(ny ? Color.pink.opacity(0.12) : nil)
                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                    Button(role: .destructive) { Task { await store.fjern(b) } } label: { Label("Fjern", systemImage: "archivebox") }
                }
                .contextMenu {
                    Button(role: .destructive) { Task { await store.fjern(b) } } label: { Label("Fjern", systemImage: "archivebox") }
                }
            }
        }
    }
}

/// Tegner en lagret tegning (samme format som nettsiden).
struct TegningVisning: View {
    let tegning: Tegning

    var body: some View {
        Canvas { ctx, size in
            for s in tegning.strokes where !s.p.isEmpty {
                let pts = s.p.map { CGPoint(x: $0[0] * size.width, y: ($0.count > 1 ? $0[1] : 0) * size.height) }
                var path = Path()
                path.move(to: pts[0])
                if pts.count == 1 { path.addLine(to: CGPoint(x: pts[0].x + 0.1, y: pts[0].y)) }
                if pts.count > 2 {
                    for i in 1..<(pts.count - 1) {
                        let mid = CGPoint(x: (pts[i].x + pts[i + 1].x) / 2, y: (pts[i].y + pts[i + 1].y) / 2)
                        path.addQuadCurve(to: mid, control: pts[i])
                    }
                }
                if pts.count > 1 { path.addLine(to: pts[pts.count - 1]) }
                let snitt = s.p.reduce(0.0) { $0 + ($1.count > 2 ? $1[2] : 0.5) } / Double(s.p.count)
                let bredde = s.w * (0.6 + snitt) * 1.6 * size.width / 1000
                ctx.stroke(path, with: .color(Color(hex: s.c)), style: StrokeStyle(lineWidth: bredde, lineCap: .round, lineJoin: .round))
            }
        }
        .aspectRatio(tegning.w / max(tegning.h, 0.1), contentMode: .fit)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
        .accessibilityLabel("Tegning")
    }
}


// MARK: - Veggen (iPad)
// Tre kolonner liggende, to stående: klokke og vær · husk i dag og beskjed · kalender og handleliste.

/// Skrift med fast grunnstørrelse som likevel følger Dynamic Type (brukes til de store tallene på veggen).
private func storSkrift(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
    Font.system(size: UIFontMetrics(forTextStyle: .largeTitle).scaledValue(for: size), weight: weight)
}

struct VeggView: View {
    @EnvironmentObject var store: Store
    @StateObject private var kalender = KalenderKilde()

    var body: some View {
        GeometryReader { g in
            let liggende = g.size.width > g.size.height
            VStack(spacing: 14) {
                if let grunn = store.frakoblet {
                    Label(grunn, systemImage: "wifi.slash")
                        .font(.headline)
                        .foregroundStyle(.orange)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if liggende {
                    HStack(alignment: .top, spacing: 16) {
                        VStack(spacing: 16) { KlokkeFlis(); VaerFlis() }
                        VStack(spacing: 16) { HuskFlis(); BeskjedFlis() }
                        VStack(spacing: 16) { KalenderFlis(kilde: kalender); HandleFlis() }
                    }
                } else {
                    HStack(alignment: .top, spacing: 16) {
                        VStack(spacing: 16) { KlokkeFlis(); VaerFlis(); KalenderFlis(kilde: kalender) }
                        VStack(spacing: 16) { HuskFlis(); BeskjedFlis(); HandleFlis() }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 20)
        }
        .background(Color(.systemGroupedBackground))
        .dynamicTypeSize(.xxLarge ... .accessibility3)
        .task { await kalender.last() }
        .onReceive(NotificationCenter.default.publisher(for: .EKEventStoreChanged)) { _ in Task { await kalender.last() } }
    }
}

/// Felles flis: rolig, uten skygge, som en widget.
private struct Flis<Innhold: View>: View {
    var tittel: String?
    var ikon: String?
    var farge: Color = .secondary
    var bakgrunn: AnyShapeStyle = AnyShapeStyle(Color(.secondarySystemGroupedBackground))
    @ViewBuilder var innhold: Innhold

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let tittel {
                Label { Text(tittel.uppercased()) } icon: { if let ikon { Image(systemName: ikon) } }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(farge)
            }
            innhold
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(bakgrunn, in: .rect(cornerRadius: 28))
        .clipped()
    }
}

private struct KlokkeFlis: View {
    var body: some View {
        Flis {
            TimelineView(.everyMinute) { ctx in
                VStack(alignment: .leading, spacing: 4) {
                    Text(ctx.date, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute().locale(Dato.norsk))
                        .font(storSkrift(88, .heavy))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                    Text(Dato.overskrift(ctx.date))
                        .font(.title2)
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct VaerFlis: View {
    @EnvironmentObject var store: Store

    var body: some View {
        let natt = store.vaer.flatMap { naa($0) }?.symbol?.hasSuffix("_night") ?? false
        Flis(tittel: "Været" + (store.sted?.navn.map { " · \($0)" } ?? ""), farge: .white.opacity(0.8),
             bakgrunn: AnyShapeStyle((natt ? Color.indigo : Color.blue).gradient)) {
            if store.sted == nil {
                Text("Velg posisjon i Innstillinger.").foregroundStyle(.white)
            } else if let v = store.vaer, let n = naa(v) {
                HStack(spacing: 16) {
                    Image(systemName: VaerTjeneste.sfSymbol(n.symbol))
                        .symbolRenderingMode(.multicolor)
                        .font(storSkrift(72))
                    VStack(alignment: .leading, spacing: 0) {
                        Text("\(Int(n.temp.rounded()))°").font(storSkrift(76, .light)).monospacedDigit()
                        Text(VaerTjeneste.navn(n.symbol) + spenn(v)).font(.title3.weight(.medium))
                    }
                }
                .foregroundStyle(.white)
                .accessibilityElement(children: .combine)
                if let varsel = varsel(v) {
                    Label(varsel, systemImage: "umbrella.fill")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.white.opacity(0.18), in: .rect(cornerRadius: 16))
                }
                Spacer(minLength: 0)
                HStack(spacing: 0) {
                    ForEach(Array(hvert3(v).enumerated()), id: \.element.id) { i, t in
                        VStack(spacing: 6) {
                            Text(i == 0 ? "Nå" : t.tid.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).locale(Dato.norsk)))
                                .font(.subheadline).opacity(0.8)
                            Image(systemName: VaerTjeneste.sfSymbol(t.symbol)).symbolRenderingMode(.multicolor).font(.title2)
                            Text("\(Int(t.temp.rounded()))°").font(.title3.weight(.semibold)).monospacedDigit()
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .foregroundStyle(.white)
            } else {
                HStack { ProgressView().tint(.white); Text("Henter været …") }.foregroundStyle(.white)
            }
        }
    }

    private func naa(_ v: Vaer) -> Vaer.Time? { v.timer.first { $0.tid > Date().addingTimeInterval(-3600) } }
    private func hvert3(_ v: Vaer) -> [Vaer.Time] {
        let t = v.timer.filter { $0.tid > Date().addingTimeInterval(-3600) }
        return Array(stride(from: 0, to: min(t.count, 18), by: 3).map { t[$0] })
    }
    private func spenn(_ v: Vaer) -> String {
        let slutt = Calendar.current.date(bySettingHour: 23, minute: 59, second: 0, of: Date())!
        let t = v.timer.filter { $0.tid > Date().addingTimeInterval(-3600) && $0.tid <= slutt }.map(\.temp)
        guard let lo = t.min(), let hi = t.max(), Int(lo.rounded()) != Int(hi.rounded()) else { return "" }
        return " · \(Int(lo.rounded()))° til \(Int(hi.rounded()))°"
    }
    /// Første nedbør de neste 24 timene, som en kort beskjed: «Regn fra kl. 07 i morgen – ta med paraply».
    private func varsel(_ v: Vaer) -> String? {
        let naa = Date()
        guard let f = v.timer.first(where: { $0.tid > naa && $0.tid < naa.addingTimeInterval(24 * 3600) && ($0.nedbor ?? 0) >= 0.3 }) else { return nil }
        let kode = f.symbol ?? ""
        let hva = kode.contains("snow") ? "Snø" : kode.contains("sleet") ? "Sludd" : "Regn"
        let kl = f.tid.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).locale(Dato.norsk))
        let dag = Calendar.current.isDateInToday(f.tid) ? "" : " i morgen"
        if f.tid < naa.addingTimeInterval(3600) { return hva + " nå" + (hva == "Regn" ? " – ta med paraply" : "") }
        return "\(hva) fra kl. \(kl)\(dag)" + (hva == "Regn" ? " – ta med paraply" : "")
    }
}

private struct HuskFlis: View {
    @EnvironmentObject var store: Store
    var body: some View {
        let huske = store.liste.filter { $0.liste == "huske" && ($0.frist ?? "9") <= Dato.idag && (!$0.done || ($0.done_at ?? "").hasPrefix(Dato.idag)) }
            .sorted { a, b in a.done == b.done ? a.created_at < b.created_at : !a.done }
        Flis(tittel: "Husk i dag", ikon: "checklist") {
            if huske.isEmpty {
                Text("Ingenting å huske i dag.").font(.title2).foregroundStyle(.secondary)
            }
            ForEach(huske.prefix(8)) { r in
                ListeRadView(rad: r, visFrist: false).font(.title2.weight(.medium))
                if r.id != huske.prefix(8).last?.id { Divider() }
            }
        }
    }
}

private struct BeskjedFlis: View {
    @EnvironmentObject var store: Store
    var body: some View {
        if let b = store.beskjeder.first {
            Flis(tittel: "Beskjed fra \(b.fra ?? "?") · \(Dato.naar(b.created_at))", ikon: "heart.fill", farge: .pink,
                 bakgrunn: AnyShapeStyle(Color.pink.opacity(b.sett_at == nil ? 0.10 : 0.05))) {
                if let t = b.tekst, !t.isEmpty { Text(t).font(.largeTitle.weight(.semibold)) }
                if let t = b.tegning, !t.strokes.isEmpty { TegningVisning(tegning: t) }
                if store.beskjeder.count > 1 {
                    Text("+ \(store.beskjeder.count - 1) eldre").font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .contextMenu {
                Button(role: .destructive) { Task { await store.fjern(b) } } label: { Label("Fjern", systemImage: "archivebox") }
            }
        } else {
            Flis(tittel: "Beskjeder", ikon: "heart", farge: .pink) {
                Text("Ingen beskjeder. Trykk på blyanten for å skrive eller tegne en.").font(.title3).foregroundStyle(.secondary)
            }
        }
    }
}

private struct HandleFlis: View {
    @EnvironmentObject var store: Store
    var body: some View {
        let h = store.liste.filter { $0.liste == "handle" && !$0.done }.sorted { $0.created_at < $1.created_at }
        Flis(tittel: "Handleliste", ikon: "cart.fill", farge: .green) {
            if h.isEmpty {
                Text("Ingenting å handle.").font(.title2).foregroundStyle(.secondary)
            } else {
                HStack(alignment: .firstTextBaseline) {
                    Text(h.prefix(9).map(\.tekst).joined(separator: " · ") + (h.count > 9 ? " …" : ""))
                        .font(.title2.weight(.medium))
                    Spacer()
                    Text("\(h.count)").font(.title.weight(.bold)).foregroundStyle(.green).monospacedDigit()
                }
            }
        }
    }
}

// MARK: Kalender (fra kalenderne på iPaden)

struct Hendelse: Identifiable {
    var id: String
    var tittel: String
    var start: Date
    var slutt: Date
    var heldag: Bool
    var farge: Color
}

@MainActor
final class KalenderKilde: ObservableObject {
    @Published var hendelser: [Hendelse] = []
    @Published var tilgang: Bool?
    private let es = EKEventStore()

    func last() async {
        if EKEventStore.authorizationStatus(for: .event) == .notDetermined {
            _ = try? await es.requestFullAccessToEvents()
        }
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { tilgang = false; return }
        tilgang = true
        let start = Calendar.current.startOfDay(for: Date())
        let slutt = Calendar.current.date(byAdding: .day, value: 2, to: start)!
        // Kalendere som er slått av i Innstillinger → Kalendere på veggen
        let skjult = Set(UserDefaults.standard.stringArray(forKey: "skjulteKalendere") ?? [])
        let valgt = es.calendars(for: .event).filter { !skjult.contains($0.calendarIdentifier) }
        let pred = es.predicateForEvents(withStart: start, end: slutt, calendars: valgt.isEmpty ? nil : valgt)
        hendelser = es.events(matching: pred)
            .filter { $0.endDate > Date() || $0.isAllDay }
            .sorted { ($0.isAllDay ? 0 : 1, $0.startDate) < ($1.isAllDay ? 0 : 1, $1.startDate) }
            .map { Hendelse(id: ($0.eventIdentifier ?? UUID().uuidString) + $0.startDate.description, tittel: $0.title ?? "",
                            start: $0.startDate, slutt: $0.endDate, heldag: $0.isAllDay, farge: Color(cgColor: $0.calendar.cgColor)) }
    }
}

private struct KalenderFlis: View {
    @ObservedObject var kilde: KalenderKilde

    var body: some View {
        let cal = Calendar.current
        let idag = kilde.hendelser.filter { cal.isDateInToday($0.start) || ($0.start < Date() && $0.slutt > Date()) }
        let imorgen = kilde.hendelser.filter { cal.isDateInTomorrow($0.start) }
        Flis(tittel: "Kalender", ikon: "calendar", farge: .red) {
            if kilde.tilgang == false {
                Text("Hjem trenger tilgang til kalenderen.").font(.title3).foregroundStyle(.secondary)
                Button("Åpne Innstillinger") {
                    if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
                }
                .buttonStyle(.bordered)
            } else {
                dag("I dag", idag, tom: "Ingenting mer i dag.")
                dag("I morgen", imorgen, tom: "Ingenting i morgen.")
            }
        }
    }

    @ViewBuilder private func dag(_ navn: String, _ h: [Hendelse], tom: String) -> some View {
        Text(navn).font(.title3.weight(.bold)).padding(.top, 4)
        if h.isEmpty {
            Text(tom).font(.title3).foregroundStyle(.secondary)
        }
        ForEach(h.prefix(5)) { e in
            HStack(alignment: .top, spacing: 12) {
                Text(e.heldag ? "Hele" : e.start.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute().locale(Dato.norsk)))
                    .font(.title3.weight(.semibold)).monospacedDigit()
                    .frame(width: 80, alignment: .trailing)
                RoundedRectangle(cornerRadius: 2).fill(e.farge).frame(width: 5)
                VStack(alignment: .leading, spacing: 2) {
                    Text(e.tittel).font(.title3.weight(.medium)).lineLimit(2)
                    if !e.heldag {
                        Text("til " + e.slutt.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute().locale(Dato.norsk)))
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
        }
    }
}
