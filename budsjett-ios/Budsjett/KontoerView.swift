import SwiftUI
import AuthenticationServices

struct KontoerView: View {
    @EnvironmentObject var store: Store
    @State var visKobleBank = false
    @State var visNyKonto = false
    @State var visInnstillinger = false

    private func sum(_ k: [Konto]) -> Double { k.reduce(0) { $0 + $1.saldo } }

    var body: some View {
        NavigationStack {
            List {
                if let n = store.oversikt?.ikke_godkjent, n > 0 {
                    Section {
                        NavigationLink { InnboksView() } label: {
                            Label("Til gjennomgang", systemImage: "tray.full").badge(n)
                        }
                    }
                }
                if !store.budsjettKontoer.isEmpty {
                    Section {
                        ForEach(store.budsjettKontoer) { k in
                            NavigationLink(value: k) { KontoRad(konto: k) }
                        }
                    } header: {
                        HStack { Text("Budsjett"); Spacer(); Text(Fmt.belop(sum(store.budsjettKontoer))).monospacedDigit() }
                    }
                }
                if !store.sporingsKontoer.isEmpty {
                    Section {
                        ForEach(store.sporingsKontoer) { k in
                            NavigationLink(value: k) { KontoRad(konto: k) }
                        }
                    } header: {
                        HStack { Text("Sporing (utenfor budsjettet)"); Spacer(); Text(Fmt.belop(sum(store.sporingsKontoer))).monospacedDigit() }
                    }
                }
                if (store.oversikt?.kontoer ?? []).isEmpty && !store.laster {
                    ContentUnavailableView {
                        Label("Ingen kontoer ennå", systemImage: "building.columns")
                    } description: {
                        Text("Koble til Nordea og kredittkortene med BankID, eller legg inn en konto for hånd.")
                    } actions: {
                        Button("Koble til bank") { visKobleBank = true }.buttonStyle(.borderedProminent)
                    }
                }
                if let o = store.oversikt {
                    Section {
                        LabeledContent("Nettoformue", value: Fmt.belop(o.kontoer.reduce(0) { $0 + $1.saldo }))
                            .monospacedDigit()
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Kontoer")
            .navigationDestination(for: Konto.self) { KontoView(konto: $0) }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { visInnstillinger = true } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("Innstillinger")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button { visKobleBank = true } label: { Label("Koble til bank", systemImage: "link") }
                        Button { visNyKonto = true } label: { Label("Legg til konto for hånd", systemImage: "square.and.pencil") }
                    } label: { Image(systemName: "plus") }
                        .accessibilityLabel("Legg til konto")
                }
            }
            .refreshable { await store.synk() }
            .sheet(isPresented: $visKobleBank) { KobleBankView() }
            .sheet(isPresented: $visNyKonto) { NyKontoView() }
            .sheet(isPresented: $visInnstillinger) { NavigationStack { InnstillingerView() } }
        }
    }
}

struct KontoRad: View {
    let konto: Konto
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: konto.ikon)
                .foregroundStyle(.tint)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(konto.navn)
                Text([konto.bank, konto.typeNavn].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Text(Fmt.belop(konto.saldo))
                .monospacedDigit()
                .foregroundStyle(konto.saldo < 0 ? Color.red : Color.primary)
        }
    }
}

struct KontoView: View {
    @EnvironmentObject var store: Store
    let konto: Konto
    @State var transaksjoner: [Transaksjon] = []
    @State var sok = ""
    @State var redigerer: Transaksjon?
    @State var ny = false
    @State var visAvstem = false
    @State var avstemTekst = ""
    @State var godkjent = 0

    private var levende: Konto { store.oversikt?.kontoer.first { $0.id == konto.id } ?? konto }

    var body: some View {
        List {
            Section {
                LabeledContent("Saldo i appen") {
                    Text(Fmt.belop(levende.saldo, presis: true)).monospacedDigit()
                }
                if let b = levende.saldo_bank {
                    LabeledContent("Saldo i banken") {
                        Text(Fmt.belop(b, presis: true)).monospacedDigit()
                            .foregroundStyle(abs(b - levende.saldo) > 0.5 ? Color.orange : Color.secondary)
                    }
                    if let t = Fmt.tidspunkt(levende.saldo_tid) {
                        Text("Hentet \(t)").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Button("Avstem saldo") {
                    avstemTekst = String(format: "%.2f", levende.saldo_bank ?? levende.saldo).replacingOccurrences(of: ".", with: ",")
                    visAvstem = true
                }
            }
            Section {
                ForEach(transaksjoner) { t in
                    Button { redigerer = t } label: { TransaksjonRad(t: t, visKonto: false) }
                        .buttonStyle(.plain)
                        .swipeActions(edge: .leading, allowsFullSwipe: true) {
                            if !t.godkjent {
                                Button { Task { await store.godkjenn([t.id]); godkjent += 1; await last() } } label: {
                                    Label("Godkjenn", systemImage: "checkmark")
                                }.tint(.green)
                            }
                        }
                        .swipeActions(edge: .trailing) {
                            if t.kilde != "bank" {
                                Button(role: .destructive) { Task { if await store.slett(t.id) { await last(); await store.last() } } } label: {
                                    Label("Slett", systemImage: "trash")
                                }
                            }
                        }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(konto.navn)
        .searchable(text: $sok, prompt: "Søk i transaksjoner")
        .task(id: sok) {
            if !sok.isEmpty { try? await Task.sleep(for: .milliseconds(300)) }
            await last()
        }
        .refreshable { await store.synk(); await last() }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { ny = true } label: { Image(systemName: "plus") }.accessibilityLabel("Ny transaksjon")
            }
        }
        .sheet(item: $redigerer, onDismiss: { Task { await last(); await store.last() } }) { t in
            TransaksjonEditor(eksisterende: t, kontoId: t.konto_id)
        }
        .sheet(isPresented: $ny, onDismiss: { Task { await last(); await store.last() } }) {
            TransaksjonEditor(eksisterende: nil, kontoId: konto.id)
        }
        .alert("Avstem saldo", isPresented: $visAvstem) {
            TextField("Saldo", text: $avstemTekst).keyboardType(.numbersAndPunctuation)
            Button("Avbryt", role: .cancel) {}
            Button("Avstem") { Task { await avstem() } }
        } message: {
            Text("Skriv saldoen slik den står i banken. Er det et avvik, legges det inn en justering.")
        }
        .sensoryFeedback(.success, trigger: godkjent)
    }

    private func last() async {
        var f: [String: Any] = ["konto_id": konto.id, "limit": 300]
        if !sok.isEmpty { f["sok"] = sok }
        transaksjoner = await store.transaksjoner(f)
    }

    private func avstem() async {
        guard let v = tolkBelop(avstemTekst) else { return }
        do {
            try await API.shared.kall("avstem", ["konto_id": konto.id, "saldo": v])
            await store.last(); await last()
        } catch { store.vis(error) }
    }
}

struct TransaksjonRad: View {
    let t: Transaksjon
    let visKonto: Bool
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    if !t.godkjent {
                        Circle().fill(.tint).frame(width: 8, height: 8).accessibilityLabel("Ikke godkjent")
                    }
                    Text(t.tittel).lineLimit(1)
                }
                HStack(spacing: 4) {
                    if t.erForslag {
                        Image(systemName: "sparkles").font(.caption).foregroundStyle(.tint)
                            .accessibilityLabel("Forslag")
                    }
                    Text(t.kategoriTekst + (t.erForslag && t.detalj != nil && t.detalj != t.kategori ? " · \(t.detalj!)" : ""))
                        .font(.subheadline)
                        .foregroundStyle(t.trengerKategori ? Color.orange : Color.secondary)
                        .lineLimit(1)
                }
                if visKonto, let k = t.konto {
                    Text(k).font(.caption).foregroundStyle(.tertiary)
                }
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 3) {
                Text(Fmt.belop(t.belop, presis: true))
                    .monospacedDigit()
                    .foregroundStyle(t.belop > 0 ? Color.green : Color.primary)
                Text(Fmt.kortDato(t.dato)).font(.caption).foregroundStyle(.secondary)
            }
        }
        .contentShape(Rectangle())
    }
}

// MARK: - Bank

struct KobleBankView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    @Environment(\.webAuthenticationSession) var webAuth
    @State var banker: [Bank] = []
    @State var sok = ""
    @State var laster = true
    @State var kobler: String?
    @State var feil: String?
    var forhandsvalgt: String? = nil

    private var treff: [Bank] {
        let f = sok.trimmingCharacters(in: .whitespaces)
        let liste = f.isEmpty ? banker : banker.filter { $0.navn.localizedCaseInsensitiveContains(f) }
        let forst = ["Nordea", "Bank Norwegian", "SAS", "Coop", "SpareBank 1", "DNB", "Kredittbanken", "American Express"]
        return liste.sorted { a, b in
            let ia = forst.firstIndex { a.navn.localizedCaseInsensitiveContains($0) } ?? 99
            let ib = forst.firstIndex { b.navn.localizedCaseInsensitiveContains($0) } ?? 99
            return ia == ib ? a.navn < b.navn : ia < ib
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if let feil {
                    Section { Text(feil).foregroundStyle(.red) }
                }
                Section {
                    ForEach(treff) { b in
                        Button { Task { await koble(b.navn) } } label: {
                            HStack {
                                AsyncImage(url: b.logo.flatMap(URL.init(string:))) { img in
                                    img.resizable().scaledToFit()
                                } placeholder: { Image(systemName: "building.columns").foregroundStyle(.secondary) }
                                .frame(width: 32, height: 32)
                                VStack(alignment: .leading) {
                                    Text(b.navn).foregroundStyle(.primary)
                                    if let d = b.maks_dager { Text("Samtykke i opptil \(d) dager").font(.caption).foregroundStyle(.secondary) }
                                }
                                Spacer()
                                if kobler == b.navn { ProgressView() }
                            }
                        }
                        .disabled(kobler != nil)
                    }
                } footer: {
                    Text("Du logger inn med BankID hos banken. Appen får bare lese saldo og transaksjoner – den kan aldri flytte penger. Finner du ikke kortet ditt, kan du legge det inn for hånd.")
                }
            }
            .overlay { if laster { ProgressView() } }
            .searchable(text: $sok, prompt: "Søk etter bank")
            .navigationTitle("Koble til bank")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Avbryt") { dismiss() } } }
            .task {
                do {
                    banker = try await API.shared.hent(BankListe.self, "banker").banker
                    if let f = forhandsvalgt { await koble(f) }
                } catch { feil = error.localizedDescription }
                laster = false
            }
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

struct NyKontoView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    @State var navn = ""
    @State var type = "brukskonto"
    @State var saldoTekst = ""
    @State var paBudsjett = true
    @State var renteTekst = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Navn, f.eks. Forbrukslån Norwegian", text: $navn)
                    Picker("Type", selection: $type) {
                        Text("Brukskonto").tag("brukskonto")
                        Text("Sparekonto").tag("sparekonto")
                        Text("Kredittkort").tag("kredittkort")
                        Text("Kontanter").tag("kontanter")
                        Text("Lån").tag("lan")
                        Text("Annet").tag("annet")
                    }
                    .onChange(of: type) { _, ny in paBudsjett = ny != "lan" }
                }
                Section {
                    TextField(type == "lan" || type == "kredittkort" ? "Saldo (gjeld skrives med minus)" : "Saldo i dag", text: $saldoTekst)
                        .keyboardType(.numbersAndPunctuation)
                    if type == "lan" || type == "kredittkort" {
                        TextField("Effektiv rente i %", text: $renteTekst).keyboardType(.decimalPad)
                    }
                } footer: {
                    Text("Et lån på 30 000 kr skrives som -30000.")
                }
                Section {
                    Toggle("Med i budsjettet", isOn: $paBudsjett)
                } footer: {
                    Text("Lån og investeringer følges vanligvis utenfor budsjettet. Nedbetalingen budsjetterer du i en egen kategori.")
                }
            }
            .navigationTitle("Ny konto")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Avbryt") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Lagre") { Task { await lagre() } }.disabled(navn.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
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
