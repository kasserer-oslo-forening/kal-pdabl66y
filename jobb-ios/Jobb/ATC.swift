import SwiftUI

/// ATC-tabellen (CargoNet C-70-GEN-0001 rev. 13.1, 05.09.2025) – samme tall som i TOPAS-skallet.
/// Vises i et ark under vognopptaket (PDF) i SharePoint-fanen, så du kan sammenligne.
enum ATCTabell {
    /// [til meter, T for P-R, T for G]
    static let t: [(Int, Int, Int)] = [(100, 5, 12), (200, 6, 13), (300, 7, 14), (400, 8, 15), (460, 9, 16), (520, 10, 17), (570, 11, 18), (620, 12, 19), (670, 13, 20), (710, 14, 21), (750, 15, 22)]
    /// [fra %, til %, R for P-R, R for G]
    static let r: [(Int, Int, Int, Int?)] = [(30, 34, 29, 36), (35, 39, 33, 41), (40, 43, 36, 45), (44, 48, 39, 50), (49, 51, 42, 55), (52, 52, 44, 58), (53, 54, 45, 59), (55, 55, 46, 61), (56, 57, 47, 62), (58, 58, 48, 64), (59, 60, 49, 65), (61, 61, 50, 66), (62, 62, 51, 67), (63, 64, 52, 68), (65, 65, 53, 70), (66, 67, 54, 71), (68, 68, 55, 73), (69, 70, 56, 74), (71, 71, 57, 76), (72, 73, 58, 77), (74, 74, 59, 79), (75, 76, 60, 80), (77, 77, 61, 82), (78, 79, 62, 83), (80, 80, 63, 85), (81, 82, 64, 86), (83, 83, 65, 88), (84, 84, 66, 89), (85, 86, 67, 90), (87, 87, 68, 92), (88, 89, 69, 93), (90, 90, 70, 95), (91, 92, 71, 96), (93, 93, 72, 98), (94, 95, 73, 99), (96, 96, 74, 100), (97, 98, 75, nil), (99, 99, 76, nil), (100, 101, 77, nil), (102, 102, 78, nil), (103, 104, 79, nil), (105, 106, 80, nil), (107, 109, 82, nil), (110, 112, 84, nil), (113, 115, 86, nil), (116, 118, 88, nil), (119, 121, 90, nil), (122, 124, 92, nil), (125, 127, 94, nil), (128, 130, 96, nil), (131, 133, 98, nil), (134, 136, 100, nil), (137, 139, 102, nil), (140, 142, 104, nil)]
    /// type, brutto, dynamisk, bremset G, P, R, bremse-% P, R
    static let los: [(String, Int, Int, Int, Int, Int?, Int, Int?)] = [("BR 185", 84, 92, 77, 90, 126, 97, 136), ("BR 187", 86, 94, 78, 97, 132, 103, 140), ("BR 261", 80, 85, 70, 84, nil, 99, nil), ("BR 744.1", 80, 85, 63, 77, nil, 90, nil), ("CD 312/T68", 120, 133, 80, 86, nil, 65, nil), ("Di8", 82, 87, 49, 55, 68, 63, 78), ("ED 159", 123, 134, 122, 145, nil, 108, nil), ("El 14", 105, 130, 82, 90, nil, 69, nil), ("El 16", 84, 95, 62, 80, 125, 84, 131), ("El 18", 88, 96, 92, 104, 104, 108, 108), ("Skd 224", 36, 38, 34, 36, nil, 94, nil), ("Skd 226", 32, 34, 24, 51, nil, 150, nil), ("TME", 115, 120, 75, 78, 112, 65, 93)]

    static func pad(_ n: Int, _ w: Int) -> String { String(format: "%0\(w)d", n) }

    struct Verdier { var sth: String?; var lengde: String?; var t: String?; var r: String?; var gruppe: String }

    static func beregn(_ v: VognInfo) -> Verdier {
        let g = (v.bremsegruppe ?? "").uppercased().hasPrefix("G") ? "G" : "P"
        var out = Verdier(gruppe: g)
        if let s = v.sth { out.sth = pad(min(12, s / 10), 2) }
        if let l = v.lengde {
            out.lengde = l > 900 ? nil : String(Int((Double(l) / 100).rounded(.up)))
            if let row = t.first(where: { l <= $0.0 }) { out.t = pad(g == "G" ? row.2 : row.1, 2) }
        }
        if let b = v.bremseprosent {
            if let row = r.first(where: { b >= $0.0 && b <= $0.1 }) { out.r = (g == "G" ? row.3 : row.2).map { pad($0, 3) } }
            if b > 142 { out.r = pad(104, 3) }
        }
        return out
    }
}

struct ATCSheet: View {
    let tog: String?
    let vogn: VognInfo?

    var body: some View {
        NavigationStack {
            List {
                if let vogn {
                    let a = ATCTabell.beregn(vogn)
                    Section {
                        Grid(horizontalSpacing: 12, verticalSpacing: 4) {
                            GridRow { ForEach(Array(["Sth", "Lengde", "T", "R"].enumerated()), id: \.offset) { Text($0.element).font(.caption).foregroundStyle(.secondary) } }
                            GridRow { ForEach(Array([a.sth, a.lengde, a.t, a.r].enumerated()), id: \.offset) { Text($0.element ?? "–").font(.system(.title, design: .rounded).weight(.bold)).monospacedDigit() } }
                        }
                        .frame(maxWidth: .infinity)
                        Text("\(vogn.lengde.map { "\($0) m" } ?? "–") · \(vogn.vekt.map { "\($0) t" } ?? "–") · brems \(vogn.bremseprosent.map { "\($0) %" } ?? "–") \(vogn.bremsegruppe ?? "") · sth \(vogn.sth.map(String.init) ?? "–")")
                            .font(.footnote).foregroundStyle(.secondary)
                    } header: { Text(tog.map { "Utregnet for \($0) – kontroller mot PDF-en" } ?? "Utregnet") }
                }
                Section("Tilsetningstid (T)") {
                    row(["Meter", "P-R", "G"], header: true)
                    ForEach(Array(ATCTabell.t.enumerated()), id: \.offset) { i, x in
                        row(["\(i == 0 ? 1 : ATCTabell.t[i - 1].0 + 1)–\(x.0)", ATCTabell.pad(x.1, 2), ATCTabell.pad(x.2, 2)])
                    }
                }
                Section("Retardasjon (R)") {
                    row(["Brems-%", "P-R", "G"], header: true)
                    ForEach(Array(ATCTabell.r.enumerated()), id: \.offset) { _, x in
                        row([x.0 == x.1 ? "\(x.0)" : "\(x.0)–\(x.1)", ATCTabell.pad(x.2, 3), x.3.map { ATCTabell.pad($0, 3) } ?? ""])
                    }
                }
                Section("Løslokomotiv") {
                    row(["Type", "Brutto", "Dyn.", "G", "P", "R", "%P", "%R"], header: true)
                    ForEach(Array(ATCTabell.los.enumerated()), id: \.offset) { _, x in
                        row([x.0, "\(x.1)", "\(x.2)", "\(x.3)", "\(x.4)", x.5.map(String.init) ?? "", "\(x.6)", x.7.map(String.init) ?? ""])
                    }
                }
                Section {
                    Text("Lengde: still inn hundremeter (1–100 m = 1 … 801–900 m = 9). Største hastighet: km/t ÷ 10 (10 = 01 … 120 = 12). CargoNet C-70-GEN-0001 rev. 13.1.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("ATC-tabell")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func row(_ cells: [String], header: Bool = false) -> some View {
        HStack(spacing: 6) {
            ForEach(Array(cells.enumerated()), id: \.offset) { i, c in
                Text(c)
                    .font(header ? .caption.weight(.semibold) : .body.monospacedDigit())
                    .foregroundStyle(header ? .secondary : .primary)
                    .frame(maxWidth: .infinity, alignment: i == 0 ? .leading : .trailing)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
        }
    }
}
