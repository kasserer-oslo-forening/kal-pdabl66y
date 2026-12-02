import SwiftUI

enum Seksjon: String, CaseIterable, Identifiable, Hashable {
    case oversikt, handle, huske, beskjeder, kalender, gjoremal, sparing, julegaver, huset
    var id: String { rawValue }
    var navn: String {
        switch self {
        case .oversikt: "Oversikt"
        case .handle: "Handleliste"
        case .huske: "Huskeliste"
        case .beskjeder: "Beskjeder"
        case .kalender: "Kalender"
        case .gjoremal: "Gjøremål"
        case .sparing: "Sparing"
        case .julegaver: "Julegaver"
        case .huset: "Huset"
        }
    }
    var ikon: String {
        switch self {
        case .oversikt: "square.grid.2x2"
        case .handle: "cart"
        case .huske: "checklist"
        case .beskjeder: "heart"
        case .kalender: "calendar"
        case .gjoremal: "checkmark.circle"
        case .sparing: "chart.line.uptrend.xyaxis"
        case .julegaver: "gift"
        case .huset: "house"
        }
    }
}

struct HovedVindu: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var data: MacData
    @EnvironmentObject var synk: Synk
    @State private var visLogin = false

    var body: some View {
        NavigationSplitView {
            Sidepanel(visLogin: $visLogin)
                .navigationSplitViewColumnWidth(min: 190, ideal: 220, max: 280)
        } detail: {
            Group {
                switch synk.valgt ?? .oversikt {
                case .oversikt: OversiktView()
                case .handle: ListeView(type: "handle")
                case .huske: ListeView(type: "huske")
                case .beskjeder: BeskjederView()
                case .kalender: KalenderView()
                case .gjoremal: GjoremalView()
                case .sparing: SparingView()
                case .julegaver: JulegaverView()
                case .huset: HusetView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { synk.visNyBeskjed = true } label: { Label("Ny beskjed", systemImage: "square.and.pencil") }
                    .help("Ny beskjed (⇧⌘N)")
            }
            ToolbarItem(placement: .primaryAction) {
                Button { Task { await synk.oppdater() } } label: {
                    Label("Oppdater", systemImage: "arrow.clockwise")
                }
                .help("Oppdater (⌘R)")
                .disabled(synk.henter)
            }
        }
        .sheet(isPresented: $synk.visNyBeskjed) { NyBeskjedArk() }
        .sheet(isPresented: $visLogin) { LoginArk() }
        .overlay(alignment: .bottom) { AngreBoble() }
        .alert("Noe gikk galt", isPresented: Binding(get: { store.feil != nil }, set: { if !$0 { store.feil = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(store.feil ?? "") }
        .onAppear { if !store.innlogget { visLogin = true } }
        .onChange(of: store.innlogget) { _, inne in
            if inne { Task { await synk.oppdater() } } else { visLogin = true }
        }
        .task(id: data.melding) {
            guard data.melding != nil else { return }
            try? await Task.sleep(for: .seconds(4))
            data.melding = nil
        }
    }
}

struct Sidepanel: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var data: MacData
    @EnvironmentObject var synk: Synk
    @Binding var visLogin: Bool

    var body: some View {
        List(selection: $synk.valgt) {
            Label(Seksjon.oversikt.navn, systemImage: Seksjon.oversikt.ikon).tag(Seksjon.oversikt)
            Section("Lister") {
                rad(.handle, antall: store.liste.filter { $0.liste == "handle" && !$0.done }.count)
                rad(.huske, antall: store.liste.filter { $0.liste == "huske" && !$0.done && ($0.frist ?? "9") <= Dato.idag }.count)
                rad(.beskjeder, antall: store.beskjeder.filter { $0.sett_at == nil && store.erTilMeg($0) }.count)
                rad(.gjoremal, antall: data.oppgaver.count)
            }
            Section("Hjemme") {
                rad(.kalender, antall: 0)
                rad(.sparing, antall: 0)
                rad(.julegaver, antall: 0)
                rad(.huset, antall: data.lys.filter { $0.state == "on" }.count)
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) { bunnlinje }
    }

    private func rad(_ s: Seksjon, antall: Int) -> some View {
        Label(s.navn, systemImage: s.ikon)
            .badge(antall)
            .tag(s)
    }

    @ViewBuilder private var bunnlinje: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !store.innlogget {
                Button { visLogin = true } label: {
                    Label("Logg inn …", systemImage: "person.crop.circle.badge.exclamationmark")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.orange)
            } else if let f = store.frakoblet {
                Label("\(f)" + (store.oppdatert.map { " · \($0.formatted(.relative(presentation: .named).locale(Dato.norsk)))" } ?? ""), systemImage: "wifi.slash")
                    .foregroundStyle(.orange)
            } else if let m = data.melding {
                Text(m).foregroundStyle(.secondary).lineLimit(2)
            } else if synk.henter {
                HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Oppdaterer …") }.foregroundStyle(.secondary)
            } else if let o = store.oppdatert {
                Text("Oppdatert " + o.formatted(date: .omitted, time: .shortened)).foregroundStyle(.secondary)
            }
        }
        .font(.callout)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

/// Liten boble nederst etter sletting, med «Angre» (Tor 1.12.2026)
struct AngreBoble: View {
    @EnvironmentObject var store: Store
    var body: some View {
        if let r = store.angreRad {
            HStack(spacing: 14) {
                Text("«\(r.tekst)» er slettet")
                Button("Angre") { store.angreSletting() }
                    .buttonStyle(.borderless)
                    .fontWeight(.semibold)
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(.regularMaterial, in: .capsule)
            .padding(.bottom, 18)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

struct LoginArk: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var email = UserDefaults.standard.string(forKey: "email") ?? ""
    @State private var passord = ""
    @State private var busy = false
    @State private var feil: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Logg inn på Hjem", systemImage: "house.fill").font(.title2.bold())
            Text("Bruk samme innlogging som i Gjøreliste. Uten innlogging vises ingen lister, beskjeder, sparing eller Home Assistant.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Form {
                TextField("E-post", text: $email).textContentType(.username)
                SecureField("Passord", text: $passord).textContentType(.password)
                    .onSubmit { Task { await login() } }
            }
            .formStyle(.columns)
            if let feil { Text(feil).foregroundStyle(.red) }
            HStack {
                Button("Senere") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                Button("Logg inn") { Task { await login() } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(email.isEmpty || passord.isEmpty || busy)
            }
        }
        .padding(24)
        .frame(width: 420)
    }

    private func login() async {
        busy = true
        defer { busy = false }
        let mail = email.trimmingCharacters(in: .whitespaces).lowercased()
        do {
            try await API.shared.signIn(email: mail, password: passord)
            UserDefaults.standard.set(mail, forKey: "email")
            store.innlogget = true
            dismiss()
        } catch {
            feil = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}

// MARK: - Oversikt

struct OversiktView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var data: MacData
    @EnvironmentObject var synk: Synk

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                TimelineView(.everyMinute) { ctx in
                    HStack(alignment: .firstTextBaseline, spacing: 14) {
                        Text(ctx.date, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute().locale(Dato.norsk))
                            .font(.system(size: 54, weight: .bold)).monospacedDigit()
                        Text(Dato.overskrift(ctx.date)).font(.title2).foregroundStyle(.secondary)
                    }
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 320), spacing: 16, alignment: .top)], alignment: .leading, spacing: 16) {
                    VaerBoks()
                    HuskBoks()
                    BeskjedBoks()
                    KalenderBoks()
                    HandleBoks()
                    if !data.oppgaver.isEmpty { GjoremalBoks() }
                    SparingBoks()
                    HusetBoks()
                }
            }
            .padding(20)
        }
        .navigationTitle("Oversikt")
    }
}

/// Felles boks på oversikten: systemets GroupBox med tittel, trykk åpner seksjonen
struct Boks<Innhold: View>: View {
    var tittel: String
    var ikon: String
    var farge: Color = .accentColor
    var seksjon: Seksjon?
    @ViewBuilder var innhold: Innhold
    @EnvironmentObject var synk: Synk

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) { innhold }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(6)
        } label: {
            HStack {
                Label(tittel, systemImage: ikon).font(.headline).foregroundStyle(farge)
                Spacer()
                if let seksjon {
                    Button { synk.valgt = seksjon } label: { Image(systemName: "chevron.right") }
                        .buttonStyle(.borderless)
                        .help("Åpne \(seksjon.navn)")
                }
            }
        }
    }
}

struct VaerBoks: View {
    @EnvironmentObject var store: Store
    var body: some View {
        Boks(tittel: "Været" + (store.sted?.navn.map { " · \($0)" } ?? ""), ikon: "cloud.sun", farge: .blue) {
            if store.sted == nil {
                Text("Velg posisjon i Innstillinger (⌘,).").foregroundStyle(.secondary)
            } else if let v = store.vaer, let n = VaerHjelp.naa(v) {
                HStack(spacing: 14) {
                    Image(systemName: VaerTjeneste.sfSymbol(n.symbol)).symbolRenderingMode(.multicolor).font(.system(size: 44))
                    VStack(alignment: .leading) {
                        Text("\(Int(n.temp.rounded()))°").font(.system(size: 40, weight: .light)).monospacedDigit()
                        Text(VaerTjeneste.navn(n.symbol) + VaerHjelp.spenn(v)).foregroundStyle(.secondary)
                    }
                }
                if let varsel = VaerHjelp.varsel(v) {
                    Label(varsel, systemImage: "umbrella.fill").font(.headline).foregroundStyle(.blue)
                }
                HStack(spacing: 0) {
                    ForEach(Array(VaerHjelp.hvert3(v).enumerated()), id: \.element.id) { i, t in
                        VStack(spacing: 4) {
                            Text(i == 0 ? "Nå" : t.tid.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).locale(Dato.norsk)))
                                .font(.caption).foregroundStyle(.secondary)
                            Image(systemName: VaerTjeneste.sfSymbol(t.symbol)).symbolRenderingMode(.multicolor)
                            Text("\(Int(t.temp.rounded()))°").monospacedDigit()
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            } else {
                HStack { ProgressView().controlSize(.small); Text("Henter været …") }
            }
        }
    }
}

enum VaerHjelp {
    static func naa(_ v: Vaer) -> Vaer.Time? { v.timer.first { $0.tid > Date().addingTimeInterval(-3600) } }
    static func hvert3(_ v: Vaer) -> [Vaer.Time] {
        let t = v.timer.filter { $0.tid > Date().addingTimeInterval(-3600) }
        return Array(stride(from: 0, to: min(t.count, 18), by: 3).map { t[$0] })
    }
    static func spenn(_ v: Vaer) -> String {
        let slutt = Calendar.current.date(bySettingHour: 23, minute: 59, second: 0, of: Date())!
        let t = v.timer.filter { $0.tid > Date().addingTimeInterval(-3600) && $0.tid <= slutt }.map(\.temp)
        guard let lo = t.min(), let hi = t.max(), Int(lo.rounded()) != Int(hi.rounded()) else { return "" }
        return " · \(Int(lo.rounded()))° til \(Int(hi.rounded()))°"
    }
    /// Første nedbør de neste 24 timene (samme tekst som på iPaden)
    static func varsel(_ v: Vaer) -> String? {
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

struct HuskBoks: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var data: MacData
    var body: some View {
        let huske = store.liste.filter { $0.liste == "huske" && !$0.done && ($0.frist ?? "9") <= Dato.idag }
        let opp = data.oppgaver.filter { ($0.d ?? "9") <= Dato.idag }
        Boks(tittel: "Husk i dag", ikon: "checklist", farge: .orange, seksjon: .huske) {
            if huske.isEmpty && opp.isEmpty { Text("Ingenting å huske i dag.").foregroundStyle(.secondary) }
            ForEach(huske) { r in ListeRadMac(rad: r, visFrist: false) }
            ForEach(opp) { o in
                Toggle(isOn: Binding(get: { false }, set: { if $0 { Task { await data.fullfor(o) } } })) { Text(o.t) }
                    .toggleStyle(.checkbox)
            }
        }
    }
}

struct BeskjedBoks: View {
    @EnvironmentObject var store: Store
    var body: some View {
        Boks(tittel: "Beskjeder", ikon: "heart.fill", farge: .pink, seksjon: .beskjeder) {
            if let b = store.beskjeder.first {
                Text("Fra \(b.fra ?? "?") · \(Dato.naar(b.created_at))").font(.caption).foregroundStyle(.secondary)
                if let t = b.tekst, !t.isEmpty { Text(t).font(.title2.weight(.semibold)) }
                if let t = b.tegning, !t.strokes.isEmpty { TegningVisning(tegning: t).frame(maxHeight: 220) }
            } else {
                Text("Ingen beskjeder.").foregroundStyle(.secondary)
            }
        }
    }
}

struct KalenderBoks: View {
    @EnvironmentObject var data: MacData
    var body: some View {
        let idag = data.hendelser.filter { Calendar.current.isDateInToday($0.start) || ($0.start < Date() && $0.slutt > Date()) }
        let imorgen = data.hendelser.filter { Calendar.current.isDateInTomorrow($0.start) }
        Boks(tittel: "Kalender", ikon: "calendar", farge: .red, seksjon: .kalender) {
            if data.kalenderTilgang == false {
                Text("Hjem har ikke tilgang til kalenderen.").foregroundStyle(.secondary)
            } else {
                Text("I dag").font(.subheadline.bold())
                if idag.isEmpty { Text("Ingenting mer i dag.").foregroundStyle(.secondary) }
                ForEach(idag.prefix(5)) { HendelseRad(h: $0) }
                Text("I morgen").font(.subheadline.bold()).padding(.top, 4)
                if imorgen.isEmpty { Text("Ingenting i morgen.").foregroundStyle(.secondary) }
                ForEach(imorgen.prefix(5)) { HendelseRad(h: $0) }
            }
        }
    }
}

struct HendelseRad: View {
    var h: Hendelse
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Text(h.heldag ? "Hele dagen" : h.start.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute().locale(Dato.norsk)))
                .monospacedDigit().foregroundStyle(.secondary).frame(width: 78, alignment: .trailing)
            RoundedRectangle(cornerRadius: 2).fill(h.farge).frame(width: 4)
            Text(h.tittel).lineLimit(2)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct HandleBoks: View {
    @EnvironmentObject var store: Store
    @State private var ny = ""
    var body: some View {
        let h = store.liste.filter { $0.liste == "handle" && !$0.done }.sorted { $0.created_at < $1.created_at }
        Boks(tittel: "Handleliste · \(h.count)", ikon: "cart.fill", farge: .green, seksjon: .handle) {
            if h.isEmpty { Text("Ingenting å handle.").foregroundStyle(.secondary) }
            ForEach(h.prefix(8)) { r in ListeRadMac(rad: r, visFrist: false) }
            if h.count > 8 { Text("og \(h.count - 8) til").foregroundStyle(.secondary) }
            TextField("Legg til vare", text: $ny)
                .textFieldStyle(.roundedBorder)
                .onSubmit { let t = ny; ny = ""; Task { await store.leggTil(t, liste: "handle", frist: nil) } }
        }
    }
}

struct GjoremalBoks: View {
    @EnvironmentObject var data: MacData
    var body: some View {
        Boks(tittel: "Gjøremål", ikon: "checkmark.circle", farge: .indigo, seksjon: .gjoremal) {
            ForEach(data.oppgaver.prefix(6)) { o in OppgaveRad(o: o) }
        }
    }
}

struct SparingBoks: View {
    @EnvironmentObject var data: MacData
    var body: some View {
        Boks(tittel: "Sparing", ikon: "chart.line.uptrend.xyaxis", farge: .green, seksjon: .sparing) {
            switch data.sparing {
            case .klar(let s):
                Text(Penger.kr(s.total)).font(.system(size: 30, weight: .bold)).monospacedDigit()
                SparingGraf(historikk: s.historikk).frame(height: 70)
                ForEach(data.sparemal.filter { $0.belop > 0 }.prefix(2)) { MalRad(mal: $0) }
            case .feil(let f): Text(f).foregroundStyle(.secondary)
            default: ProgressView().controlSize(.small)
            }
        }
    }
}

struct HusetBoks: View {
    @EnvironmentObject var data: MacData
    var body: some View {
        Boks(tittel: "Huset", ikon: "house.fill", farge: .yellow, seksjon: .huset) {
            switch data.ha {
            case .klar:
                let pa = data.lys.filter { $0.state == "on" }
                Text(pa.isEmpty ? "Alle lys er av" : "\(pa.count) lys på: " + pa.map(\.navn).joined(separator: ", "))
                HStack {
                    Button("Alle lys av") { Task { await data.alleLysAv() } }.disabled(pa.isEmpty)
                    if let v = data.stovsuger {
                        Button(["cleaning", "returning"].contains(v.state) ? "Send støvsugeren hjem" : "Start støvsugeren") {
                            Task { await data.haKall("vacuum", ["cleaning", "returning"].contains(v.state) ? "return_to_base" : "start", ["entity_id": v.id]) }
                        }
                    }
                }
                if let t = data.tesla, !t.utilgjengelig {
                    Button(t.state == "off" ? "Forvarm bilen" : "Stopp forvarming") {
                        Task { await data.haKall("climate", t.state == "off" ? "turn_on" : "turn_off", ["entity_id": t.id], oppdaterEtter: 3) }
                    }
                }
            case .ikkeOppsatt: Text("Home Assistant er ikke koblet til.").foregroundStyle(.secondary)
            case .feil(let f): Text(f).foregroundStyle(.secondary)
            case .henter: ProgressView().controlSize(.small)
            }
        }
    }
}

enum Penger {
    static func kr(_ v: Double) -> String { v.formatted(.number.precision(.fractionLength(0)).locale(Dato.norsk)) + " kr" }
    static func kort(_ v: Double) -> String {
        abs(v) >= 1_000_000 ? (v / 1_000_000).formatted(.number.precision(.fractionLength(1)).locale(Dato.norsk)) + " mill"
            : abs(v) >= 10_000 ? "\(Int((v / 1000).rounded()))k" : v.formatted(.number.precision(.fractionLength(0)).locale(Dato.norsk))
    }
}
