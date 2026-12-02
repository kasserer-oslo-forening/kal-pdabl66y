import SwiftUI
import Charts

// MARK: - Kalender

struct KalenderView: View {
    @EnvironmentObject var data: MacData

    var body: some View {
        let dager = Dictionary(grouping: data.hendelser) { Calendar.current.startOfDay(for: max($0.start, Calendar.current.startOfDay(for: Date()))) }
        List {
            if data.kalenderTilgang == false {
                ContentUnavailableView {
                    Label("Ingen tilgang til kalenderen", systemImage: "calendar.badge.exclamationmark")
                } description: {
                    Text("Gi Hjem tilgang i Systeminnstillinger → Personvern og sikkerhet → Kalendere.")
                } actions: {
                    Button("Åpne Systeminnstillinger") {
                        if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") { NSWorkspace.shared.open(u) }
                    }
                }
            } else if data.hendelser.isEmpty {
                ContentUnavailableView("Ingenting de neste sju dagene", systemImage: "calendar")
            }
            ForEach(dager.keys.sorted(), id: \.self) { dag in
                Section(Calendar.current.isDateInToday(dag) ? "I dag" : Calendar.current.isDateInTomorrow(dag) ? "I morgen" : Dato.overskrift(dag)) {
                    ForEach(dager[dag] ?? []) { h in
                        HStack(alignment: .top, spacing: 10) {
                            RoundedRectangle(cornerRadius: 2).fill(h.farge).frame(width: 4)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(h.tittel).font(.body.weight(.medium))
                                Text(h.heldag ? "Hele dagen · \(h.kalender)"
                                     : "\(h.start.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute().locale(Dato.norsk)))–\(h.slutt.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute().locale(Dato.norsk))) · \(h.kalender)")
                                    .font(.callout).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
        }
        .listStyle(.inset)
        .navigationTitle("Kalender")
        .navigationSubtitle("Neste sju dager")
    }
}

// MARK: - Gjøremål

struct OppgaveRad: View {
    @EnvironmentObject var data: MacData
    var o: Oppgave
    var body: some View {
        HStack {
            Toggle(isOn: Binding(get: { false }, set: { if $0 { Task { await data.fullfor(o) } } })) { Text(o.t) }
                .toggleStyle(.checkbox)
            Spacer()
            if let d = o.d {
                Text(Dato.fristTekst(d)).font(.callout).foregroundStyle(d <= Dato.idag ? Color.red : Color.secondary)
            }
        }
        .contextMenu {
            Button("Gjort") { Task { await data.fullfor(o) } }
            if data.festede.ids.contains(o.id) {
                Button("Ta bort fra huben") { Task { await data.fest(o.id, false) } }
            }
        }
    }
}

struct GjoremalView: View {
    @EnvironmentObject var data: MacData
    @State private var visFest = false

    var body: some View {
        List {
            if data.oppgaver.isEmpty {
                ContentUnavailableView("Ingen gjøremål på huben nå", systemImage: "checkmark.circle",
                                       description: Text("Hjem-oppgaver med frist i dag og oppgaver du fester, vises her. Krysser du av, krysses de av i gjørelista."))
            }
            ForEach(data.oppgaver) { OppgaveRad(o: $0) }
        }
        .listStyle(.inset)
        .navigationTitle("Gjøremål")
        .toolbar {
            ToolbarItem {
                Button { visFest = true } label: { Label("Fest oppgaver", systemImage: "pin") }
                    .help("Velg oppgaver fra gjørelista som skal vises på huben")
            }
        }
        .sheet(isPresented: $visFest) { FestArk() }
    }
}

struct FestArk: View {
    @EnvironmentObject var data: MacData
    @Environment(\.dismiss) private var dismiss
    @State private var alle: [Oppgave] = []
    @State private var sok = ""
    @State private var henter = true

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Oppgaver på huben").font(.title2.bold())
            Toggle("Vis hjem-oppgaver med frist i dag", isOn: Binding(get: { data.festede.hjem != false },
                                                                       set: { v in Task { await data.visHjemOppgaver(v) } }))
            TextField("Søk i åpne oppgaver", text: $sok).textFieldStyle(.roundedBorder)
            List {
                if henter { ProgressView() }
                ForEach(filtrert) { o in
                    Toggle(isOn: Binding(get: { data.festede.ids.contains(o.id) }, set: { v in Task { await data.fest(o.id, v) } })) {
                        VStack(alignment: .leading) {
                            Text(o.t)
                            Text([o.p, o.d.map { Dato.fristTekst($0) }].compactMap { $0 }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .toggleStyle(.checkbox)
                }
            }
            .frame(minHeight: 320)
            HStack { Spacer(); Button("Ferdig") { dismiss() }.keyboardShortcut(.defaultAction) }
        }
        .padding(22)
        .frame(width: 520, height: 560)
        .task { alle = await data.alleApneOppgaver(); henter = false }
    }

    private var filtrert: [Oppgave] {
        let q = sok.lowercased()
        return alle.filter { q.isEmpty || $0.t.lowercased().contains(q) }
            .sorted { (data.festede.ids.contains($0.id) ? 0 : 1) < (data.festede.ids.contains($1.id) ? 0 : 1) }
    }
}

// MARK: - Sparing

struct SparingGraf: View {
    var historikk: [SparingData.Punkt]
    var detaljert = false
    var body: some View {
        Chart(historikk) { p in
            AreaMark(x: .value("Dato", p.dag), y: .value("Kroner", p.sum))
                .foregroundStyle(.green.gradient.opacity(0.25))
                .interpolationMethod(.monotone)
            LineMark(x: .value("Dato", p.dag), y: .value("Kroner", p.sum))
                .foregroundStyle(.green)
                .interpolationMethod(.monotone)
        }
        .chartYScale(domain: .automatic(includesZero: false))
        .chartXAxis(detaljert ? .automatic : .hidden)
        .chartYAxis(detaljert ? .automatic : .hidden)
        .environment(\.locale, Dato.norsk)
    }
}

struct MalRad: View {
    @EnvironmentObject var data: MacData
    var mal: Sparemal

    var body: some View {
        let naa = data.saldo(mal.konto)
        let mnd = data.trend(mal.konto)
        let v = vurdering(naa: naa, mnd: mnd)
        let tekst = v.0, iRute = v.1
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(mal.navn.isEmpty ? "Mål" : mal.navn).fontWeight(.semibold)
                Spacer()
                Text("\(Penger.kort(naa)) av \(Penger.kort(mal.belop))").foregroundStyle(.secondary).monospacedDigit()
            }
            ProgressView(value: min(1, max(0, naa / max(mal.belop, 1))))
                .tint(iRute ? .green : .orange)
            Text(tekst).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func vurdering(naa: Double, mnd: Double) -> (String, Bool) {
        if naa >= mal.belop { return ("Nådd! 🎉", true) }
        if let d = mal.dato, let slutt = Dato.fraDag(d) {
            let igjen = max(0.01, slutt.timeIntervalSinceNow / 86400 / 30.44)
            let trengs = (mal.belop - naa) / igjen
            let ok = mnd >= trengs
            return ((ok ? "I rute" : "Bak skjema") + " · trenger \(Penger.kort(trengs))/mnd, sparer \(Penger.kort(max(0, mnd)))/mnd · innen \(Dato.fristTekst(d))", ok)
        }
        if mnd > 0 {
            let naar = Date().addingTimeInterval((mal.belop - naa) / mnd * 30.44 * 86400)
            return ("Nås ca. " + naar.formatted(.dateTime.month(.wide).year().locale(Dato.norsk)), true)
        }
        return ("Ingen økning de siste tre månedene", false)
    }
}

struct SparingView: View {
    @EnvironmentObject var data: MacData
    @State private var redigerer: Sparemal?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                switch data.sparing {
                case .klar(let s):
                    let mnd = s.historikk.count > 4 ? s.total - s.historikk[s.historikk.count - 5].sum : 0
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Penger.kr(s.total)).font(.system(size: 40, weight: .bold)).monospacedDigit()
                        Text("Sparekontoene · \(mnd >= 0 ? "+" : "")\(Penger.kort(mnd)) siste måned")
                            .foregroundStyle(mnd >= 0 ? Color.green : Color.red)
                    }
                    GroupBox("Siste år") { SparingGraf(historikk: s.historikk, detaljert: true).frame(height: 240).padding(6) }
                    GroupBox("Kontoer") {
                        ForEach(s.kontoer) { k in
                            HStack { Text(k.navn); Spacer(); Text(Penger.kr(k.saldo)).monospacedDigit().fontWeight(.semibold) }
                                .padding(.vertical, 3)
                        }
                        .padding(6)
                    }
                    GroupBox {
                        VStack(alignment: .leading, spacing: 14) {
                            if data.sparemal.isEmpty {
                                Text("Ingen sparemål ennå. Med en dato viser Hjem om dere er i rute, regnet ut fra hvor mye kontoen har økt de siste tre månedene.")
                                    .foregroundStyle(.secondary)
                            }
                            ForEach(data.sparemal) { m in
                                MalRad(mal: m)
                                    .contentShape(Rectangle())
                                    .onTapGesture(count: 2) { redigerer = m }
                                    .contextMenu {
                                        Button("Endre …") { redigerer = m }
                                        Button("Slett", role: .destructive) { Task { await data.lagreSparemal(data.sparemal.filter { $0.id != m.id }) } }
                                    }
                            }
                        }
                        .padding(6)
                    } label: {
                        HStack {
                            Text("Sparemål")
                            Spacer()
                            Button { redigerer = Sparemal(konto: "alle") } label: { Label("Nytt sparemål", systemImage: "plus") }
                                .buttonStyle(.borderless)
                        }
                    }
                case .feil(let f):
                    ContentUnavailableView("Fikk ikke hentet sparingen", systemImage: "exclamationmark.triangle", description: Text(f))
                default:
                    ProgressView().frame(maxWidth: .infinity)
                }
            }
            .padding(20)
        }
        .navigationTitle("Sparing")
        .navigationSubtitle("Bare sparekontoene")
        .sheet(item: $redigerer) { m in MalArk(mal: m) }
    }
}

struct MalArk: View {
    @EnvironmentObject var data: MacData
    @Environment(\.dismiss) private var dismiss
    @State var mal: Sparemal
    @State private var harDato = false
    @State private var dato = Date().addingTimeInterval(180 * 86400)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(data.sparemal.contains { $0.id == mal.id } ? "Endre sparemål" : "Nytt sparemål").font(.title2.bold())
            Form {
                TextField("Navn", text: $mal.navn, prompt: Text("F.eks. Platting"))
                Picker("Konto", selection: $mal.konto) {
                    Text("Alle sparekontoene").tag("alle")
                    if case .klar(let s) = data.sparing { ForEach(s.kontoer) { Text($0.navn).tag($0.id) } }
                }
                TextField("Målbeløp (kr)", value: $mal.belop, format: .number.locale(Dato.norsk))
                Toggle("Har en dato", isOn: $harDato)
                if harDato { DatePicker("Innen", selection: $dato, displayedComponents: .date).environment(\.locale, Dato.norsk) }
            }
            HStack {
                Button("Avbryt") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Lagre") {
                    mal.dato = harDato ? Dato.dag(dato) : nil
                    var l = data.sparemal
                    if let i = l.firstIndex(where: { $0.id == mal.id }) { l[i] = mal } else { l.append(mal) }
                    Task { await data.lagreSparemal(l) }
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(mal.belop <= 0)
            }
        }
        .padding(22)
        .frame(width: 440)
        .onAppear {
            if let d = mal.dato, let x = Dato.fraDag(d) { harDato = true; dato = x }
        }
    }
}

// MARK: - Julegaver

struct JulegaverView: View {
    @EnvironmentObject var data: MacData
    var body: some View {
        Group {
            switch data.jul {
            case .klar(let l):
                let kjopt = l.filter(\.kjopt).count
                List {
                    Section {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("\(kjopt) av \(l.count) kjøpt").font(.title3.weight(.semibold))
                            ProgressView(value: l.isEmpty ? 0 : Double(kjopt) / Double(l.count)).tint(.green)
                        }
                        .padding(.vertical, 4)
                    }
                    ForEach(grupper(l), id: \.0) { g in
                        Section(g.0) {
                            ForEach(g.1) { r in
                                Toggle(isOn: Binding(get: { r.kjopt }, set: { v in Task { await data.julKjopt(r, v) } })) {
                                    HStack {
                                        Text(r.navn)
                                        if !r.gave.isEmpty { Text("· \(r.gave)").foregroundStyle(.secondary) }
                                    }
                                }
                                .toggleStyle(.checkbox)
                            }
                        }
                    }
                }
                .listStyle(.inset)
            case .ikkeOppsatt:
                ContentUnavailableView("Julegavearket er ikke koblet til", systemImage: "gift",
                                       description: Text("Følg oppskriften «julegaveark-oppsett.txt» (Apps Script og to nøkler i Supabase)."))
            case .feil(let f):
                ContentUnavailableView("Fikk ikke hentet julegavearket", systemImage: "exclamationmark.triangle", description: Text(f))
            case .henter:
                ProgressView()
            }
        }
        .navigationTitle("Julegaver")
        .navigationSubtitle("Elisabeths ark – avkrysning går begge veier")
    }

    private func grupper(_ l: [JulegaveRad]) -> [(String, [JulegaveRad])] {
        var orden: [String] = []
        for r in l where !orden.contains(r.gruppe) { orden.append(r.gruppe) }
        return orden.map { g in (g, l.filter { $0.gruppe == g }.sorted { !$0.kjopt && $1.kjopt }) }
    }
}

// MARK: - Huset (Home Assistant)

struct HusetView: View {
    @EnvironmentObject var data: MacData
    @State private var volum: Double = 0.3

    var body: some View {
        Group {
            switch data.ha {
            case .klar:
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        lysBoks
                        HStack(alignment: .top, spacing: 18) {
                            stovsugerBoks
                            teslaBoks
                        }
                        musikkBoks
                        lydbokBoks
                    }
                    .padding(20)
                }
            case .ikkeOppsatt:
                ContentUnavailableView("Home Assistant er ikke koblet til", systemImage: "house",
                                       description: Text("Legg inn HA_URL og HA_TOKEN i Supabase."))
            case .feil(let f):
                ContentUnavailableView("Får ikke kontakt med Home Assistant", systemImage: "wifi.exclamationmark", description: Text(f))
            case .henter:
                ProgressView()
            }
        }
        .navigationTitle("Huset")
    }

    private var lysBoks: some View {
        GroupBox {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 10)], spacing: 10) {
                ForEach(data.lys) { x in
                    Button { Task { await data.veksleLys(x) } } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            Image(systemName: x.state == "on" ? "lightbulb.fill" : "lightbulb")
                                .font(.title2)
                                .foregroundStyle(x.state == "on" ? Color.yellow : Color.secondary)
                            Text(x.navn).fontWeight(.semibold).lineLimit(1)
                            Text(x.utilgjengelig ? "Utilgjengelig" : x.state == "on" ? (x.tall("brightness").map { "\(Int(($0 / 2.55).rounded())) %" } ?? "På") : "Av")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(x.state == "on" ? AnyShapeStyle(Color.yellow.opacity(0.18)) : AnyShapeStyle(.quaternary.opacity(0.5)), in: .rect(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                    .disabled(x.utilgjengelig)
                    .accessibilityLabel("\(x.navn), \(x.state == "on" ? "på" : "av")")
                }
            }
            .padding(6)
        } label: {
            HStack {
                Label("Lys", systemImage: "lightbulb")
                Spacer()
                Button("Alle av") { Task { await data.alleLysAv() } }
                    .buttonStyle(.borderless)
                    .disabled(!data.lys.contains { $0.state == "on" })
            }
        }
    }

    private var stovsugerBoks: some View {
        GroupBox("Støvsuger") {
            VStack(alignment: .leading, spacing: 10) {
                if let v = data.stovsuger {
                    let aktiv = ["cleaning", "returning"].contains(v.state)
                    Text(stovTilstand(v.state) + (v.tall("battery_level").map { " · \(Int($0)) %" } ?? ""))
                        .foregroundStyle(.secondary)
                    HStack {
                        Button(aktiv ? "Send hjem" : "Start") {
                            Task { await data.haKall("vacuum", aktiv ? "return_to_base" : "start", ["entity_id": v.id]) }
                        }
                        .buttonStyle(.borderedProminent)
                        if v.state == "cleaning" {
                            Button("Pause") { Task { await data.haKall("vacuum", "pause", ["entity_id": v.id]) } }
                        }
                        Button("Finn den") { Task { await data.haKall("vacuum", "locate", ["entity_id": v.id]) } }
                    }
                } else {
                    Text("Støvsugeren er ikke lagt inn i Home Assistant.").foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(6)
        }
    }

    private func stovTilstand(_ s: String) -> String {
        ["cleaning": "Støvsuger", "docked": "I laderen", "returning": "På vei hjem", "idle": "Venter", "paused": "Pause", "error": "Feil"][s] ?? s
    }

    private var teslaBoks: some View {
        GroupBox("Bilen") {
            VStack(alignment: .leading, spacing: 10) {
                if let t = data.tesla {
                    if t.utilgjengelig {
                        Text("Bilen svarer ikke. Sjekk Tesla i Home Assistant.").foregroundStyle(.secondary)
                    } else {
                        let pa = t.state != "off"
                        Text((pa ? "Varmer" : "Av")
                             + (t.tall("current_temperature").map { " · inne \(Int($0.rounded()))°" } ?? "")
                             + (data.teslaBatteri.flatMap { Double($0.state) }.map { " · \(Int($0)) %" } ?? ""))
                            .foregroundStyle(.secondary)
                        Button(pa ? "Stopp forvarming" : "Forvarm") {
                            Task { await data.haKall("climate", pa ? "turn_off" : "turn_on", ["entity_id": t.id], oppdaterEtter: 3) }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                } else {
                    Text("Fant ingen klimastyring for bilen.").foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(6)
        }
    }

    private var musikkBoks: some View {
        GroupBox("Musikk") {
            if let m = data.musikk {
                HStack(spacing: 14) {
                    Button { Task { await data.haKall("media_player", "media_previous_track", ["entity_id": m.id], oppdaterEtter: 0.8) } } label: {
                        Image(systemName: "backward.fill")
                    }.accessibilityLabel("Forrige")
                    Button { Task { await data.haKall("media_player", "media_play_pause", ["entity_id": m.id], oppdaterEtter: 0.8) } } label: {
                        Image(systemName: m.state == "playing" ? "pause.fill" : "play.fill").font(.title2)
                    }.accessibilityLabel(m.state == "playing" ? "Pause" : "Spill")
                    Button { Task { await data.haKall("media_player", "media_next_track", ["entity_id": m.id], oppdaterEtter: 0.8) } } label: {
                        Image(systemName: "forward.fill")
                    }.accessibilityLabel("Neste")
                    VStack(alignment: .leading) {
                        Text(m.tekst("media_title") ?? m.navn).fontWeight(.semibold).lineLimit(1)
                        Text(m.tekst("media_artist") ?? (m.state == "playing" ? "Spiller" : "Står stille")).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    Image(systemName: "speaker.fill").foregroundStyle(.secondary)
                    Slider(value: $volum, in: 0...1, onEditingChanged: { editing in
                        if !editing { Task { await data.haKall("media_player", "volume_set", ["entity_id": m.id, "volume_level": volum], oppdaterEtter: 0.8) } }
                    })
                    .accessibilityLabel("Volum")
                    .frame(width: 160)
                    .onAppear { volum = m.tall("volume_level") ?? volum }
                }
                .buttonStyle(.borderless)
                .padding(6)
            } else {
                Text("Fant ingen høyttaler.").foregroundStyle(.secondary).padding(6)
            }
        }
    }

    @ViewBuilder private var lydbokBoks: some View {
        if data.lydbok != nil {
            GroupBox("Lydbok") {
                HStack {
                    Button { Task { await data.lydbok("trykk") } } label: { Label("Spill / pause", systemImage: "playpause.fill") }
                    Button { Task { await data.lydbok("neste") } } label: { Label("Neste", systemImage: "forward.end.fill") }
                    Button { Task { await data.lydbok("stopp") } } label: { Label("Stopp", systemImage: "stop.fill") }
                    Spacer()
                }
                .padding(6)
            }
        }
    }
}
