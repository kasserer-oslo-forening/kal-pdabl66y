import SwiftUI

/// Oversikt: bankkontoene, det som skal betales, kundefakturaer som ikke er betalt, og gjøremålene for økonomi.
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
                    Section("Å betale") {
                        ForEach(store.data.a_betale) { a in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(a.leverandor ?? "")
                                    Text(forfallTekst(a.dager_til_forfall, a.forfall))
                                        .font(.footnote)
                                        .foregroundStyle((a.dager_til_forfall ?? 1) < 0 ? .red : .secondary)
                                }
                                Spacer()
                                Text(kr(a.belop)).monospacedDigit()
                            }
                        }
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

                Section {
                    if store.oppgaver.isEmpty {
                        Text("Ingen gjøremål for økonomi").foregroundStyle(.secondary)
                    }
                    ForEach(store.oppgaver) { o in
                        Button { store.fullfor(o) } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 12) {
                                Image(systemName: "circle").foregroundStyle(.secondary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(o.t).foregroundStyle(.primary)
                                    if let d = o.frist ?? o.d {
                                        Text(datoTekst(d)).font(.footnote).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                        .accessibilityLabel("Fullfør: \(o.t)")
                        .swipeActions(edge: .leading, allowsFullSwipe: true) {
                            Button { store.fullfor(o) } label: { Label("Gjort", systemImage: "checkmark") }.tint(.green)
                        }
                    }
                } header: {
                    Text("Gjøremål")
                } footer: {
                    Text("Fra Gjøreliste, prosjektet «Økonomi og frikjøp». Trykk for å krysse av.")
                }
            }
            .navigationTitle("Regnskap")
            .navigationSubtitle(undertittel)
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

    private func forfallTekst(_ dager: Int?, _ forfall: String?) -> String {
        guard let dager else { return "Forfall \(datoTekst(forfall))" }
        if dager < 0 { return "\(-dager) dager over forfall" }
        if dager == 0 { return "Forfaller i dag" }
        return "Forfaller om \(dager) dager"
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

/// Banklinjer og Superføring. Fiken-API-et har ikke banklinjene, så de hentes gjennom Fikens egne
/// nettside-kall med Tors innlogging. Det kobles på i neste steg (se README).
struct BankView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ContentUnavailableView {
                        Label("Superføring kommer", systemImage: "building.columns")
                    } description: {
                        Text("Banklinjene hentes fra Fiken når du har logget inn på Fiken i appen. Det er neste steg – til da bokfører du fra Innboks, og kvitterer ut banklinjen i Fiken.")
                    }
                }
                .listRowBackground(Color.clear)
                Section("Avstemt i Fiken") {
                    ForEach(store.data.bank) { b in
                        LabeledContent(b.navn ?? b.kontokode, value: datoTekst(b.avstemt_dato))
                    }
                }
            }
            .navigationTitle("Bank")
        }
    }
}
