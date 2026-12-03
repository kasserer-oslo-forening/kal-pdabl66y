import Felles
import SwiftUI
import AppKit

/// Budsjett for Mac (2.12.2026). Samme data og logikk som iPhone-appen (API, Store, Mellomlager, Ko deles),
/// men med Mac-skjermer: sidepanel, regneark-tabell, inspektør, menyer og hurtigtaster.
@main
struct BudsjettMacApp: App {
    @StateObject var store = Store()

    init() { Krasjrapport.start(app: "budsjett") }

    var body: some Scene {
        WindowGroup("Budsjett", id: "hoved") {
            Group {
                if store.innlogget { Hovedvindu() } else { MacLogin() }
            }
            .environmentObject(store)
            .frame(minWidth: 900, minHeight: 560)
            .alert("Noe gikk galt", isPresented: Binding(get: { store.feil != nil }, set: { if !$0 { store.feil = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(store.feil ?? "") }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                if store.innlogget { Task { await store.last() } }
            }
        }
        .defaultSize(width: 1180, height: 760)
        .commands { BudsjettKommandoer(store: store) }

        Settings {
            MacInnstillinger()
                .environmentObject(store)
                .frame(width: 640, height: 520)
        }
    }
}

/// Meny-kommandoer og hurtigtaster. Visningene lytter på `Kommando`-varslene.
struct BudsjettKommandoer: Commands {
    @ObservedObject var store: Store

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("Ny transaksjon") { Kommando.send(.nyTransaksjon) }
                .keyboardShortcut("n", modifiers: .command)
                .disabled(!store.innlogget)
        }
        CommandMenu("Budsjett") {
            Button("Forrige måned") { store.byttManed(-1) }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
            Button("Neste måned") { store.byttManed(1) }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
            Button("Denne måneden") { store.gaTilDenneManed() }
                .keyboardShortcut("t", modifiers: .command)
            Divider()
            Button("Hent fra banken nå") { Task { await store.synk() } }
                .keyboardShortcut("r", modifiers: [.command, .shift])
            Button("Oppdater") { Task { await store.last() } }
                .keyboardShortcut("r", modifiers: .command)
            Divider()
            Menu("Fordel automatisk") {
                Button("Fyll opp alle mål") { Task { await store.autoFordel("mal") } }
                Button("Som forrige måned") { Task { await store.autoFordel("forrige") } }
                Button("Det som ble brukt forrige måned") { Task { await store.autoFordel("brukt_forrige") } }
                Button("Snitt siste 12 måneder") { Task { await store.fordelSnitt12() } }
            }
            Button("Nullstill fordelingen …") { Kommando.send(.nullstill) }
            Divider()
            Button("Budsjett") { Kommando.send(.gaTil("budsjett")) }.keyboardShortcut("1", modifiers: .command)
            Button("Til gjennomgang") { Kommando.send(.gaTil("gjennomgang")) }.keyboardShortcut("2", modifiers: .command)
            Button("Alle transaksjoner") { Kommando.send(.gaTil("alle")) }.keyboardShortcut("3", modifiers: .command)
            Button("Plan") { Kommando.send(.gaTil("plan")) }.keyboardShortcut("4", modifiers: .command)
        }
        CommandGroup(replacing: .help) {
            Button("Slik virker budsjettet") { Kommando.send(.omMetoden) }
        }
    }
}

enum Kommando: Equatable {
    case nyTransaksjon, nullstill, omMetoden
    case gaTil(String)

    static let navn = Notification.Name("BudsjettKommando")
    static func send(_ k: Kommando) { NotificationCenter.default.post(name: navn, object: nil, userInfo: ["k": k]) }
}

extension View {
    func paKommando(_ handling: @escaping (Kommando) -> Void) -> some View {
        onReceive(NotificationCenter.default.publisher(for: Kommando.navn)) { n in
            if let k = n.userInfo?["k"] as? Kommando { handling(k) }
        }
    }
}

// MARK: - Hovedvinduet

enum Seksjon: Hashable {
    case budsjett, gjennomgang, alle, plan
    case konto(String)

    var noekkel: String {
        switch self {
        case .budsjett: return "budsjett"
        case .gjennomgang: return "gjennomgang"
        case .alle: return "alle"
        case .plan: return "plan"
        case .konto(let id): return "konto:" + id
        }
    }
}

struct Hovedvindu: View {
    @EnvironmentObject var store: Store
    @State private var valgt: Seksjon? = .budsjett
    @State private var nyTransaksjon = false
    @State private var visOm = false
    @State private var bekreftNullstill = false
    @State private var nyKonto = false
    @State private var kobleBank = false

    private var kontoer: [Konto] { store.oversikt?.kontoer ?? [] }
    private var tilGjennomgang: Int { (store.oversikt?.ikke_godkjent ?? 0) + (store.oversikt?.ukategorisert ?? 0) }

    var body: some View {
        NavigationSplitView {
            List(selection: $valgt) {
                Section {
                    Label("Budsjett", systemImage: "square.grid.2x2").tag(Seksjon.budsjett)
                    Label("Til gjennomgang", systemImage: "tray")
                        .badge(tilGjennomgang)
                        .tag(Seksjon.gjennomgang)
                    Label("Alle transaksjoner", systemImage: "list.bullet.rectangle").tag(Seksjon.alle)
                    Label("Plan", systemImage: "chart.line.uptrend.xyaxis").tag(Seksjon.plan)
                }
                kontoSeksjon("I budsjettet", kontoer.filter { $0.pa_budsjett && $0.type != "kredittkort" })
                kontoSeksjon("Kredittkort", kontoer.filter { $0.pa_budsjett && $0.type == "kredittkort" })
                kontoSeksjon("Utenfor budsjettet", kontoer.filter { !$0.pa_budsjett })
            }
            .navigationSplitViewColumnWidth(min: 220, ideal: 250, max: 320)
            .safeAreaInset(edge: .bottom) {
                VStack(alignment: .leading, spacing: 2) {
                    if let f = store.frakoblet {
                        Label(f == .distantPast ? "Uten nett – endringer venter" : "Uten nett – tall fra \(f.formatted(date: .abbreviated, time: .shortened))",
                              systemImage: "wifi.slash")
                            .font(.caption).foregroundStyle(.orange)
                    }
                    if let p = store.oversikt?.pengealder {
                        Text("Pengealder \(p) dager").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
            }
            .contextMenu {
                Button("Koble til bank …") { kobleBank = true }
                Button("Legg til konto for hånd …") { nyKonto = true }
            }
        } detail: {
            switch valgt ?? .budsjett {
            case .budsjett: MacBudsjett()
            case .gjennomgang: MacGjennomgang()
            case .alle: MacTransaksjoner(kontoId: nil)
            case .plan: MacPlan()
            case .konto(let id): MacTransaksjoner(kontoId: id).id(id)
            }
        }
        .task { await store.last() }
        .sheet(isPresented: $nyTransaksjon) {
            MacTransaksjonEditor(eksisterende: nil, kontoId: valgtKonto)
        }
        .sheet(isPresented: $visOm) { MacOmMetoden() }
        .sheet(isPresented: $nyKonto) { MacNyKonto() }
        .sheet(isPresented: $kobleBank) { MacKobleBank(forhandsvalgt: nil) }
        .confirmationDialog("Nullstille all fordeling i \(Fmt.manedNavn(store.maned))?", isPresented: $bekreftNullstill) {
            Button("Nullstill", role: .destructive) { Task { await store.autoFordel("null") } }
        } message: { Text("Alle kategorier får 0 kr fordelt denne måneden. Pengene går tilbake til Klar til fordeling.") }
        .paKommando { k in
            switch k {
            case .nyTransaksjon: nyTransaksjon = true
            case .nullstill: bekreftNullstill = true
            case .omMetoden: visOm = true
            case .gaTil(let s):
                switch s {
                case "gjennomgang": valgt = .gjennomgang
                case "alle": valgt = .alle
                case "plan": valgt = .plan
                default: valgt = .budsjett
                }
            }
        }
    }

    private var valgtKonto: String? {
        if case .konto(let id) = valgt { return id }
        return nil
    }

    @ViewBuilder
    private func kontoSeksjon(_ tittel: String, _ liste: [Konto]) -> some View {
        if !liste.isEmpty {
            Section {
                ForEach(liste) { k in
                    HStack {
                        Label(k.navn, systemImage: k.ikon)
                        Spacer()
                        Text(Fmt.kolonne(k.saldo))
                            .monospacedDigit()
                            .foregroundStyle(k.saldo < -0.5 ? Color.red : Color.secondary)
                    }
                    .tag(Seksjon.konto(k.id))
                }
            } header: {
                HStack {
                    Text(tittel)
                    Spacer()
                    Text(Fmt.kolonne(liste.reduce(0) { $0 + $1.saldo })).monospacedDigit()
                }
            }
        }
    }
}

// MARK: - Innlogging

struct MacLogin: View {
    @EnvironmentObject var store: Store
    @State var email = UserDefaults.standard.string(forKey: "email") ?? ""
    @State var password = ""
    @State var busy = false
    @State var feil: String?

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "chart.bar.doc.horizontal")
                .font(.system(size: 52)).foregroundStyle(.tint)
            Text("Budsjett").font(.largeTitle.bold())
            Form {
                TextField("E-post", text: $email)
                    .textContentType(.username)
                SecureField("Passord", text: $password)
                    .textContentType(.password)
                    .onSubmit { Task { await login() } }
            }
            .formStyle(.grouped)
            .frame(width: 380)
            if let feil { Text(feil).foregroundStyle(.red).font(.callout) }
            Button {
                Task { await login() }
            } label: {
                if busy { ProgressView().controlSize(.small) } else { Text("Logg inn").frame(width: 120) }
            }
            .keyboardShortcut(.defaultAction)
            .controlSize(.large)
            .disabled(email.isEmpty || password.isEmpty || busy)
            Text("Bruk samme innlogging som i Gjøreliste.").font(.footnote).foregroundStyle(.secondary)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func login() async {
        busy = true
        defer { busy = false }
        let mail = email.trimmingCharacters(in: .whitespaces).lowercased()
        do {
            try await API.shared.signIn(email: mail, password: password)
            UserDefaults.standard.set(mail, forKey: "email")
            store.innlogget = true
            await store.last()
        } catch {
            feil = error.localizedDescription
        }
    }
}

// MARK: - Felles hjelpere (samme som i iPhone-appen)

extension BudsjettKategori.Status {
    var farge: Color {
        switch self {
        case .negativ: return .red
        case .kreditt: return .orange
        case .underfinansiert: return .yellow
        case .ok: return .green
        case .null: return .secondary
        }
    }
}

/// Tolker beløp som «1 200,50», «-300» eller «+500». `relativTil` gir regning som i YNAB («+500» legger til).
func tolkBelop(_ s: String, relativTil: Double? = nil) -> Double? {
    var t = s.replacingOccurrences(of: "kr", with: "")
        .replacingOccurrences(of: "\u{00a0}", with: "")
        .replacingOccurrences(of: " ", with: "")
        .replacingOccurrences(of: ",", with: ".")
        .trimmingCharacters(in: .whitespaces)
    guard !t.isEmpty else { return nil }
    var relativ = 0.0
    if let r = relativTil, t.hasPrefix("+") {
        relativ = r
        t.removeFirst()
    }
    guard let v = Double(t) else { return nil }
    return relativ + v
}

struct MacOmMetoden: View {
    @Environment(\.dismiss) var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Slik virker budsjettet").font(.title2.bold())
            Group {
                Text("**1. Gi hver krone en jobb.** Fordel pengene i «Klar til fordeling» ut på kategoriene til det står 0 kr.")
                Text("**2. Ta høyde for de store, sjeldne utgiftene.** Sett mål på kategoriene, så setter du av litt hver måned.")
                Text("**3. Juster underveis.** Bruker du for mye et sted, flytter du penger fra en annen kategori.")
                Text("**4. La pengene eldes.** Pengealderen viser hvor lenge pengene har ligget før de brukes. Målet er over 30 dager.")
                Text("Kortkjøp fra en kategori med dekning flytter pengene til kortets betalingskategori. Kjøp uten dekning blir oransje (ny gjeld). Overforbruk med kontanter trekkes fra Klar til fordeling neste måned.")
                    .foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            HStack { Spacer(); Button("Lukk") { dismiss() }.keyboardShortcut(.defaultAction) }
        }
        .padding(24)
        .frame(width: 520)
    }
}
