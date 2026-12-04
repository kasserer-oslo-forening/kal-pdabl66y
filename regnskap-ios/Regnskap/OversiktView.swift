import SwiftUI

/// Oversikt: bankkontoene og hvor langt de er avstemt, det som skal betales, og kunder som ikke har betalt.
struct OversiktView: View {
    @EnvironmentObject var store: Store
    @State private var loggUt = false

    var body: some View {
        NavigationStack {
            List {
                Section("Bank") {
                    ForEach(store.data.bank) { b in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(b.navn ?? b.kontokode)
                                Spacer()
                                Text(kr(b.avstemt_saldo)).monospacedDigit()
                            }
                            Text("Avstemt til \(datoTekst(b.avstemt_dato))")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        .privacySensitive()
                    }
                }

                if !store.data.a_betale.isEmpty {
                    Section {
                        ForEach(store.data.a_betale) { a in
                            NavigationLink(value: a) {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(a.leverandor ?? "")
                                        Text(a.beskrivelse ?? forfallTekst(a.dager_til_forfall, a.forfall))
                                            .font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                    Spacer()
                                    Text(kr(a.belop)).monospacedDigit()
                                }
                            }
                        }
                    } header: {
                        Text("Registrert, ikke betalt")
                    } footer: {
                        Text("Kjøp som er ført i Fiken uten at betalingen er registrert. Ofte er de betalt, men banklinjen er ikke koblet ennå – se Superføring.")
                    }
                }

                if !store.data.utestaende.isEmpty {
                    Section("Kunder som ikke har betalt") {
                        ForEach(store.data.utestaende) { u in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(u.kunde ?? "")
                                    Text((u.dager_forfalt ?? 0) > 0 ? "\(u.dager_forfalt!) dager over forfall" : "Forfall \(datoTekst(u.forfall))")
                                        .font(.footnote)
                                        .foregroundStyle((u.dager_forfalt ?? 0) > 0 ? .orange : .secondary)
                                }
                                Spacer()
                                Text(kr(u.belop)).monospacedDigit()
                            }
                        }
                    }
                }
            }
            .navigationTitle("Oversikt")
            .navigationSubtitle(undertittel)
            .navigationDestination(for: ABetale.self) { KjopDetaljView(k: $0) }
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
        }
    }

    private var undertittel: String {
        if store.laster { return "Oppdaterer …" }
        guard let h = tidspunkt(store.data.hentet) else { return "" }
        return "Fiken hentet " + h.formatted(.relative(presentation: .named).locale(Locale(identifier: "nb_NO")))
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

/// Et registrert kjøp som ikke er betalt: hva det er, linjer og bilag
struct KjopDetaljView: View {
    let k: ABetale

    var body: some View {
        List {
            Section {
                LabeledContent("Leverandør", value: k.leverandor ?? "")
                LabeledContent("Dato", value: datoTekst(k.dato))
                LabeledContent("Forfall", value: k.forfall.map { datoTekst($0) } ?? "Ingen")
                LabeledContent("Beløp") { Text(kr(k.belop)).monospacedDigit() }
                if let kid = k.kid, !kid.isEmpty { LabeledContent("KID", value: kid) }
                if k.type == "supplier" { LabeledContent("Type", value: "Leverandørfaktura / utlegg") }
            }
            if let l = k.linjer, !l.isEmpty {
                Section("Linjer") {
                    ForEach(Array(l.enumerated()), id: \.offset) { _, x in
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
            Section {
                Text("Er dette betalt, finner du banklinjen i Superføring. Fiken foreslår da å koble den til dette kjøpet.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle(k.leverandor ?? "Kjøp")
        .navigationBarTitleDisplayMode(.inline)
    }
}
