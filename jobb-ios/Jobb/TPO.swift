import SwiftUI
import WebKit

// MARK: - Data (lagret kopi fra TPO)

struct TPOSnapshot: Codable {
    var hentet: String
    var bruker: String
    var base: String
    var mine: [TPODag]
    var dagsliste: [String: [TPORad]]
    var ledige: [TPODagsverk]
    var varsler: Int

    var hentetDato: Date? { ISO8601DateFormatter.withFraction.date(from: hentet) ?? ISO8601DateFormatter().date(from: hentet) }
}

struct TPODag: Codable, Identifiable {
    var dato: String
    var type: String
    var kode: String
    var fri: Bool
    var dagsverk: [TPODagsverk]
    var id: String { dato }
}

struct TPODagsverk: Codable, Identifiable, Hashable {
    var id: String
    var start: String
    var slutt: String
    var fra: String
    var til: String
    var varighet: String
    var oppgaver: [String]
}

struct TPORad: Codable, Identifiable, Hashable {
    var dv: String
    var navn: String
    var start: String
    var slutt: String
    var oppgaver: String
    var materiell: String
    var id: String { dv + navn + start }
    var erRamme: Bool { oppgaver.range(of: "reserv|ramme", options: [.regularExpression, .caseInsensitive]) != nil }
}

extension ISO8601DateFormatter {
    static let withFraction: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f
    }()
}

enum TPOStore {
    private static var file: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("tpo.json")
    }
    static func load() -> TPOSnapshot? {
        guard let d = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(TPOSnapshot.self, from: d)
    }
    static func save(json: String) throws -> TPOSnapshot {
        let d = Data(json.utf8)
        let snap = try JSONDecoder().decode(TPOSnapshot.self, from: d)
        try d.write(to: file, options: .atomic)
        return snap
    }
    static var script: String? {
        let url = Bundle.main.url(forResource: "tpo-snapshot", withExtension: "js")
            ?? Bundle.main.url(forResource: "tpo-snapshot", withExtension: "js", subdirectory: "Scripts")
        return url.flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    }
}

// MARK: - Hjelpere for tid/dato

enum TPOFormat {
    static func hm(_ iso: String) -> String {
        // "2026-11-28T01:02:00" → "01:02"
        guard let t = iso.split(separator: "T").last else { return iso }
        return String(t.prefix(5))
    }
    static func today(_ offset: Int = 0) -> String {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "Europe/Oslo")!
        let d = cal.date(byAdding: .day, value: offset, to: Date())!
        let c = cal.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }
    static func dayLabel(_ ymd: String) -> String {
        if ymd == today() { return "I dag" }
        if ymd == today(1) { return "I morgen" }
        if ymd == today(-1) { return "I går" }
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.timeZone = TimeZone(identifier: "Europe/Oslo")
        guard let d = f.date(from: ymd) else { return ymd }
        let o = DateFormatter(); o.locale = Locale(identifier: "nb_NO"); o.dateFormat = "EEE d. MMM"
        o.timeZone = f.timeZone
        return o.string(from: d).capitalized
    }
    static func ago(_ date: Date?) -> String {
        guard let date else { return "ukjent" }
        let f = DateFormatter(); f.locale = Locale(identifier: "nb_NO"); f.timeZone = TimeZone(identifier: "Europe/Oslo")
        f.dateFormat = Calendar.current.isDateInToday(date) ? "'i dag kl.' HH:mm" : "d. MMM 'kl.' HH:mm"
        return f.string(from: date)
    }
}

// MARK: - Visning

/// TPO-fanen: viser den lagrede kopien. TPO logger deg ut etter få minutter, så appen
/// henter alt den trenger med én gang du er innlogget, og viser det resten av dagen.
struct TPOPage: View {
    @ObservedObject var store: WebStore
    @State private var showLogin = false
    @State private var dag = TPOFormat.today()
    @State private var sok = ""

    var body: some View {
        NavigationStack {
            List {
                if let s = store.tpo {
                    Section {
                        HStack {
                            Image(systemName: "clock.arrow.circlepath")
                            Text("Hentet \(TPOFormat.ago(s.hentetDato))")
                            Spacer()
                            if s.varsler > 0 { Text("\(s.varsler) varsler").foregroundStyle(.orange) }
                        }
                        .font(.footnote)
                        .foregroundStyle(isOld(s) ? Color.orange : Color.secondary)
                    }
                    mineSection(s)
                    dagslisteSection(s)
                    ledigeSection(s)
                    kommendeSection(s)
                } else {
                    Section {
                        Text("Ingen data fra TPO ennå. Logg inn én gang, så henter appen dagsverk, hvem som er på jobb, ledige tjenester og varsler, og husker det resten av dagen.")
                        Button("Logg inn i TPO") { showLogin = true }
                    }
                }
                if !store.tpoStatus.isEmpty {
                    Section { Text(store.tpoStatus).font(.footnote).foregroundStyle(.secondary) }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("TPO")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showLogin = true } label: { Label("Oppdater fra TPO", systemImage: "arrow.clockwise") }
                }
            }
            .sheet(isPresented: $showLogin) {
                NavigationStack {
                    WebViewHost(webView: store.view(for: .tpo))
                        .navigationTitle("TPO")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) { Button("Lukk") { showLogin = false } }
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Hent nå") { store.refreshTPO(force: true) }
                            }
                        }
                        .safeAreaInset(edge: .bottom) {
                            if !store.tpoStatus.isEmpty {
                                Text(store.tpoStatus).font(.footnote).padding(8).frame(maxWidth: .infinity).background(.bar)
                            }
                        }
                }
                .onAppear { store.refreshTPO(force: true) }
            }
            .onChange(of: store.tpoFetchedAt) { _, _ in showLogin = false }
        }
    }

    private func isOld(_ s: TPOSnapshot) -> Bool {
        guard let d = s.hentetDato else { return true }
        return Date().timeIntervalSince(d) > 12 * 3600
    }

    @ViewBuilder private func mineSection(_ s: TPOSnapshot) -> some View {
        let dager = s.mine.filter { $0.dato == TPOFormat.today() || $0.dato == TPOFormat.today(1) }
        Section("Mine dagsverk") {
            ForEach(dager) { d in
                VStack(alignment: .leading, spacing: 3) {
                    Text(TPOFormat.dayLabel(d.dato)).font(.caption).foregroundStyle(.secondary)
                    if d.dagsverk.isEmpty {
                        Text(d.fri ? "Fri" + (d.kode.isEmpty ? "" : " (\(d.kode))") : (d.kode.isEmpty ? d.type : d.kode))
                    }
                    ForEach(d.dagsverk) { v in
                        HStack {
                            Text("Dagsverk \(v.id)").bold()
                            Spacer()
                            Text("\(v.fra) \(TPOFormat.hm(v.start)) – \(v.til) \(TPOFormat.hm(v.slutt))").monospacedDigit()
                        }
                        if !v.oppgaver.isEmpty {
                            Text(v.oppgaver.joined(separator: " · ")).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private func dagslisteSection(_ s: TPOSnapshot) -> some View {
        let dager = s.dagsliste.keys.sorted()
        let rader = (s.dagsliste[dag] ?? s.dagsliste[dager.first ?? ""] ?? [])
        let q = sok.trimmingCharacters(in: .whitespaces).lowercased()
        let vis = q.isEmpty ? rader : rader.filter { ($0.navn + " " + $0.dv + " " + $0.oppgaver + " " + $0.materiell).lowercased().contains(q) }
        Section {
            if dager.count > 1 {
                Picker("Dag", selection: $dag) {
                    ForEach(dager, id: \.self) { Text(TPOFormat.dayLabel($0)).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            HStack {
                Label("\(rader.count) på jobb", systemImage: "person.2")
                Spacer()
                Label("Ramme \(rader.filter(\.erRamme).count)", systemImage: "person.badge.clock")
            }
            .font(.footnote).foregroundStyle(.secondary)
            TextField("Søk navn, lok, tog …", text: $sok)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            ForEach(vis) { r in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(r.navn).bold().lineLimit(1)
                        if r.erRamme { Text("Ramme").font(.caption2.bold()).padding(.horizontal, 5).background(Color.orange.opacity(0.25), in: Capsule()) }
                        Spacer()
                        Text("\(r.start)–\(r.slutt)").monospacedDigit().foregroundStyle(.secondary)
                    }
                    Text(r.oppgaver).font(.footnote).foregroundStyle(.secondary).lineLimit(3)
                    HStack {
                        Text("Dv \(r.dv)").font(.caption).foregroundStyle(.secondary)
                        if !r.materiell.isEmpty { Text(r.materiell).font(.caption.bold()) }
                    }
                }
            }
        } header: {
            Text("På jobb – \(s.base)")
        }
    }

    @ViewBuilder private func ledigeSection(_ s: TPOSnapshot) -> some View {
        Section("Ledige tjenester (\(s.ledige.count))") {
            if s.ledige.isEmpty { Text("Ingen ledige tjenester neste 7 dager").foregroundStyle(.secondary) }
            ForEach(s.ledige) { v in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text("\(TPOFormat.dayLabel(String(v.start.prefix(10)))) · Dv \(v.id)").bold()
                        Spacer()
                        Text("\(TPOFormat.hm(v.start))–\(TPOFormat.hm(v.slutt))").monospacedDigit()
                    }
                    if !v.oppgaver.isEmpty { Text(v.oppgaver.joined(separator: " · ")).font(.footnote).foregroundStyle(.secondary) }
                }
            }
        }
    }

    @ViewBuilder private func kommendeSection(_ s: TPOSnapshot) -> some View {
        let fra = TPOFormat.today(2)
        Section("Kommende") {
            ForEach(s.mine.filter { $0.dato >= fra }.prefix(30)) { d in
                HStack {
                    Text(TPOFormat.dayLabel(d.dato)).frame(width: 96, alignment: .leading)
                    if let v = d.dagsverk.first {
                        Text("Dv \(v.id)").bold()
                        Spacer()
                        Text("\(TPOFormat.hm(v.start))–\(TPOFormat.hm(v.slutt))").monospacedDigit().foregroundStyle(.secondary)
                    } else {
                        Text(d.fri ? (d.kode.isEmpty ? "Fri" : d.kode) : (d.kode.isEmpty ? d.type : d.kode)).foregroundStyle(.secondary)
                        Spacer()
                    }
                }
                .font(.subheadline)
            }
        }
    }
}
