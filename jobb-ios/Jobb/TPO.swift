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
    var varselListe: [[String: String]]?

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
        try d.write(to: file, options: [.atomic, .completeFileProtectionUnlessOpen])
        Personvern.beskytt(file)
        return snap
    }

    static func clear() { try? FileManager.default.removeItem(at: file) }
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
                        // Trykk for å logge inn på nytt og hente ferske data
                        Button { showLogin = true } label: {
                            HStack {
                                Image(systemName: "clock.arrow.circlepath")
                                Text("Hentet \(TPOFormat.ago(s.hentetDato))")
                                Spacer()
                                Text(isOld(s) ? "Hent nå" : "Oppdater").bold()
                                Image(systemName: "chevron.right").font(.caption)
                            }
                            .font(.footnote)
                            .foregroundStyle(isOld(s) ? Color.orange : Color.secondary)
                        }
                    }
                    avvikSection(s)
                    varselSection(s)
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

    @State private var settNaa = Set<String>()
    private func merk(_ a: String) {
        TPOAvvik.markerSett(a)
        withAnimation { _ = settNaa.insert(a) }
    }

    private func isOld(_ s: TPOSnapshot) -> Bool {
        guard let d = s.hentetDato else { return true }
        return Date().timeIntervalSince(d) > 12 * 3600
    }

    @ViewBuilder private func avvikSection(_ s: TPOSnapshot) -> some View {
        let avvik = TPOAvvik.finn(s, PrivateCalendar.load()).filter { !settNaa.contains($0) }
        if !avvik.isEmpty {
            Section {
                ForEach(avvik, id: \.self) { a in
                    HStack(alignment: .firstTextBaseline) {
                        Label(a, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.subheadline)
                        Spacer(minLength: 4)
                        Button("Sett") { merk(a) }.buttonStyle(.bordered).controlSize(.small)
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button { merk(a) } label: { Label("Sett", systemImage: "checkmark") }.tint(.green)
                    }
                }
            } header: {
                Text("Endret i TPO – stemmer ikke med jobbkalenderen")
            } footer: {
                Text("Trykk Sett (eller sveip) når du har sett et avvik, så forsvinner det.")
            }
        }
    }

    @ViewBuilder private func varselSection(_ s: TPOSnapshot) -> some View {
        let liste = (s.varselListe ?? []).map(TPOVarsel.fra)
        if !liste.isEmpty {
            Section("Varsler og henvendelser") {
                ForEach(liste.prefix(15)) { v in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            if let st = v.status {
                                Text(st).font(.caption.bold()).padding(.horizontal, 6).padding(.vertical, 1)
                                    .background((st == "Innvilget" ? Color.green : Color.red).opacity(0.25), in: Capsule())
                            }
                            Spacer()
                            Text(v.dato).font(.caption).foregroundStyle(.secondary)
                        }
                        Text(v.tekst).font(.subheadline)
                    }
                }
            }
        }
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
        let privat = PrivateCalendar.load()
        let kommende = s.ledige.filter { $0.start >= TPOFormat.today() }.sorted { $0.start < $1.start }
        Section {
            ForEach(kommende.prefix(8)) { v in
                let r = LedigeKalender.vurder(v, snap: s, privat: privat)
                HStack {
                    Image(systemName: r.nivaa == .passer ? "checkmark.circle.fill" : r.nivaa == .krasj ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(r.nivaa == .passer ? Color.green : r.nivaa == .krasj ? Color.red : Color.orange)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("\(TPOFormat.dayLabel(String(v.start.prefix(10)))) · dv \(v.id)").font(.subheadline.bold())
                        Text("\(v.fra) \(TPOFormat.hm(v.start))–\(v.til) \(TPOFormat.hm(v.slutt)) · \(r.tekst)").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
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
    @State private var visDag = false
    @State private var visKalendere = false
    /// Kalendere du har slått av (nøkkel fra Almanakk, eller «dagsverk» / «ledige»)
    @AppStorage("kal.skjult") private var skjultRaw = ""
    private var skjult: Set<String> { Set(skjultRaw.split(separator: "\n").map(String.init)) }
    private func sett(_ key: String, vis: Bool) {
        var s = skjult
        if vis { s.remove(key) } else { s.insert(key) }
        skjultRaw = s.sorted().joined(separator: "\n")
    }

    func vurder(_ v: TPODagsverk) -> LedigVurdering { Self.vurder(v, snap: snap, privat: privat) }

    static func vurder(_ v: TPODagsverk, snap: TPOSnapshot, privat: PrivateCalendar?) -> LedigVurdering {
        let mineDV: [(id: String, s: Date, e: Date)] = snap.mine.flatMap { d in d.dagsverk.compactMap { v in
            guard let s = TPOTime.date(v.start), let e = TPOTime.date(v.slutt) else { return nil }
            return (v.id, s, e)
        } }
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

    /// Det som står på en dag i kalenderen
    private func items(_ day: Date) -> [JKItem] {
        let key = TPOTime.ymd(day)
        let cal = JK.cal
        let dayStart = cal.startOfDay(for: day), dayEnd = JK.add(.day, 1, dayStart)
        var out: [JKItem] = []
        let skjult = self.skjult
        for e in privat?.visibleEvents ?? [] where e.start < dayEnd && e.end > dayStart && !skjult.contains(e.calendarKey) {
            if !e.allDay && e.end.timeIntervalSince(e.start) < 20 * 3600 && TPOTime.ymd(e.start) != key { continue }
            out.append(JKItem(id: "p-" + e.id, title: e.title, start: e.start, end: e.end, allDay: e.allDay,
                              color: privat?.color(e.calendarKey) ?? .gray, kind: .privat))
        }
        if !skjult.contains("dagsverk"), let m = snap.mine.first(where: { $0.dato == key }) {
            for v in m.dagsverk {
                guard let s = TPOTime.date(v.start), let e = TPOTime.date(v.slutt) else { continue }
                out.append(JKItem(id: "dv-\(v.id)-\(v.start)", title: "Dv \(v.id) \(TPOTime.hm(s))", start: s, end: e, allDay: false,
                                  color: Color(red: 0.0, green: 0.55, blue: 0.75), kind: .dagsverk))
            }
        }
        let ledige = snap.ledige.filter { $0.start.hasPrefix(key) }
        if !ledige.isEmpty && !skjult.contains("ledige") {
            let ok = ledige.contains { vurder($0).nivaa == .passer }
            out.append(JKItem(id: "l-" + key, title: "\(ledige.count) ledig", start: dayStart.addingTimeInterval(12 * 3600), end: dayStart.addingTimeInterval(13 * 3600),
                              allDay: false, color: ok ? .green : .gray, kind: .ledig))
        }
        return out.sorted { ($0.kind == .dagsverk ? 0 : $0.kind == .ledig ? 1 : 2, $0.start) < ($1.kind == .dagsverk ? 0 : $1.kind == .ledig ? 1 : 2, $1.start) }
    }

    var body: some View {
        JKMonthView(items: items) { d in valgt = TPOTime.ymd(d); visDag = true }
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { privat = PrivateCalendar.load() }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { visKalendere = true } label: { Label("Kalendere", systemImage: "calendar") }
                }
            }
            .sheet(isPresented: $visKalendere) {
                NavigationStack {
                    List {
                        Section("Fra TPO") {
                            Toggle(isOn: Binding(get: { !skjult.contains("dagsverk") }, set: { sett("dagsverk", vis: $0) })) {
                                Label { Text("Dine dagsverk") } icon: { Circle().fill(Color(red: 0.0, green: 0.55, blue: 0.75)).frame(width: 12, height: 12) }
                            }
                            Toggle(isOn: Binding(get: { !skjult.contains("ledige") }, set: { sett("ledige", vis: $0) })) {
                                Label { Text("Ledige tjenester") } icon: { Circle().fill(Color.green).frame(width: 12, height: 12) }
                            }
                        }
                        if let p = privat {
                            Section("Fra Almanakk") {
                                ForEach(p.calendars, id: \.key) { c in
                                    Toggle(isOn: Binding(get: { !skjult.contains(c.key) }, set: { sett(c.key, vis: $0) })) {
                                        Label { Text(c.name) } icon: { Circle().fill(p.color(c.key)).frame(width: 12, height: 12) }
                                    }
                                }
                            }
                        }
                    }
                    .navigationTitle("Kalendere")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Ferdig") { visKalendere = false } } }
                }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
            .sheet(isPresented: $visDag) {
                NavigationStack {
                    ScrollView {
                        dagDetalj.padding(.horizontal, 16).padding(.top, 8)
                        if privat == nil {
                            Text("Fant ingen private avtaler. Åpne Almanakk én gang, så kan Jobb se kalenderen din.")
                                .font(.footnote).foregroundStyle(.secondary).padding()
                        } else if let p = privat {
                            Text("Private avtaler fra Almanakk, hentet \(TPOFormat.ago(p.updated)).")
                                .font(.footnote).foregroundStyle(.secondary).padding()
                        }
                    }
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Ferdig") { visDag = false } } }
                }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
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


// MARK: - Varsler fra TPO (henvendelser o.l.)

struct TPOVarsel: Identifiable {
    var id: String
    var tekst: String
    var dato: String
    var status: String?   // «Innvilget» / «Avslått»

    static func fra(_ felt: [String: String]) -> TPOVarsel {
        func finn(_ re: String) -> String? { felt.first { $0.key.range(of: re, options: [.regularExpression, .caseInsensitive]) != nil }?.value }
        let tekst = finn("title|subject|message|text|descr|content|body") ?? felt.values.max(by: { $0.count < $1.count }) ?? ""
        let dato = finn("date|time|created") ?? ""
        let alt = felt.values.joined(separator: " ")
        let status = alt.range(of: "avsl[aå]tt|avvist|rejected|denied", options: [.regularExpression, .caseInsensitive]) != nil ? "Avslått"
            : alt.range(of: "innvilget|godkjent|approved|granted|accepted", options: [.regularExpression, .caseInsensitive]) != nil ? "Innvilget" : nil
        return TPOVarsel(id: felt.sorted { $0.key < $1.key }.map { $0.value }.joined(separator: "|"), tekst: tekst, dato: dato, status: status)
    }
}

// MARK: - Avvik mellom TPO og jobbkalenderen

enum TPOAvvik {
    /// Slakk for tider: under dette regnes som likt (09:53 mot 10:00 er det samme for et menneske)
    static let slakk: TimeInterval = 20 * 60
    static let settKey = "tpo.avvik.sett"

    /// Avvik du har krysset av som sett, vises ikke lenger
    static var sett: Set<String> { Set(UserDefaults.standard.stringArray(forKey: settKey) ?? []) }
    static func markerSett(_ a: String) {
        var s = sett; s.insert(a)
        UserDefaults.standard.set(Array(s), forKey: settKey)
    }

    /// Sammenligner dagsverkene i TPO med jobbkalenderen (kalenderen fra Almanakk med «jobb» i navnet)
    /// for dagene Almanakk har hentet. Gir én linje per dag som ikke stemmer.
    /// Et delt dagsverk ligger i kalenderen som én lang hendelse (f.eks. «Kristiansand» fra
    /// avreise til hjemkomst) – den regnes som riktig for alle dagsverkene den dekker.
    static func finn(_ snap: TPOSnapshot, _ privat: PrivateCalendar?, medSett: Bool = false) -> [String] {
        guard let p = privat else { return [] }
        let jobbKeys = Set(p.calendars.filter { $0.name.range(of: "jobb", options: .caseInsensitive) != nil }.map(\.key))
        guard !jobbKeys.isEmpty else { return [] }
        // Samme hendelse kan ligge flere ganger (flere kalendere): fjern like
        var seen = Set<String>()
        let jobb = p.events.filter { jobbKeys.contains($0.calendarKey) && !$0.allDay }.filter {
            seen.insert("\($0.title)|\($0.start.timeIntervalSince1970)|\($0.end.timeIntervalSince1970)").inserted
        }
        guard let sisteDag = p.events.map(\.start).max() else { return [] }
        let fra = TPOFormat.today(), til = TPOTime.ymd(sisteDag)
        let lang: (PrivateCalendar.Event) -> Bool = { $0.end.timeIntervalSince($0.start) >= 12 * 3600 }
        var ut: [String] = []
        for d in snap.mine where d.dato >= fra && d.dato <= til {
            let startPaaDagen = jobb.filter { TPOTime.ymd($0.start) == d.dato }.sorted { $0.start < $1.start }
            let dv = d.dagsverk.compactMap { v -> (TPODagsverk, Date, Date)? in
                guard let s = TPOTime.date(v.start), let e = TPOTime.date(v.slutt) else { return nil }
                return (v, s, e)
            }
            let dag = TPOFormat.dayLabel(d.dato)
            let txt: ([PrivateCalendar.Event]) -> String = { $0.map { "\($0.title) \(TPOTime.hm($0.start))–\(TPOTime.hm($0.end))" }.joined(separator: ", ") }
            if dv.isEmpty {
                if !startPaaDagen.isEmpty {
                    let tpo = d.fri ? "fri" + (d.kode.isEmpty ? "" : " (\(d.kode))") : (d.kode.isEmpty ? d.type : d.kode)
                    ut.append("\(dag): TPO sier \(tpo), kalenderen har \(txt(startPaaDagen))")
                }
                continue
            }
            for (v, s, e) in dv {
                let overlapper = jobb.filter { $0.start < e && $0.end > s }
                let stemmer = overlapper.contains { lang($0) }   // delt dagsverk som én lang hendelse
                    || overlapper.contains { abs($0.start.timeIntervalSince(s)) <= slakk && abs($0.end.timeIntervalSince(e)) <= slakk }
                if stemmer { continue }
                if overlapper.isEmpty {
                    ut.append("\(dag): ny tjeneste i TPO – dagsverk \(v.id) \(TPOTime.hm(s))–\(TPOTime.hm(e)) (ikke i kalenderen)")
                } else {
                    ut.append("\(dag): dagsverk \(v.id) er \(TPOTime.hm(s))–\(TPOTime.hm(e)) i TPO, kalenderen har \(txt(overlapper))")
                }
            }
        }
        if medSett { return ut }
        let sett = Self.sett
        return ut.filter { !sett.contains($0) }
    }
}
