import SwiftUI

/// Hvor bilaget kommer fra
enum Kilde: Hashable {
    case fiken(Bilag)
    case epost(Epost, Vedlegg)

    var navn: String {
        switch self {
        case .fiken(let b): b.tittel
        case .epost(_, let v): v.filnavn ?? "Vedlegg"
        }
    }
    /// Alt vi vet om bilaget før filen er lest
    var kjentTekst: String {
        switch self {
        case .fiken(let b): [b.navn, b.beskrivelse, b.filnavn].compactMap { $0 }.joined(separator: "\n")
        case .epost(let e, let v): [e.fra_navn, e.fra, e.emne, e.utdrag, v.filnavn, v.tekst].compactMap { $0 }.joined(separator: "\n")
        }
    }
    var bilagId: Int? {
        switch self {
        case .fiken(let b): return b.document_id
        case .epost: return nil
        }
    }
    var vedleggId: Int? {
        switch self {
        case .fiken: return nil
        case .epost(_, let v): return v.id
        }
    }
}

/// Bokfør et kjøp fra et bilag – som Fikens «Kjøp» med forslag ferdig utfylt.
/// Ingenting går til Fiken før Tor trykker «Bokfør» og bekrefter.
struct BokforView: View {
    let kilde: Kilde
    /// Føres på et kurs: konto 6864 og kursnavnet i teksten
    var kursTekst: String? = nil
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var lukk

    @State private var forslag: Forslag?
    @State private var leser = true
    @State private var leverandor: Kontakt?
    @State private var kontant = false
    @State private var dato = Date()
    @State private var forfall = Calendar.current.date(byAdding: .day, value: 14, to: Date()) ?? Date()
    @State private var fakturanr = ""
    @State private var kid = ""
    @State private var tekst = ""
    @State private var konto: Konto?
    @State private var mva = MVA.NONE
    @State private var belop = ""
    @State private var betalt = false
    @State private var betaltFra: Bankkonto?
    @State private var betaltDato = Date()
    @State private var bekreft = false
    @State private var sender = false
    @State private var feil: String?

    private var monster: Leverandormonster? {
        guard let l = leverandor else { return forslag?.leverandor }
        return store.data.monstre.first { $0.kontakt_id == l.id } ?? store.data.monstre.first { $0.leverandor == l.navn }
    }
    private var klar: Bool {
        (leverandor != nil || kontant) && konto != nil && (tolkBelop(belop) ?? 0) != 0
            && (!(kontant || betalt) || betaltFra != nil)
    }

    var body: some View {
        Form {
            Section {
                NavigationLink {
                    FilVisning(bilag: kilde.bilagId, vedlegg: kilde.vedleggId, navn: kilde.navn)
                } label: {
                    Label(kilde.navn, systemImage: "doc.text.magnifyingglass")
                }
                if leser {
                    HStack { ProgressView(); Text("Leser bilaget …").foregroundStyle(.secondary) }
                } else if let f = forslag, f.sikkerhet > 0 {
                    Label {
                        VStack(alignment: .leading) {
                            Text(f.hvorfor)
                            Text(f.sikkerhet >= 0.9 ? "Sikkert treff" : "Sjekk at leverandøren stemmer")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: f.sikkerhet >= 0.9 ? "checkmark.seal.fill" : "questionmark.circle")
                            .foregroundStyle(f.sikkerhet >= 0.9 ? .green : .orange)
                    }
                } else {
                    Label("Kjente ikke igjen leverandøren – velg selv", systemImage: "questionmark.circle")
                        .foregroundStyle(.secondary)
                }
                if let a = forslag?.avvik {
                    Label(a, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
            }

            Section("Leverandør") {
                Toggle("Kontantkjøp (kort, kvittering)", isOn: $kontant.animation())
                NavigationLink {
                    KontaktVelger(tittel: "Leverandør", kontakter: store.leverandorer, valgt: $leverandor, leverandor: true)
                } label: {
                    LabeledContent("Leverandør", value: leverandor?.navn ?? (kontant ? "Ingen" : "Velg"))
                }
                if let m = monster {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Pleier: \(store.konto(m.konto)?.visning ?? m.konto ?? "–"), \(MVA.navn(m.mva))")
                        Text("\(m.antall) kjøp, vanligvis \(kr(m.typisk_belop)), sist \(datoTekst(m.siste_dato))")
                    }
                    .font(.footnote).foregroundStyle(.secondary)
                }
            }

            Section("Bilaget") {
                DatePicker("Dato", selection: $dato, displayedComponents: .date)
                if !kontant {
                    DatePicker("Forfall", selection: $forfall, displayedComponents: .date)
                    TextField("Fakturanummer", text: $fakturanr)
                    TextField("KID", text: $kid).keyboardType(.numberPad)
                }
            }

            // Samme mønster som Banklinje-siden (0.15): type-overskrift, merket beskrivelse, konto med kontoklasse
            Section {
                BeskrivelseFelt(tekst: $tekst)
                NavigationLink {
                    KontoVelger(kontoer: store.kostnadskontoer.isEmpty ? store.data.kontoer : store.kostnadskontoer, valgt: $konto)
                } label: {
                    KontoFelt(konto: konto, hvorfor: nil)
                }
                KontoAdvarsel(konto: konto, inntekt: false)
                Picker("MVA", selection: $mva) {
                    ForEach(MVA.allCases) { Text($0.navn).tag($0) }
                }
                .tint(Color.accentColor)
                LabeledContent("Beløp inkl. mva") {
                    TextField("0,00", text: $belop)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .monospacedDigit()
                        .foregroundStyle(.tint)
                }
            } header: {
                ForingsHode(inntekt: false)
            }

            // Posteringen (uten mva – med mva fordeler Fiken beløpet på inngående mva, så vi viser ikke en tabell som ikke stemmer)
            if let konto, let b = tolkBelop(belop), b != 0, [.NONE, .EXEMPT, .OUTSIDE].contains(mva) {
                let motKode = (kontant || betalt) ? (betaltFra?.kontokode ?? "1920") : "2400"
                let motNavn = (kontant || betalt) ? (betaltFra?.navn ?? "Bank") : "Leverandørgjeld"
                Section("Slik føres det i Fiken") {
                    PosteringVisning(linjer: [
                        .init(kode: konto.kode, navn: konto.navn ?? "", debet: abs(b), kredit: nil),
                        .init(kode: motKode, navn: motNavn, debet: nil, kredit: abs(b)),
                    ])
                }
            }

            Section {
                if !kontant {
                    Toggle("Allerede betalt", isOn: $betalt.animation())
                }
                if kontant || betalt {
                    Picker("Betalt fra", selection: $betaltFra) {
                        Text("Velg").tag(Bankkonto?.none)
                        ForEach(store.bankkontoer) { Text($0.navn ?? $0.kontokode).tag(Bankkonto?.some($0)) }
                    }
                    DatePicker("Betalt dato", selection: $betaltDato, displayedComponents: .date)
                }
            } header: {
                Text("Betaling")
            } footer: {
                Text(kontant || betalt
                     ? "Banklinjen i Fiken må fortsatt kvitteres ut til Superføring er på plass i appen."
                     : "Kjøpet havner under «Å betale» til det er betalt.")
            }

            if let feil { Section { Text(feil).foregroundStyle(.red) } }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Bokfør kjøp")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button {
                    bekreft = true
                } label: {
                    if sender { ProgressView() } else { Label("Bokfør", systemImage: "checkmark") }
                }
                .disabled(!klar || sender)
            }
        }
        .confirmationDialog("Bokføre i Fiken?", isPresented: $bekreft, titleVisibility: .visible) {
            Button("Bokfør \(kr(tolkBelop(belop)))") { Task { await bokfor() } }
            Button("Avbryt", role: .cancel) {}
        } message: {
            Text(oppsummering)
        }
        .task { await les() }
        .onChange(of: leverandor) { _, ny in
            // Ny leverandør valgt for hånd: bruk det den pleier
            guard let ny, let m = store.data.monstre.first(where: { $0.kontakt_id == ny.id }) else { return }
            if let k = store.konto(m.konto) { konto = k }
            if let v = MVA(rawValue: m.mva ?? "") { mva = v }
            if tekst.isEmpty { tekst = m.siste_tekst ?? "" }
        }
    }

    private var oppsummering: String {
        var linjer = [leverandor?.navn ?? "Kontantkjøp", "\(konto?.visning ?? "") · \(mva.navn)"]
        if !tekst.isEmpty { linjer.append(tekst) }
        linjer.append(kontant || betalt ? "Betalt fra \(betaltFra?.navn ?? "")" : "Forfall \(isoTekst(forfall))")
        linjer.append("Bilaget legges ved\(kilde.bilagId != nil ? " og tas ut av innboksen" : "").")
        return linjer.joined(separator: "\n")
    }

    private func les() async {
        defer { leser = false }
        var alt = kilde.kjentTekst
        if let fil = try? await FilHenter.hent(bilag: kilde.bilagId, vedlegg: kilde.vedleggId, navn: kilde.navn) {
            let filtekst = await Tolker.tekst(fra: fil.data, type: fil.type)
            alt += "\n" + filtekst
        }
        let f = Tolker.forslag(tekst: alt, data: store.data)
        forslag = f
        if let id = f.kontaktId { leverandor = store.data.kontakter.first { $0.id == id } }
        if let k = store.konto(f.konto) { konto = k }
        if let v = MVA(rawValue: f.mva ?? "") { mva = v }
        tekst = f.tekst ?? ""
        if let b = f.belop { belop = belopTekst(b) }
        if let d = f.dato { dato = d }
        if let d = f.forfall { forfall = d }
        kid = f.kid ?? ""
        fakturanr = f.fakturanr ?? ""
        betaltFra = store.bankkontoer.first { $0.kontokode.hasPrefix("1920") } ?? store.bankkontoer.first
        if let kt = kursTekst {
            if let k = store.konto("6864") { konto = k }
            let kat = Kurs.kategori(tekst: alt, leverandor: leverandor?.navn ?? "")
            tekst = kat == .annet || kat == .lokale ? kt : "\(kt) \(kat.rawValue.lowercased())"
        }
    }

    private func bokfor() async {
        sender = true
        defer { sender = false }
        feil = nil
        var body: [String: Any] = [
            "dato": isoTekst(dato),
            "kontant": kontant,
            "betalt": betalt,
            "linjer": [["tekst": tekst, "konto": konto?.kode ?? "", "mva": mva.rawValue, "belop": tolkBelop(belop) ?? 0]],
        ]
        if let l = leverandor { body["kontakt_id"] = l.id }
        if !kontant {
            body["forfall"] = isoTekst(forfall)
            if !fakturanr.isEmpty { body["fakturanr"] = fakturanr }
            if !kid.isEmpty { body["kid"] = kid }
        }
        if kontant || betalt, let b = betaltFra {
            body["betalt_fra"] = b.kontokode
            body["betalt_dato"] = isoTekst(betaltDato)
        }
        if let id = kilde.bilagId { body["document_id"] = id }
        if let id = kilde.vedleggId { body["vedlegg_id"] = id }
        do {
            let svar = try await API.handling("bokfor_kjop", body)
            store.melding = svar.merknad ?? "Bokført i Fiken."
            await store.last()
            lukk()
        } catch {
            feil = error.localizedDescription
        }
    }
}

/// Velg leverandør eller kunde, med søk. Kan også lage en ny kontakt i Fiken.
struct KontaktVelger: View {
    let tittel: String
    let kontakter: [Kontakt]
    @Binding var valgt: Kontakt?
    var leverandor: Bool
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var lukk
    @State private var sok = ""
    @State private var ny = false

    private var treff: [Kontakt] {
        sok.isEmpty ? kontakter : kontakter.filter { $0.navn.localizedCaseInsensitiveContains(sok) || ($0.orgnr ?? "").contains(sok) }
    }

    var body: some View {
        List(treff) { k in
            Button {
                valgt = k
                lukk()
            } label: {
                HStack {
                    VStack(alignment: .leading) {
                        Text(k.navn).foregroundStyle(.primary)
                        if let o = k.orgnr, !o.isEmpty { Text("Org.nr. \(o)").font(.footnote).foregroundStyle(.secondary) }
                    }
                    Spacer()
                    if valgt?.id == k.id { Image(systemName: "checkmark").foregroundStyle(.tint) }
                }
            }
        }
        .searchable(text: $sok, placement: .navigationBarDrawer(displayMode: .always))
        .navigationTitle(tittel)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { ny = true } label: { Label("Ny", systemImage: "plus") }
            }
        }
        .sheet(isPresented: $ny) {
            NyKontakt(navn: sok, leverandor: leverandor) { k in
                valgt = k
                lukk()
            }
            .presentationDetents([.medium])
        }
    }
}

struct NyKontakt: View {
    @State var navn: String
    var leverandor: Bool
    var ferdig: (Kontakt) -> Void
    @State private var orgnr = ""
    @State private var epost = ""
    @State private var sender = false
    @State private var feil: String?
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var lukk

    var body: some View {
        NavigationStack {
            Form {
                TextField("Navn", text: $navn)
                TextField("Org.nr. (valgfritt)", text: $orgnr).keyboardType(.numberPad)
                TextField("E-post (valgfritt)", text: $epost)
                    .keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
                if let feil { Text(feil).foregroundStyle(.red) }
            }
            .navigationTitle(leverandor ? "Ny leverandør" : "Ny kunde")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Avbryt") { lukk() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Lagre") { Task { await lagre() } }.disabled(navn.isEmpty || sender)
                }
            }
        }
    }

    private func lagre() async {
        sender = true
        defer { sender = false }
        do {
            let (data, _) = try await API.funksjon("ny_kontakt", ["navn": navn, "orgnr": orgnr, "epost": epost,
                                                                  "leverandor": leverandor, "kunde": !leverandor])
            struct Svar: Decodable { let id: Int }
            let id = try JSONDecoder().decode(Svar.self, from: data).id
            let k = Kontakt(id: id, navn: navn, orgnr: orgnr.isEmpty ? nil : orgnr, epost: epost.isEmpty ? nil : epost,
                            kunde: !leverandor, leverandor: leverandor)
            store.data.kontakter.append(k)
            ferdig(k)
            lukk()
        } catch {
            feil = error.localizedDescription
        }
    }
}

struct KontoVelger: View {
    let kontoer: [Konto]
    @Binding var valgt: Konto?
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var lukk
    @State private var sok = ""
    @State private var alle = false

    private var liste: [Konto] {
        let grunn = alle ? store.data.kontoer : kontoer
        return sok.isEmpty ? grunn : grunn.filter { $0.visning.localizedCaseInsensitiveContains(sok) }
    }

    var body: some View {
        List {
            ForEach(liste) { k in
                Button {
                    valgt = k
                    lukk()
                } label: {
                    HStack {
                        Text(k.kode).monospacedDigit().foregroundStyle(.secondary)
                        Text(k.navn ?? "").foregroundStyle(.primary)
                        Spacer()
                        if valgt?.kode == k.kode { Image(systemName: "checkmark").foregroundStyle(.tint) }
                    }
                }
            }
            Toggle("Vis alle kontoer", isOn: $alle)
        }
        .searchable(text: $sok, placement: .navigationBarDrawer(displayMode: .always), prompt: "Kontonummer eller navn")
        .navigationTitle("Konto")
    }
}
