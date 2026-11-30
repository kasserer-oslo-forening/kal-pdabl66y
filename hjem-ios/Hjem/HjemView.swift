import SwiftUI

struct HjemView: View {
    @EnvironmentObject var store: Store
    @Environment(\.horizontalSizeClass) var bredde
    @State private var visTegn = false
    @State private var visInnst = false

    var body: some View {
        NavigationStack {
            Group {
                if bredde == .regular {
                    // iPad: tre kolonner, hver sin liste
                    HStack(alignment: .top, spacing: 0) {
                        List {
                            FrakobletSeksjon()
                            KlokkeSeksjon(stor: true)
                            VaerSeksjon()
                            HuskSeksjon()
                        }
                        List { BeskjedSeksjon() }
                        List { ListeSeksjon() }
                    }
                    .listStyle(.insetGrouped)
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
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { visTegn = true } label: { Label("Ny beskjed", systemImage: "pencil.and.scribble") }
                    Button { visInnst = true } label: { Label("Innstillinger", systemImage: "gearshape") }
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
