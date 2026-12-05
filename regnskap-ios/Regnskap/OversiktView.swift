import SwiftUI

/// Oversikt (0.8): det som venter på Tor – og hver rad har et neste steg.
/// Penger vi venter på (ubetalte fakturaer: kanskje betalt / send påminnelse / krediter),
/// regninger vi skal betale (med banklinja som kan være betalingen) og bankkontoene (rett til Superføring).
struct OversiktView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var web: FikenWeb
    @EnvironmentObject var m: SuperforingModell
    @State private var loggUt = false
    @State private var paminnelse: Utestaende?
    @StateObject private var utlegg = UtleggModell()

    private var forfalte: [Utestaende] { store.data.utestaende.filter(\.forfalt) }
    private var ikkeForfalt: [Utestaende] { store.data.utestaende.filter { !$0.forfalt } }
    private var sumForfalt: Double { forfalte.reduce(0) { $0 + $1.igjen } }

    var body: some View {
        NavigationStack {
            List {
                if store.data.utestaende.isEmpty && store.data.a_betale.isEmpty && store.data.bank.isEmpty && !store.laster {
                    ContentUnavailableView("Ingenting venter på deg", systemImage: "checkmark.circle",
                                           description: Text("Alle fakturaer er betalt og alle regninger er gjort opp."))
                        .listRowBackground(Color.clear)
                }

                if !store.data.utestaende.isEmpty {
                    Section {
                        ForEach(forfalte) { u in
                            NavigationLink(value: u) { UbetaltRad(u: u) }
                                .swipeActions(edge: .leading, allowsFullSwipe: true) {
                                    Button("Påminnelse", systemImage: "paperplane") { paminnelse = u }.tint(.accentColor)
                                }
                                .contextMenu {
                                    Button("Send påminnelse …", systemImage: "paperplane") { paminnelse = u }
                                }
                        }
                        if !ikkeForfalt.isEmpty {
                            NavigationLink {
                                IkkeForfaltView(fakturaer: ikkeForfalt)
                            } label: {
                                RadInnhold(tittel: "Ikke forfalt ennå",
                                           under: "\(ikkeForfalt.count) \(ikkeForfalt.count == 1 ? "faktura" : "fakturaer") · tidligst \(datoTekst(ikkeForfalt.compactMap(\.forfall).min()))",
                                           belop: ikkeForfalt.reduce(0) { $0 + $1.igjen })
                            }
                        }
                    } header: {
                        Text(forfalte.isEmpty ? "Penger vi venter på" : "Penger vi venter på · \(kr(sumForfalt)) over forfall")
                    } footer: {
                        if !forfalte.isEmpty {
                            Text("Sveip til høyre for å sende påminnelse. Trykk for fakturaen, betalingen som kan passe og hva du kan gjøre.")
                        }
                    }
                }

                if !store.data.a_betale.isEmpty {
                    Section {
                        ForEach(store.data.a_betale) { a in
                            NavigationLink(value: a) { KjopRad(k: a) }
                        }
                    } header: {
                        Text("Regninger vi skal betale")
                    } footer: {
                        Text("Kjøp som er ført i Fiken uten at betalingen er registrert. Står det «kanskje betalt», trykk og koble banklinja.")
                    }
                }

                Section {
                    NavigationLink { UtleggView(m: utlegg) } label: { UtleggOversiktRad(m: utlegg) }
                } footer: {
                    Text("Utlegg og fakturaer folk har bedt deg betale, sjekket mot alle utbetalinger i år.")
                }

                if !store.data.bank.isEmpty {
                    Section {
                        ForEach(store.data.bank) { b in
                            Button { tilSuperforing(b) } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(b.navn ?? b.kontokode).foregroundStyle(.primary)
                                        Text(bankUnder(b)).font(.footnote).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text(kr(b.avstemt_saldo)).monospacedDigit().foregroundStyle(.secondary)
                                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                                }
                            }
                            .privacySensitive()
                        }
                    } header: {
                        Text("Bankkontoene")
                    } footer: {
                        Text("Saldoen er slik den var på avstemt dato. Trykk for å føre linjene i Superføring.")
                    }
                }
            }
            .navigationTitle("Oversikt")
            .navigationSubtitle(undertittel)
            .navigationDestination(for: ABetale.self) { KjopDetaljView(k: $0) }
            .navigationDestination(for: Utestaende.self) { FakturaOppfolgingView(u: $0) }
            .navigationDestination(for: Banklinje.self) { BanklinjeView(linje: $0) }
            .refreshable { await store.oppdaterFraFiken() }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Hent fra Fiken nå", systemImage: "arrow.clockwise") { Task { await store.oppdaterFraFiken() } }
                        Divider()
                        Button("Logg ut", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) { loggUt = true }
                    } label: {
                        Label("Mer", systemImage: "ellipsis")
                    }
                }
            }
            .confirmationDialog("Logge ut av Regnskap?", isPresented: $loggUt, titleVisibility: .visible) {
                Button("Logg ut", role: .destructive) { store.loggUt() }
            }
            .sheet(item: $paminnelse) { PaminnelseView(u: $0) }
            .task {
                // Banklinjene trengs for «kanskje betalt»
                if m.linjer.isEmpty, web.innlogget == true { await m.last() }
                if utlegg.krav.isEmpty { await utlegg.last(web: web, kontoer: m.kontoer) }
            }
        }
    }

    private func bankUnder(_ b: Bankkonto) -> String {
        var s = "Avstemt til \(datoTekst(b.avstemt_dato))"
        if m.valgt?.kontokode == b.kontokode, !m.linjer.isEmpty {
            let n = m.linjer.filter { !$0.ignorert }.count
            s += " · \(n) \(n == 1 ? "linje" : "linjer") å føre"
        }
        return s
    }

    private func tilSuperforing(_ b: Bankkonto) {
        if let k = m.kontoer.first(where: { $0.kontokode == b.kontokode }), m.valgt != k { m.valgt = k }
        store.fane = .superforing
    }

    private var undertittel: String {
        if store.laster { return "Oppdaterer …" }
        guard let h = tidspunkt(store.data.hentet) else { return "" }
        return "Fiken hentet " + h.formatted(.relative(presentation: .named).locale(Locale(identifier: "nb_NO")))
    }
}

// MARK: - Rader

/// Felles radoppsett: farget prikk, tittel, en linje som sier neste steg, beløp
struct RadInnhold: View {
    var prikk: Color? = nil
    let tittel: String
    let under: String
    var underFarge: Color = .secondary
    let belop: Double?

    var body: some View {
        HStack(spacing: 12) {
            if let prikk { Circle().fill(prikk).frame(width: 10, height: 10).accessibilityHidden(true) }
            VStack(alignment: .leading, spacing: 2) {
                Text(tittel).lineLimit(1)
                Text(under).font(.footnote).foregroundStyle(underFarge).lineLimit(2)
            }
            Spacer(minLength: 8)
            if let belop { Text(kr(belop)).monospacedDigit() }
        }
    }
}

/// Status for en ubetalt faktura: hva er neste steg?
struct FakturaStatus {
    let tekst: String
    let farge: Color
    let prikk: Color

    @MainActor static func fra(_ u: Utestaende, m: SuperforingModell) -> FakturaStatus {
        if let t = m.innbetaling(for: u) {
            return .init(tekst: "Kanskje betalt: innbetaling \(kr(t.linje.belop)) \(kortDato(t.linje.dato))", farge: .green, prikk: .green)
        }
        let dager = u.dager_forfalt ?? 0
        if !u.forfalt {
            return .init(tekst: "\(u.gjelder.isEmpty ? "" : u.gjelder + " · ")forfaller \(kortDato(u.forfall))", farge: .secondary, prikk: .gray)
        }
        if let p = Paminnelser.siste(u) {
            return .init(tekst: "Påminnelse sendt \(kortDato(p)) · \(dager) dager over forfall", farge: .secondary, prikk: .gray)
        }
        let start = u.gjelder.isEmpty ? "" : u.gjelder + " · "
        return .init(tekst: "\(start)\(dager) dager over forfall · ingen påminnelse", farge: .orange, prikk: .orange)
    }
}

struct UbetaltRad: View {
    @EnvironmentObject var m: SuperforingModell
    let u: Utestaende
    var body: some View {
        let s = FakturaStatus.fra(u, m: m)
        RadInnhold(prikk: s.prikk, tittel: u.kunde ?? "Kunde", under: s.tekst, underFarge: s.farge, belop: u.igjen)
    }
}

struct KjopRad: View {
    @EnvironmentObject var m: SuperforingModell
    let k: ABetale
    var body: some View {
        if let t = m.betaling(for: k) {
            RadInnhold(prikk: .green, tittel: k.leverandor ?? "", under: "Kanskje betalt: banklinje \(kr(abs(t.linje.belop))) \(kortDato(t.linje.dato))",
                       underFarge: .green, belop: k.belop)
        } else {
            let over = (k.dager_til_forfall ?? 0) < 0
            RadInnhold(prikk: over ? .orange : .gray, tittel: k.leverandor ?? "",
                       under: [k.beskrivelse, forfallTekst(k.dager_til_forfall, k.forfall)].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "),
                       underFarge: over ? .orange : .secondary, belop: k.belop)
        }
    }
}

/// Fakturaer som ikke har forfalt ennå (samlet bak én rad, så de ikke tar plass fra det som trenger Tor)
struct IkkeForfaltView: View {
    let fakturaer: [Utestaende]
    var body: some View {
        List {
            Section {
                ForEach(fakturaer) { u in NavigationLink(value: u) { UbetaltRad(u: u) } }
            } footer: {
                Text("Ingenting å gjøre før forfall. Kommer betalingen i banken, kobles den i Superføring.")
            }
        }
        .navigationTitle("Ikke forfalt ennå")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Tidspunkt fra Postgres («2026-12-04T14:20:11.123456+00:00»)
func tidspunkt(_ s: String?) -> Date? {
    guard let s, s.count >= 19 else { return nil }
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = TimeZone(identifier: "UTC")
    f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
    return f.date(from: String(s.prefix(19)))
}

func forfallTekst(_ dager: Int?, _ forfall: String?) -> String {
    guard let dager else { return forfall.map { "Forfall \(datoTekst($0))" } ?? "Uten forfall" }
    if dager < 0 { return "\(-dager) dager over forfall" }
    if dager == 0 { return "Forfaller i dag" }
    return "Forfaller om \(dager) dager"
}

/// «14. okt.» (med år bare når det ikke er i år)
func kortDato(_ s: String?) -> String {
    guard let d = dag(s) else { return s ?? "" }
    let nb = Locale(identifier: "nb_NO")
    if Calendar.current.isDate(d, equalTo: Date(), toGranularity: .year) {
        return d.formatted(.dateTime.day().month(.abbreviated).locale(nb))
    }
    return d.formatted(.dateTime.day().month(.abbreviated).year().locale(nb))
}

// MARK: - Registrert, ikke betalt

/// Et registrert kjøp som ikke er betalt: banklinja som kan være betalingen, linjer og bilag
struct KjopDetaljView: View {
    @EnvironmentObject var m: SuperforingModell
    let k: ABetale

    var body: some View {
        List {
            if let t = m.betaling(for: k) {
                Section {
                    NavigationLink(value: t.linje) { BanklinjeTreff(linje: t.linje) }
                } header: {
                    Text("Kanskje betalt allerede")
                } footer: {
                    Text("\(t.hvorfor). Banklinja er ikke ført, derfor står kjøpet som ubetalt. Trykk for å koble den i Superføring.")
                }
            }
            Section {
                LabeledContent("Leverandør", value: k.leverandor ?? "")
                LabeledContent("Dato", value: datoTekst(k.dato))
                LabeledContent("Forfall", value: k.forfall.map { datoTekst($0) } ?? "Ingen")
                LabeledContent("Beløp") { Text(kr(k.belop)).monospacedDigit() }
                if let kid = k.kid, !kid.isEmpty {
                    LabeledContent("KID", value: kid).contextMenu { Button("Kopier KID", systemImage: "doc.on.doc") { UIPasteboard.general.string = kid } }
                }
                if k.type == "supplier" { LabeledContent("Type", value: "Leverandørfaktura / utlegg") }
            }
            if let l = k.linjer, !l.isEmpty {
                Section("Linjer") {
                    ForEach(l, id: \.self) { x in
                        HStack(alignment: .firstTextBaseline) {
                            VStack(alignment: .leading) {
                                Text(x.tekst ?? "")
                                if let ko = x.konto { Text("Konto \(ko)").font(.footnote).foregroundStyle(.secondary) }
                            }
                            Spacer()
                            Text(kr(x.belop)).monospacedDigit()
                        }
                    }
                }
            }
            if let b = k.bilag, !b.isEmpty {
                Section("Bilag (\(b.count))") {
                    ForEach(b, id: \.sti) { f in
                        NavigationLink {
                            FikenBilagVisning(sti: f.sti, navn: f.navn ?? "Bilag")
                        } label: {
                            Label(f.navn ?? "Bilag", systemImage: "doc.text.magnifyingglass")
                        }
                    }
                }
            }
            if m.betaling(for: k) == nil {
                Section {
                    Text("Fant ingen banklinje med samme beløp i Superføring. Er regningen ikke betalt, betal den i nettbanken eller i Fiken med KID-en over.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle(k.leverandor ?? "Kjøp")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// En banklinje som kan være betalingen: dato, tekst og beløp
struct BanklinjeTreff: View {
    let linje: Banklinje
    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(linje.belop > 0 ? "Innbetaling \(kortDato(linje.dato))" : "Utbetaling \(kortDato(linje.dato))")
                Text(linje.mottaker ?? (linje.tekst.isEmpty ? linje.tittel : linje.tekst))
                    .font(.footnote).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer()
            Text((linje.belop > 0 ? "+" : "") + kr(linje.belop)).monospacedDigit()
                .foregroundStyle(linje.belop > 0 ? .green : .primary)
        }
    }
}
