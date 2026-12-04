import SwiftUI

/// Salg: hvem foreningen har fakturert, for hva, hvordan og til hvilken pris – og ny faktura ut fra en gammel.
/// Søket leter også i fakturalinjene («lønnskurs», «Jernbanekonferansen»).
struct SalgView: View {
    @EnvironmentObject var store: Store
    @State private var sok = ""
    @State private var ny: FakturaMal?

    struct Kunde: Identifiable, Hashable {
        let id: String
        let navn: String
        let kundeId: Int?
        let fakturaer: [Faktura]
        var sum: Double { fakturaer.reduce(0) { $0 + ($1.belop ?? 0) } }
        var siste: Faktura? { fakturaer.first }
    }

    private var kunder: [Kunde] {
        Dictionary(grouping: store.data.salg) { $0.kunde_id.map { String($0) } ?? ($0.kunde ?? "?") }
            .map { k, f in Kunde(id: k, navn: f.first?.kunde ?? "Ukjent", kundeId: f.first?.kunde_id, fakturaer: f) }
            .sorted { ($0.siste?.utstedt ?? "") > ($1.siste?.utstedt ?? "") }
    }

    /// Fakturaer der kunde, tekst, referanser eller en linje matcher søket
    private var treff: [Faktura] {
        store.data.salg.filter { f in
            ([f.kunde, f.tekst, f.deres_ref, f.var_ref, f.ordre_ref, f.nr.map { String($0) }] + f.linjer.map(\.tekst))
                .compactMap { $0 }.contains { $0.localizedCaseInsensitiveContains(sok) }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if sok.isEmpty {
                    Section {
                        NavigationLink {
                            KursOversikt()
                        } label: {
                            Label("Kurs og viderefakturering", systemImage: "graduationcap")
                        }
                    } footer: {
                        Text("Kursene i Nettside Kalender, kostnadene som har kommet inn og det som er klart til å faktureres.")
                    }
                    if !store.data.utestaende.isEmpty {
                        Section("Ikke betalt") {
                            ForEach(store.data.utestaende) { u in
                                if let f = store.data.salg.first(where: { $0.id == u.invoice_id }) {
                                    NavigationLink(value: f) { FakturaRad(f: f, visKunde: true) }
                                } else {
                                    FakturaRadEnkel(u: u)
                                }
                            }
                        }
                    }
                    Section("Kunder") {
                        ForEach(kunder) { k in
                            NavigationLink(value: k) {
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack {
                                        Text(k.navn).lineLimit(1)
                                        Spacer()
                                        Text(datoTekst(k.siste?.utstedt)).font(.footnote).foregroundStyle(.secondary)
                                    }
                                    Text("\(k.fakturaer.count) fakturaer · \(kr(k.sum))")
                                        .font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                                }
                            }
                        }
                    }
                } else {
                    Section("\(treff.count) fakturaer") {
                        ForEach(treff) { f in NavigationLink(value: f) { FakturaRad(f: f, visKunde: true, sok: sok) } }
                    }
                }
            }
            .navigationTitle("Salg")
            .navigationDestination(for: Kunde.self) { KundeView(kunde: $0) }
            .navigationDestination(for: Faktura.self) { FakturaDetalj(f: $0) }
            .searchable(text: $sok, prompt: "Kunde, tekst eller fakturalinje")
            .refreshable { await store.oppdaterFraFiken() }
            .toolbar {
                ToolbarItem(placement: .bottomBar) {
                    Button("Ny faktura", systemImage: "plus") { ny = FakturaMal() }
                        .buttonStyle(.borderedProminent)
                }
            }
            .sheet(item: $ny) { FakturaEditor(mal: $0) }
        }
    }
}

struct KundeView: View {
    let kunde: SalgView.Kunde
    @EnvironmentObject var store: Store
    @State private var ny: FakturaMal?

    /// Det som pleier å stå på fakturaene til denne kunden, med siste pris
    struct VanligLinje: Identifiable {
        let tekst: String
        let antall: Int
        let pris: Double?
        let konto: String?
        var id: String { tekst }
    }

    private var vanligeLinjer: [VanligLinje] {
        var sett: [String: (Int, Double?, String?)] = [:]
        for f in kunde.fakturaer.reversed() {
            for l in f.linjer {
                let t = l.tekst ?? ""
                guard !t.isEmpty else { continue }
                sett[t] = ((sett[t]?.0 ?? 0) + 1, l.enhetspris, l.konto)
            }
        }
        let alle = sett.map { VanligLinje(tekst: $0.key, antall: $0.value.0, pris: $0.value.1, konto: $0.value.2) }
        return Array(alle.sorted { $0.antall > $1.antall }.prefix(8))
    }

    var body: some View {
        List {
            Section("Pleier å fakturere") {
                ForEach(vanligeLinjer) { l in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(l.tekst)
                            Text("\(l.antall) ganger\(l.konto.map { " · konto \($0)" } ?? "")")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(kr(l.pris)).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
            }
            Section("Fakturaer") {
                ForEach(kunde.fakturaer) { f in
                    NavigationLink(value: f) { FakturaRad(f: f, visKunde: false) }
                        .swipeActions(edge: .leading) {
                            Button { ny = FakturaMal(fra: f) } label: { Label("Lik denne", systemImage: "doc.on.doc") }
                                .tint(.accentColor)
                        }
                        .contextMenu {
                            Button { ny = FakturaMal(fra: f) } label: { Label("Ny faktura lik denne", systemImage: "doc.on.doc") }
                        }
                }
            }
        }
        .navigationTitle(kunde.navn)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .bottomBar) {
                Button("Ny faktura", systemImage: "plus") {
                    ny = kunde.siste.map { FakturaMal(fra: $0) } ?? FakturaMal(kundeId: kunde.kundeId)
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .sheet(item: $ny) { FakturaEditor(mal: $0) }
    }
}

struct FakturaDetalj: View {
    let f: Faktura
    @State private var ny: FakturaMal?

    var body: some View {
        List {
            Section {
                LabeledContent("Kunde", value: f.kunde ?? "")
                LabeledContent("Fakturadato", value: datoTekst(f.utstedt))
                LabeledContent("Forfall", value: datoTekst(f.forfall))
                LabeledContent("Beløp", value: kr(f.belop))
                LabeledContent("Status", value: f.oppgjort == true ? "Betalt" : "Ikke betalt")
                if let s = f.sendt_via { LabeledContent("Sendt som", value: s == "email" ? "E-post" : s.uppercased()) }
                if let r = f.deres_ref { LabeledContent("Deres ref.", value: r) }
                if let r = f.var_ref { LabeledContent("Vår ref.", value: r) }
                if let r = f.ordre_ref { LabeledContent("Ordrereferanse", value: r) }
            }
            if let t = f.tekst, !t.isEmpty { Section("Fakturatekst") { Text(t) } }
            Section("Linjer") {
                ForEach(Array(f.linjer.enumerated()), id: \.offset) { _, l in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(l.tekst ?? "")
                            Spacer()
                            Text(kr(l.netto)).monospacedDigit()
                        }
                        Text("\(tallTekst(l.antall)) × \(kr(l.enhetspris)) · \(MVA.navn(l.mva))\(l.konto.map { " · konto \($0)" } ?? "")")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("Faktura \(f.nr.map { String($0) } ?? "")")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .bottomBar) {
                Button("Ny lik denne", systemImage: "doc.on.doc") { ny = FakturaMal(fra: f) }
                    .buttonStyle(.borderedProminent)
            }
        }
        .sheet(item: $ny) { FakturaEditor(mal: $0) }
    }
}

struct FakturaRad: View {
    let f: Faktura
    var visKunde: Bool
    var sok: String = ""

    private var linjetreff: String? {
        guard !sok.isEmpty else { return nil }
        return f.linjer.compactMap(\.tekst).first { $0.localizedCaseInsensitiveContains(sok) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(visKunde ? (f.kunde ?? "") : "Nr. \(f.nr.map { String($0) } ?? "")").lineLimit(1)
                Spacer()
                Text(kr(f.belop)).monospacedDigit()
            }
            HStack {
                Text(linjetreff ?? f.linjer.first?.tekst ?? f.tekst ?? "").lineLimit(1)
                Spacer()
                if f.oppgjort != true {
                    Text("Ikke betalt").foregroundStyle(.orange)
                } else {
                    Text(datoTekst(f.utstedt))
                }
            }
            .font(.subheadline).foregroundStyle(.secondary)
        }
    }
}

private struct FakturaRadEnkel: View {
    let u: Utestaende
    var body: some View {
        HStack {
            VStack(alignment: .leading) {
                Text(u.kunde ?? "")
                Text("Nr. \(u.fakturanr.map { String($0) } ?? "") · forfall \(datoTekst(u.forfall))")
                    .font(.subheadline).foregroundStyle((u.dager_forfalt ?? 0) > 0 ? .orange : .secondary)
            }
            Spacer()
            Text(kr(u.belop)).monospacedDigit()
        }
    }
}

func tallTekst(_ v: Double?) -> String {
    guard let v else { return "1" }
    return v == v.rounded() ? String(Int(v)) : String(format: "%.2f", v).replacingOccurrences(of: ".", with: ",")
}
