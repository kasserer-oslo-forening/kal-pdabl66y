import SwiftUI
import Charts

/// Plan og rapporter: grafer over tid (inntekt, utgifter, nettoformue), snitt, gjeld og langtidsmål.
struct MacPlan: View {
    @EnvironmentObject var store: Store
    @State private var plan: Plan?
    @State private var data: Historikk?
    @State private var visning: Visning = .utgifter
    @State private var somLinje = true
    @State private var hverForSeg = true
    @State private var valgteHvem: Set<String> = ["Tor", "Elisabeth", "Annet"]
    @State private var valgteKategorier: Set<String> = []
    @State private var redigerMal: Plan.Mal?
    @State private var nyttMal = false

    enum Visning: String, CaseIterable, Identifiable { case inntekt = "Inntekt", utgifter = "Utgifter", netto = "Nettoformue"; var id: String { rawValue } }
    struct Punkt: Identifiable { let maned: Date; let serie: String; let sum: Double; var id: String { "\(serie)\(maned.timeIntervalSince1970)" } }

    private var alleKategorier: [String] { Array(Set((data?.utgifter ?? []).map(\.kategori))).sorted() }

    private var punkter: [Punkt] {
        guard let d = data else { return [] }
        switch visning {
        case .inntekt:
            return d.inntekt.filter { valgteHvem.contains($0.hvem) }.compactMap { r in
                Fmt.dag(r.maned).map { Punkt(maned: $0, serie: r.hvem == "Tor" ? "Min lønn" : (r.hvem == "Elisabeth" ? "Elisabeths lønn" : "Annet"), sum: r.sum) }
            }
        case .utgifter:
            let valgte = valgteKategorier.isEmpty ? Set(alleKategorier) : valgteKategorier
            return d.utgifter.filter { valgte.contains($0.kategori) }.compactMap { r in
                Fmt.dag(r.maned).map { Punkt(maned: $0, serie: hverForSeg ? r.kategori : "Valgte kategorier", sum: r.sum) }
            }
        case .netto:
            return d.nettoformue.compactMap { r in Fmt.dag(r.maned).map { Punkt(maned: $0, serie: "Nettoformue", sum: r.sum) } }
        }
    }
    private var totalPerMnd: [(Date, Double)] {
        Dictionary(grouping: punkter, by: \.maned).mapValues { $0.reduce(0) { $0 + $1.sum } }.sorted { $0.key < $1.key }
    }
    private var trend: [Punkt] {
        let t = totalPerMnd
        return t.indices.map { i in
            let vindu = t[max(0, i - 11)...i].map { $0.1 }
            return Punkt(maned: t[i].0, serie: "Trend (12 mnd snitt)", sum: vindu.reduce(0, +) / Double(vindu.count))
        }
    }
    private var snitt: Double {
        let v = totalPerMnd.map(\.1)
        guard !v.isEmpty else { return 0 }
        return visning == .netto ? (v.last ?? 0) : v.reduce(0, +) / Double(v.count)
    }

    private var inntekt: Double { -(plan?.snitt.filter { $0.spesial == "inntekt" }.reduce(0) { $0 + $1.snitt_mnd } ?? 0) }
    private var utgifter: [Plan.Snitt] { (plan?.snitt ?? []).filter { $0.spesial == nil && $0.snitt_mnd > 0.5 }.sorted { $0.snitt_mnd > $1.snitt_mnd } }
    private var sumUtgifter: Double { utgifter.reduce(0) { $0 + $1.snitt_mnd } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                graf
                HStack(alignment: .top, spacing: 20) {
                    snittBoks.frame(maxWidth: .infinity, alignment: .topLeading)
                    VStack(alignment: .leading, spacing: 20) {
                        gjeldBoks
                        malBoks
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
            .padding(20)
        }
        .navigationTitle("Plan")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button { nyttMal = true } label: { Label("Nytt langtidsmål", systemImage: "flag.badge.ellipsis") }
                Button { Task { await last() } } label: { Label("Oppdater", systemImage: "arrow.clockwise") }
            }
        }
        .task { await last() }
        .sheet(item: $redigerMal, onDismiss: { Task { await last() } }) { m in MacLangtidsmal(mal: m) }
        .sheet(isPresented: $nyttMal, onDismiss: { Task { await last() } }) { MacLangtidsmal(mal: nil) }
    }

    private var graf: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Picker("Vis", selection: $visning) { ForEach(Visning.allCases) { Text($0.rawValue).tag($0) } }
                        .pickerStyle(.segmented).labelsHidden().frame(width: 320)
                    if visning != .netto {
                        Picker("Diagram", selection: $somLinje) { Text("Linjer").tag(true); Text("Søyler").tag(false) }
                            .pickerStyle(.segmented).labelsHidden().frame(width: 160)
                    }
                    Spacer()
                    switch visning {
                    case .inntekt:
                        Toggle("Min lønn", isOn: hvem("Tor"))
                        Toggle("Elisabeths lønn", isOn: hvem("Elisabeth"))
                        Toggle("Annet", isOn: hvem("Annet"))
                    case .utgifter:
                        Menu(valgteKategorier.isEmpty ? "Alle kategorier" : "\(valgteKategorier.count) kategorier") {
                            Button("Alle kategorier") { valgteKategorier = [] }
                            Divider()
                            ForEach(alleKategorier, id: \.self) { k in
                                Toggle(k, isOn: Binding(get: { valgteKategorier.contains(k) },
                                                        set: { p in if p { valgteKategorier.insert(k) } else { valgteKategorier.remove(k) } }))
                            }
                        }
                        .fixedSize()
                        Toggle("Hver for seg", isOn: $hverForSeg)
                    case .netto:
                        EmptyView()
                    }
                }
                if data == nil {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 300)
                } else {
                    chart.frame(height: 320)
                    HStack {
                        Text(visning == .netto ? "Nå: \(Fmt.belop(snitt))" : "Snitt per måned: \(Fmt.belop(snitt))").monospacedDigit().bold()
                        Spacer()
                        if visning != .netto {
                            Text("Den stiplede linjen er snittet for de siste 12 månedene, så du ser om det går opp eller ned.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .padding(6)
        } label: { Text("Over tid").font(.headline) }
    }

    private var chart: some View {
        Chart {
            if visning == .netto {
                ForEach(punkter) { p in
                    AreaMark(x: .value("Måned", p.maned, unit: .month), y: .value("Beløp", p.sum))
                        .foregroundStyle(Color.accentColor.opacity(0.2))
                    LineMark(x: .value("Måned", p.maned, unit: .month), y: .value("Beløp", p.sum))
                        .foregroundStyle(Color.accentColor).interpolationMethod(.monotone)
                }
            } else if somLinje {
                ForEach(punkter) { p in
                    LineMark(x: .value("Måned", p.maned, unit: .month), y: .value("Beløp", p.sum), series: .value("Serie", p.serie))
                        .foregroundStyle(by: .value("Serie", p.serie))
                        .interpolationMethod(.monotone)
                        .symbol(.circle).symbolSize(20)
                }
            } else {
                ForEach(punkter) { p in
                    BarMark(x: .value("Måned", p.maned, unit: .month), y: .value("Beløp", p.sum))
                        .foregroundStyle(by: .value("Serie", p.serie))
                }
            }
            if visning != .netto {
                ForEach(trend) { p in
                    LineMark(x: .value("Måned", p.maned, unit: .month), y: .value("Beløp", p.sum), series: .value("Serie", "trend"))
                        .foregroundStyle(Color.primary.opacity(0.7))
                        .lineStyle(StrokeStyle(lineWidth: 2, dash: [5, 4]))
                        .interpolationMethod(.monotone)
                }
                RuleMark(y: .value("Snitt", snitt))
                    .foregroundStyle(Color.secondary.opacity(0.6))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3]))
                    .annotation(position: .top, alignment: .leading) {
                        Text("Snitt \(Fmt.kolonne(snitt))").font(.caption2).foregroundStyle(.secondary)
                    }
            }
        }
        .chartLegend(visning == .netto || (visning == .utgifter && !hverForSeg) ? .hidden : .visible)
        .chartXAxis { AxisMarks(values: .stride(by: .month, count: 2)) { _ in AxisGridLine(); AxisValueLabel(format: .dateTime.month(.abbreviated).year(.twoDigits)) } }
        .chartYAxis { AxisMarks { v in AxisGridLine(); AxisValueLabel { if let d = v.as(Double.self) { Text(Fmt.kolonne(d / 1000) + "k") } } } }
    }

    private var snittBoks: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 6) {
                rad("Inntekt", inntekt, fet: true)
                rad("Utgifter", sumUtgifter, fet: true)
                rad("Til overs", inntekt - sumUtgifter, fet: true, farge: inntekt - sumUtgifter < 0 ? .red : .green)
                Divider().padding(.vertical, 4)
                ForEach(utgifter) { s in rad(s.navn, s.snitt_mnd) }
                if plan?.snitt.isEmpty == true {
                    Text("Snittet regnes ut når du har minst én hel måned med transaksjoner.").font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(6)
        } label: { Text("Snitt per måned (tre siste hele måneder)").font(.headline) }
    }

    private func rad(_ navn: String, _ v: Double, fet: Bool = false, farge: Color? = nil) -> some View {
        HStack {
            Text(navn).fontWeight(fet ? .semibold : .regular)
            Spacer()
            Text(Fmt.belop(v)).monospacedDigit().fontWeight(fet ? .semibold : .regular).foregroundStyle(farge ?? .primary)
        }
    }

    private var gjeldBoks: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                if (plan?.gjeld ?? []).isEmpty { Text("Ingen gjeld registrert").foregroundStyle(.secondary) }
                ForEach(plan?.gjeld ?? []) { g in
                    HStack {
                        Image(systemName: g.type == "lan" ? "building.columns" : "creditcard").foregroundStyle(.tint).frame(width: 22)
                        VStack(alignment: .leading) {
                            Text(g.navn)
                            if let r = g.rente { Text("\(r.formatted(.number.precision(.fractionLength(0...2)))) % rente").font(.caption).foregroundStyle(.secondary) }
                        }
                        Spacer()
                        Text(Fmt.belop(-g.saldo)).monospacedDigit()
                    }
                }
            }
            .padding(6)
        } label: { Text("Gjeld").font(.headline) }
    }

    private var malBoks: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                if (plan?.mal ?? []).isEmpty {
                    Text("For ting som ligger lenger fram: buffer, ny bil, oppussing, ferie neste sommer.").foregroundStyle(.secondary)
                }
                ForEach(plan?.mal ?? []) { m in
                    MacMalRad(mal: m)
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) { redigerMal = m }
                        .contextMenu { Button("Rediger …") { redigerMal = m } }
                }
                Button("Nytt mål …") { nyttMal = true }
            }
            .padding(6)
        } label: { Text("Langtidsmål").font(.headline) }
    }

    private func hvem(_ h: String) -> Binding<Bool> {
        Binding(get: { valgteHvem.contains(h) }, set: { p in if p { valgteHvem.insert(h) } else { valgteHvem.remove(h) } })
    }

    private func last() async {
        async let p = try? API.shared.hent(Plan.self, "plan")
        async let h = try? API.shared.hent(Historikk.self, "historikk", ["maneder": 18])
        let (pp, hh) = await (p, h)
        plan = pp
        data = hh
    }
}

struct MacMalRad: View {
    @EnvironmentObject var store: Store
    let mal: Plan.Mal

    private var naa: Double {
        if let k = mal.konto_id, let konto = store.oversikt?.kontoer.first(where: { $0.id == k }) { return konto.saldo }
        if let k = mal.kategori_id, let kat = store.alleKategorierIBudsjett.first(where: { $0.id == k }) { return kat.tilgjengelig }
        return 0
    }
    private var manedligBehov: Double? {
        guard let m = mal.malbelop, let d = mal.dato.flatMap(Fmt.dag) else { return mal.manedlig }
        let mnd = max(1, Calendar.current.dateComponents([.month], from: Date().forsteIManed, to: d.forsteIManed).month ?? 1)
        return max(0, (m - naa) / Double(mnd))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(mal.navn).strikethrough(mal.ferdig)
                Spacer()
                if let m = mal.malbelop { Text("\(Fmt.belop(naa)) av \(Fmt.belop(m))").monospacedDigit().foregroundStyle(.secondary) }
            }
            if let m = mal.malbelop, m > 0 { ProgressView(value: min(1, max(0, naa / m))) }
            HStack {
                if let d = mal.dato.flatMap(Fmt.dag) { Text("Innen \(d.formatted(date: .abbreviated, time: .omitted))") }
                Spacer()
                if let b = manedligBehov, b > 0.5 { Text("\(Fmt.belop(b)) i måneden") }
            }
            .font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct MacLangtidsmal: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    let mal: Plan.Mal?
    @State private var navn = ""
    @State private var belopTekst = ""
    @State private var harDato = false
    @State private var dato = Date()
    @State private var kobling = ""
    @State private var notat = ""
    @State private var ferdig = false

    var body: some View {
        VStack(spacing: 0) {
            Form {
                TextField("Navn", text: $navn)
                TextField("Målbeløp", text: $belopTekst)
                Toggle("Har en frist", isOn: $harDato)
                if harDato { DatePicker("Innen", selection: $dato, displayedComponents: .date) }
                Picker("Følg med på", selection: $kobling) {
                    Text("Ingenting").tag("")
                    Section("Kontoer") { ForEach(store.oversikt?.kontoer ?? []) { k in Text(k.navn).tag("k:" + k.id) } }
                    Section("Kategorier") { ForEach(store.alleKategorierIBudsjett) { k in Text(k.navn).tag("c:" + k.id) } }
                }
                TextField("Notat", text: $notat, axis: .vertical).lineLimit(1...4)
                if mal != nil { Toggle("Ferdig", isOn: $ferdig) }
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                if mal != nil { Button("Slett", role: .destructive) { Task { await slett() } } }
                Spacer()
                Button("Avbryt") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Lagre") { Task { await lagre() } }.keyboardShortcut(.defaultAction)
                    .disabled(navn.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(14)
        }
        .frame(width: 460, height: 420)
        .onAppear {
            guard let m = mal else { return }
            navn = m.navn
            if let b = m.malbelop { belopTekst = Fmt.kolonne(b) }
            if let d = m.dato.flatMap(Fmt.dag) { dato = d; harDato = true }
            if let k = m.konto_id { kobling = "k:" + k } else if let c = m.kategori_id { kobling = "c:" + c }
            notat = m.notat ?? ""
            ferdig = m.ferdig
        }
    }

    private func lagre() async {
        var b: [String: Any] = [
            "navn": navn.trimmingCharacters(in: .whitespaces),
            "malbelop": jsonVerdi(tolkBelop(belopTekst)),
            "dato": jsonVerdi(harDato ? Fmt.iso(dato) : nil),
            "notat": jsonVerdi(notat.isEmpty ? nil : notat),
            "ferdig": ferdig,
            "konto_id": jsonVerdi(kobling.hasPrefix("k:") ? String(kobling.dropFirst(2)) : nil),
            "kategori_id": jsonVerdi(kobling.hasPrefix("c:") ? String(kobling.dropFirst(2)) : nil),
        ]
        if let id = mal?.id { b["id"] = id }
        do { try await API.shared.kall("langtidsmal_lagre", b); dismiss() } catch { store.vis(error) }
    }

    private func slett() async {
        guard let id = mal?.id else { return }
        do { try await API.shared.kall("langtidsmal_slett", ["id": id]); dismiss() } catch { store.vis(error) }
    }
}
