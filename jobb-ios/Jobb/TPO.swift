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
            let ramme = rader.filter(\.erRamme)
            if ramme.isEmpty {
                Text("Ramme: ingen").font(.subheadline).foregroundStyle(.secondary)
            } else {
                ForEach(ramme) { r in
                    HStack(alignment: .firstTextBaseline) {
                        Text("Ramme:").bold().foregroundStyle(.orange)
                        Text(r.navn).bold()
                        Spacer()
                        Text("\(r.start)–\(r.slutt)").monospacedDigit()
                    }
                }
            }
            Label("\(rader.count) på jobb", systemImage: "person.2")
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
        Section {
            NavigationLink {
                LedigeKalender(snap: s)
            } label: {
                HStack {
                    Label("Ledige tjenester", systemImage: "calendar.badge.plus")
                    Spacer()
                    Text("\(s.ledige.count) neste 31 dager").foregroundStyle(.secondary)
                }
            }
        } footer: {
            Text("Kalender med dine dagsverk, ledige tjenester og private avtaler fra Almanakk – og hva som krasjer.")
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


// MARK: - Kalender for ledige tjenester

enum TPOTime {
    static let tz = TimeZone(identifier: "Europe/Oslo")!
    static var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = tz; c.firstWeekday = 2; c.minimumDaysInFirstWeek = 4; return c }
    static func date(_ iso: String) -> Date? {
        let f = DateFormatter(); f.timeZone = tz; f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = iso.count > 16 ? "yyyy-MM-dd'T'HH:mm:ss" : "yyyy-MM-dd'T'HH:mm"
        return f.date(from: iso)
    }
    static func ymd(_ d: Date) -> String {
        let c = cal.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }
    static func hm(_ d: Date) -> String {
        let f = DateFormatter(); f.timeZone = tz; f.dateFormat = "HH:mm"; return f.string(from: d)
    }
}

/// Én ledig tjeneste vurdert mot dagsverkene dine og private avtaler.
struct LedigVurdering {
    enum Nivaa { case passer, advarsel, krasj }
    var nivaa: Nivaa
    var tekst: String
}

struct LedigeKalender: View {
    let snap: TPOSnapshot
    @State private var privat = PrivateCalendar.load()
    @State private var valgt = TPOFormat.today()

    private var mineDV: [(id: String, s: Date, e: Date)] {
        snap.mine.flatMap { d in d.dagsverk.compactMap { v in
            guard let s = TPOTime.date(v.start), let e = TPOTime.date(v.slutt) else { return nil }
            return (v.id, s, e)
        } }
    }

    func vurder(_ v: TPODagsverk) -> LedigVurdering {
        guard let s = TPOTime.date(v.start), let e = TPOTime.date(v.slutt) else { return .init(nivaa: .advarsel, tekst: "Ukjent tid") }
        for m in mineDV {
            if s < m.e && e > m.s { return .init(nivaa: .krasj, tekst: "Krasjer med dagsverk \(m.id)") }
        }
        for m in mineDV {
            let hvileFor = s.timeIntervalSince(m.e), hvileEtter = m.s.timeIntervalSince(e)
            if hvileFor >= 0 && hvileFor < 11 * 3600 { return .init(nivaa: .advarsel, tekst: String(format: "%.0f t hvile etter dagsverk %@", hvileFor / 3600, m.id)) }
            if hvileEtter >= 0 && hvileEtter < 11 * 3600 { return .init(nivaa: .advarsel, tekst: String(format: "%.0f t hvile før dagsverk %@", hvileEtter / 3600, m.id)) }
        }
        for p in privat?.visibleEvents ?? [] {
            if p.allDay {
                let pd = TPOTime.ymd(p.start)
                if pd == TPOTime.ymd(s) || pd == TPOTime.ymd(e) { return .init(nivaa: .advarsel, tekst: "Samme dag: \(p.title)") }
            } else if s < p.end && e > p.start {
                return .init(nivaa: .krasj, tekst: "Krasjer med \(p.title) \(TPOTime.hm(p.start))")
            }
        }
        return .init(nivaa: .passer, tekst: "Passer")
    }

    private var dager: [Date] {
        let cal = TPOTime.cal
        let today = cal.startOfDay(for: Date())
        let start = cal.date(from: cal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: today))!
        let end = cal.date(byAdding: .day, value: 32, to: today)!
        var d = start, out: [Date] = []
        while d < end || cal.component(.weekday, from: d) != 2 { out.append(d); d = cal.date(byAdding: .day, value: 1, to: d)! }
        return out
    }

    var body: some View {
        let cal = TPOTime.cal
        let weeks = stride(from: 0, to: dager.count, by: 7).map { Array(dager[$0..<min($0 + 7, dager.count)]) }
        ScrollView {
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    Text("Uke").frame(width: 30)
                    ForEach(["ma", "ti", "on", "to", "fr", "lø", "sø"], id: \.self) { Text($0).frame(maxWidth: .infinity) }
                }
                .font(.caption2.bold()).foregroundStyle(.secondary).padding(.vertical, 4)
                ForEach(weeks, id: \.first) { w in
                    HStack(spacing: 0) {
                        Text("\(cal.component(.weekOfYear, from: w[0]))").font(.caption2).foregroundStyle(.secondary).frame(width: 30)
                        ForEach(w, id: \.self) { d in dagCelle(d) }
                    }
                    Divider()
                }
            }
            .padding(.horizontal, 6)
            dagDetalj.padding(.horizontal, 12).padding(.top, 10)
            if privat == nil {
                Text("Fant ingen private avtaler. Åpne Almanakk én gang, så kan Jobb se kalenderen din.")
                    .font(.footnote).foregroundStyle(.secondary).padding()
            } else if let p = privat {
                Text("Private avtaler fra Almanakk, hentet \(TPOFormat.ago(p.updated)).")
                    .font(.footnote).foregroundStyle(.secondary).padding()
            }
        }
        .navigationTitle("Ledige tjenester")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { privat = PrivateCalendar.load() }
    }

    @ViewBuilder private func dagCelle(_ d: Date) -> some View {
        let key = TPOTime.ymd(d)
        let mine = snap.mine.first { $0.dato == key }
        let ledige = snap.ledige.filter { $0.start.hasPrefix(key) }
        let priv = (privat?.visibleEvents ?? []).filter { TPOTime.ymd($0.start) == key }
        let past = key < TPOFormat.today()
        Button { valgt = key } label: {
            VStack(spacing: 2) {
                Text("\(TPOTime.cal.component(.day, from: d))")
                    .font(.subheadline.weight(key == TPOFormat.today() ? .heavy : .regular))
                    .foregroundStyle(key == TPOFormat.today() ? Color.orange : Color.primary)
                if let v = mine?.dagsverk.first {
                    Text(v.id).font(.system(size: 9, weight: .bold)).lineLimit(1)
                        .padding(.horizontal, 3).background(Color.blue.opacity(0.25), in: RoundedRectangle(cornerRadius: 3))
                } else if mine?.fri == true {
                    Text("fri").font(.system(size: 9)).foregroundStyle(.secondary)
                } else { Text(" ").font(.system(size: 9)) }
                if !ledige.isEmpty {
                    let ok = ledige.contains { vurder($0).nivaa == .passer }
                    Text("\(ledige.count) ledig").font(.system(size: 9, weight: .bold)).lineLimit(1)
                        .padding(.horizontal, 3)
                        .background((ok ? Color.green : Color.gray).opacity(0.35), in: RoundedRectangle(cornerRadius: 3))
                } else { Text(" ").font(.system(size: 9)) }
                HStack(spacing: 2) {
                    ForEach(priv.prefix(3)) { e in Circle().fill(privat?.color(e.calendarKey) ?? .gray).frame(width: 5, height: 5) }
                }.frame(height: 5)
            }
            .frame(maxWidth: .infinity, minHeight: 62)
            .background(valgt == key ? Color.orange.opacity(0.15) : Color.clear, in: RoundedRectangle(cornerRadius: 8))
            .opacity(past ? 0.4 : 1)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private var dagDetalj: some View {
        let mine = snap.mine.first { $0.dato == valgt }
        let ledige = snap.ledige.filter { $0.start.hasPrefix(valgt) }
        let priv = (privat?.visibleEvents ?? []).filter { TPOTime.ymd($0.start) == valgt || ($0.allDay && TPOTime.ymd($0.start) <= valgt && TPOTime.ymd($0.end.addingTimeInterval(-1)) >= valgt) }
        VStack(alignment: .leading, spacing: 10) {
            Text(TPOFormat.dayLabel(valgt)).font(.title3.bold())
            if let m = mine {
                ForEach(m.dagsverk) { v in
                    Label("Ditt dagsverk \(v.id)  \(TPOFormat.hm(v.start))–\(TPOFormat.hm(v.slutt))", systemImage: "tram.fill").foregroundStyle(.blue)
                }
                if m.dagsverk.isEmpty { Label(m.fri ? "Fri" + (m.kode.isEmpty ? "" : " (\(m.kode))") : (m.kode.isEmpty ? m.type : m.kode), systemImage: "moon.zzz").foregroundStyle(.secondary) }
            }
            ForEach(priv) { e in
                HStack {
                    Circle().fill(privat?.color(e.calendarKey) ?? .gray).frame(width: 8, height: 8)
                    Text(e.title)
                    Spacer()
                    Text(e.allDay ? "hele dagen" : "\(TPOTime.hm(e.start))–\(TPOTime.hm(e.end))").foregroundStyle(.secondary).monospacedDigit()
                }
            }
            if ledige.isEmpty {
                Text("Ingen ledige tjenester denne dagen").foregroundStyle(.secondary)
            }
            ForEach(ledige) { v in
                let r = vurder(v)
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text("Ledig dagsverk \(v.id)").bold()
                        Spacer()
                        Text("\(v.fra) \(TPOFormat.hm(v.start))–\(v.til) \(TPOFormat.hm(v.slutt))").monospacedDigit()
                    }
                    if !v.oppgaver.isEmpty { Text(v.oppgaver.joined(separator: " · ")).font(.footnote).foregroundStyle(.secondary) }
                    Label(r.tekst, systemImage: r.nivaa == .passer ? "checkmark.circle.fill" : r.nivaa == .krasj ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                        .font(.footnote.bold())
                        .foregroundStyle(r.nivaa == .passer ? Color.green : r.nivaa == .krasj ? Color.red : Color.orange)
                }
                .padding(10)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
            }
            Text("Søk på ledige tjenester gjør du i TPO.").font(.footnote).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
