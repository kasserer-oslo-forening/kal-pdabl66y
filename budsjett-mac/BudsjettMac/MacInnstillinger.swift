import SwiftUI
import AuthenticationServices

/// Innstillinger (⌘,): banker, kontoer, kategorier, regler og innlogging.
struct MacInnstillinger: View {
    @EnvironmentObject var store: Store
    var body: some View {
        if store.innlogget {
            TabView {
                Tab("Banker", systemImage: "building.columns") { BankerFane() }
                Tab("Kontoer", systemImage: "wallet.bifold") { KontoerFane() }
                Tab("Kategorier", systemImage: "square.grid.2x2") { KategorierFane() }
                Tab("Regler", systemImage: "wand.and.rays") { ReglerFane() }
                Tab("Innlogging", systemImage: "person.crop.circle") { InnloggingFane() }
            }
        } else {
            ContentUnavailableView("Ikke logget inn", systemImage: "person.crop.circle.badge.questionmark",
                                   description: Text("Logg inn i hovedvinduet først."))
        }
    }
}

private struct BankerFane: View {
    @EnvironmentObject var store: Store
    @State private var koble: BankNavn?
    @State private var fjern: Kobling?

    struct BankNavn: Identifiable { var navn: String?; var id: String { navn ?? "ny" } }

    var body: some View {
        Form {
            Section {
                ForEach(store.oversikt?.koblinger ?? []) { k in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(k.aspsp)
                            Group {
                                if let f = k.feil, !f.isEmpty { Text(f).foregroundStyle(.red) }
                                else if let g = k.gyldig_til.flatMap(Fmt.datoFraTid) {
                                    Text("Samtykket gjelder til \(g.formatted(date: .long, time: .omitted))")
                                        .foregroundStyle(g.timeIntervalSinceNow < 14 * 86400 ? Color.orange : Color.secondary)
                                }
                                if let s = Fmt.tidspunkt(k.sist_synk) { Text("Sist hentet \(s)").foregroundStyle(.secondary) }
                            }
                            .font(.caption)
                        }
                        Spacer()
                        Text(k.status == "aktiv" ? "Aktiv" : k.status.capitalized)
                            .foregroundStyle(k.status == "aktiv" ? Color.green : Color.orange)
                        Button("Forny …") { koble = BankNavn(navn: k.aspsp) }
                        Button("Fjern", role: .destructive) { fjern = k }
                    }
                }
                if (store.oversikt?.koblinger ?? []).isEmpty { Text("Ingen banker koblet til").foregroundStyle(.secondary) }
            } header: { Text("Bankkoblinger") } footer: {
                Text("Banken henter nye transaksjoner tre ganger om dagen. Samtykket må fornyes med BankID omtrent hvert halvår.")
            }
            HStack {
                Button("Koble til bank …") { koble = BankNavn(navn: nil) }
                Spacer()
                SynkKnapp()
            }
        }
        .formStyle(.grouped)
        .sheet(item: $koble) { b in MacKobleBank(forhandsvalgt: b.navn) }
        .confirmationDialog("Fjerne koblingen til \(fjern?.aspsp ?? "")?", isPresented: Binding(get: { fjern != nil }, set: { if !$0 { fjern = nil } })) {
            Button("Fjern", role: .destructive) {
                if let k = fjern { Task { try? await API.shared.kall("kobling_slett", ["id": k.id]); await store.last() } }
            }
        } message: { Text("Kontoene og transaksjonene blir liggende, men det hentes ikke mer fra banken.") }
    }
}

private struct KontoerFane: View {
    @EnvironmentObject var store: Store
    @State private var nyKonto = false
    @State private var omdop: Konto?
    @State private var nyttNavn = ""
    @State private var valgt: String?

    var body: some View {
        VStack(spacing: 0) {
            Table(store.oversikt?.kontoer ?? [], selection: $valgt) {
                TableColumn("Navn") { k in Label(k.navn, systemImage: k.ikon) }
                TableColumn("Type") { k in
                    Picker("", selection: Binding(get: { k.type }, set: { ny in Task { await lagre(k, type: ny) } })) {
                        Text("Brukskonto").tag("brukskonto"); Text("Sparekonto").tag("sparekonto")
                        Text("Kredittkort").tag("kredittkort"); Text("Kontanter").tag("kontanter")
                        Text("Lån").tag("lan"); Text("Annet").tag("annet")
                    }
                    .labelsHidden()
                }
                .width(130)
                TableColumn("I budsjettet") { k in
                    Toggle("", isOn: Binding(get: { k.pa_budsjett }, set: { ny in Task { await lagre(k, paBudsjett: ny) } })).labelsHidden()
                }
                .width(90)
                TableColumn("Saldo") { k in Text(Fmt.kolonne(k.saldo)).monospacedDigit().frame(maxWidth: .infinity, alignment: .trailing) }
                    .width(90)
            }
            .contextMenu(forSelectionType: String.self) { ids in
                if let id = ids.first, let k = store.oversikt?.kontoer.first(where: { $0.id == id }) {
                    Button("Gi nytt navn …") { nyttNavn = k.navn; omdop = k }
                    Button("Skjul (lukk) kontoen") { Task { await lagre(k, lukket: true) } }
                }
            }
            HStack {
                Text("Høyreklikk en konto for å gi den nytt navn eller skjule den.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Legg til konto for hånd …") { nyKonto = true }
            }
            .padding(12)
        }
        .sheet(isPresented: $nyKonto) { MacNyKonto() }
        .alert("Gi nytt navn", isPresented: Binding(get: { omdop != nil }, set: { if !$0 { omdop = nil } })) {
            TextField("Navn", text: $nyttNavn)
            Button("Avbryt", role: .cancel) {}
            Button("Lagre") { if let k = omdop { Task { await lagre(k, navn: nyttNavn) } } }
        }
    }

    private func lagre(_ k: Konto, navn: String? = nil, type: String? = nil, paBudsjett: Bool? = nil, lukket: Bool = false) async {
        do {
            try await API.shared.kall("konto_lagre", ["id": k.id, "navn": navn ?? k.navn, "type": type ?? k.type,
                                                      "pa_budsjett": paBudsjett ?? k.pa_budsjett, "lukket": lukket])
            await store.last()
        } catch { store.vis(error) }
    }
}

private struct KategorierFane: View {
    @EnvironmentObject var store: Store
    @State private var nyIGruppe: GruppeInfo?
    @State private var nyGruppe = false
    @State private var omdop: KategoriInfo?
    @State private var navn = ""

    var body: some View {
        VStack(spacing: 0) {
            List {
                ForEach(store.grupper.filter { !$0.skjult }.sorted { $0.sortering < $1.sortering }) { g in
                    Section {
                        ForEach(store.kategorier.filter { $0.gruppe_id == g.id && $0.spesial == nil }.sorted { ($0.sortering ?? 0) < ($1.sortering ?? 0) }) { k in
                            HStack {
                                Text(k.navn).foregroundStyle(k.skjult ? Color.secondary : Color.primary)
                                if k.skjult { Text("skjult").font(.caption).foregroundStyle(.secondary) }
                                Spacer()
                                Button("Gi nytt navn") { navn = k.navn; omdop = k }.buttonStyle(.borderless)
                                Button(k.skjult ? "Vis" : "Skjul") { Task { await lagre(k, skjult: !k.skjult) } }.buttonStyle(.borderless)
                            }
                        }
                        Button("Ny kategori i \(g.navn) …") { navn = ""; nyIGruppe = g }.buttonStyle(.borderless)
                    } header: { Text(g.navn) }
                }
            }
            HStack { Spacer(); Button("Ny gruppe …") { navn = ""; nyGruppe = true } }.padding(12)
        }
        .alert("Ny kategori", isPresented: Binding(get: { nyIGruppe != nil }, set: { if !$0 { nyIGruppe = nil } })) {
            TextField("Navn", text: $navn)
            Button("Avbryt", role: .cancel) {}
            Button("Legg til") { if let g = nyIGruppe { Task { await ny(g) } } }
        }
        .alert("Ny gruppe", isPresented: $nyGruppe) {
            TextField("Navn", text: $navn)
            Button("Avbryt", role: .cancel) {}
            Button("Legg til") { Task { await lagNyGruppe() } }
        }
        .alert("Gi nytt navn", isPresented: Binding(get: { omdop != nil }, set: { if !$0 { omdop = nil } })) {
            TextField("Navn", text: $navn)
            Button("Avbryt", role: .cancel) {}
            Button("Lagre") { if let k = omdop { Task { await lagre(k, navn: navn) } } }
        }
    }

    private func lagre(_ k: KategoriInfo, skjult: Bool? = nil, navn: String? = nil) async {
        let b: [String: Any] = ["id": k.id, "navn": navn ?? k.navn, "gruppe_id": jsonVerdi(k.gruppe_id), "skjult": skjult ?? k.skjult,
                                "sortering": k.sortering ?? 0, "notat": jsonVerdi(k.notat), "mal_type": jsonVerdi(k.mal_type),
                                "mal_belop": jsonVerdi(k.mal_belop), "mal_dato": jsonVerdi(k.mal_dato)]
        do { try await API.shared.kall("kategori_lagre", b); await store.last() } catch { store.vis(error) }
    }

    private func ny(_ g: GruppeInfo) async {
        let n = navn.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { return }
        let sort = (store.kategorier.filter { $0.gruppe_id == g.id }.compactMap(\.sortering).max() ?? 0) + 1
        do { try await API.shared.kall("kategori_lagre", ["gruppe_id": g.id, "navn": n, "sortering": sort]); await store.last() }
        catch { store.vis(error) }
    }

    private func lagNyGruppe() async {
        let n = navn.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { return }
        let sort = (store.grupper.map(\.sortering).max() ?? 0) + 1
        do { try await API.shared.kall("gruppe_lagre", ["navn": n, "sortering": sort]); await store.last() }
        catch { store.vis(error) }
    }
}

private struct ReglerFane: View {
    @State private var regler: [Regel] = []
    @State private var valgte = Set<String>()

    var body: some View {
        VStack(spacing: 0) {
            Table(regler, selection: $valgte) {
                TableColumn("Mottaker inneholder", value: \.monster)
                TableColumn("Kategori") { r in Text(r.kategori ?? "–") }
            }
            .onDeleteCommand { slett() }
            HStack {
                Text("Regler lages når du slår på «Husk valget» eller «Bruk alltid for …». Uten regel brukes kategorien du valgte sist for samme mottaker.")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Slett valgte") { slett() }.disabled(valgte.isEmpty)
            }
            .padding(12)
        }
        .task { regler = (try? await API.shared.hent(RegelListe.self, "regler").regler) ?? [] }
    }

    private func slett() {
        let ids = valgte
        regler.removeAll { ids.contains($0.id) }
        valgte = []
        Task { for id in ids { try? await API.shared.kall("regel_slett", ["id": id]) } }
    }
}

private struct InnloggingFane: View {
    @EnvironmentObject var store: Store
    var body: some View {
        Form {
            if let e = API.shared.session?.email { LabeledContent("Logget inn som", value: e) }
            if !store.ko.isEmpty { LabeledContent("Endringer som venter på nett", value: "\(store.ko.count)") }
            Button("Logg ut", role: .destructive) { store.logout() }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Koble til bank (BankID i nettleservindu)

struct MacKobleBank: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    @Environment(\.webAuthenticationSession) private var webAuth
    let forhandsvalgt: String?
    @State private var banker: [Bank] = []
    @State private var sok = ""
    @State private var laster = true
    @State private var kobler: String?
    @State private var feil: String?

    private var filtrert: [Bank] { sok.isEmpty ? banker : banker.filter { $0.navn.localizedCaseInsensitiveContains(sok) } }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Koble til bank").font(.title3.bold())
                Spacer()
                TextField("Søk etter bank", text: $sok).textFieldStyle(.roundedBorder).frame(width: 220)
            }
            .padding(14)
            List(filtrert) { b in
                HStack {
                    Text(b.navn)
                    if b.beta == true { Text("beta").font(.caption).foregroundStyle(.secondary) }
                    Spacer()
                    if kobler == b.navn { ProgressView().controlSize(.small) }
                    Button("Koble") { Task { await koble(b.navn) } }.disabled(kobler != nil)
                }
            }
            .overlay { if laster { ProgressView() } }
            if let feil { Text(feil).foregroundStyle(.red).font(.callout).padding(8) }
            Divider()
            HStack {
                Text("Du logger inn med BankID hos banken. Appen får bare lese saldo og transaksjoner – den kan aldri flytte penger.")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Lukk") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(14)
        }
        .frame(width: 520, height: 520)
        .task {
            do {
                banker = try await API.shared.hent(BankListe.self, "banker").banker
                if let f = forhandsvalgt { await koble(f) }
            } catch { feil = error.localizedDescription }
            laster = false
        }
    }

    private func koble(_ navn: String) async {
        kobler = navn
        defer { kobler = nil }
        do {
            let svar = try await API.shared.hent(KobleSvar.self, "koble", ["aspsp": navn])
            guard let url = URL(string: svar.url) else { return }
            _ = try await webAuth.authenticate(using: url, callbackURLScheme: "budsjett")
            await store.last()
            dismiss()
        } catch let e as ASWebAuthenticationSessionError where e.code == .canceledLogin {
            await store.last()
        } catch {
            feil = error.localizedDescription
        }
    }
}

struct MacNyKonto: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    @State private var navn = ""
    @State private var type = "brukskonto"
    @State private var saldoTekst = ""
    @State private var renteTekst = ""
    @State private var paBudsjett = true

    var body: some View {
        VStack(spacing: 0) {
            Form {
                TextField("Navn", text: $navn)
                Picker("Type", selection: $type) {
                    Text("Brukskonto").tag("brukskonto"); Text("Sparekonto").tag("sparekonto")
                    Text("Kredittkort").tag("kredittkort"); Text("Kontanter").tag("kontanter")
                    Text("Lån").tag("lan"); Text("Annet").tag("annet")
                }
                TextField("Saldo nå", text: $saldoTekst)
                if type == "lan" || type == "kredittkort" { TextField("Rente (%)", text: $renteTekst) }
                Toggle("I budsjettet", isOn: $paBudsjett)
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                Spacer()
                Button("Avbryt") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Legg til") { Task { await lagre() } }.keyboardShortcut(.defaultAction)
                    .disabled(navn.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(14)
        }
        .frame(width: 420, height: 340)
        .onChange(of: type) { _, t in paBudsjett = t != "lan" }
    }

    private func lagre() async {
        var b: [String: Any] = ["navn": navn.trimmingCharacters(in: .whitespaces), "type": type, "pa_budsjett": paBudsjett]
        if let s = tolkBelop(saldoTekst) { b["startsaldo"] = s }
        if let r = tolkBelop(renteTekst) { b["rente"] = r }
        do {
            try await API.shared.kall("konto_lagre", b)
            await store.last()
            dismiss()
        } catch { store.vis(error) }
    }
}
