import SwiftUI

/// Alt som skal bokføres: bilagene i Fiken-innboksen og vedlegg i kasserer-e-posten som ikke er sendt videre.
/// Hver rad viser hvilken leverandør appen tror det er, ut fra navn, filnavn og avsender.
struct InnboksView: View {
    @EnvironmentObject var store: Store
    @State private var sok = ""
    @State private var sender: Int?

    private struct EpostRad: Identifiable, Hashable {
        let epost: Epost
        let vedlegg: Vedlegg
        var id: Int { vedlegg.id }
    }

    private var bilag: [Bilag] {
        sok.isEmpty ? store.data.innboks : store.data.innboks.filter {
            [$0.navn, $0.beskrivelse, $0.filnavn].compactMap { $0 }.joined(separator: " ").localizedCaseInsensitiveContains(sok)
        }
    }
    private var epostrader: [EpostRad] {
        let alle = store.data.epost.flatMap { e in e.ubehandlede.map { EpostRad(epost: e, vedlegg: $0) } }
        return sok.isEmpty ? alle : alle.filter {
            [$0.epost.avsender, $0.epost.emne, $0.vedlegg.filnavn].compactMap { $0 }.joined(separator: " ").localizedCaseInsensitiveContains(sok)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if bilag.isEmpty && epostrader.isEmpty {
                    ContentUnavailableView(sok.isEmpty ? "Innboksen er tom" : "Ingen treff", systemImage: "tray")
                        .listRowBackground(Color.clear)
                }
                if !bilag.isEmpty {
                    Section("Fiken-innboksen (\(bilag.count))") {
                        ForEach(bilag) { b in
                            NavigationLink(value: Kilde.fiken(b)) {
                                Rad(tittel: b.tittel,
                                    under: gjett(b.navn, b.beskrivelse, b.filnavn),
                                    dato: datoTekst(b.opprettet),
                                    ikon: "doc")
                            }
                        }
                    }
                }
                if !epostrader.isEmpty {
                    Section {
                        ForEach(epostrader) { r in
                            NavigationLink(value: Kilde.epost(r.epost, r.vedlegg)) {
                                Rad(tittel: r.vedlegg.filnavn ?? "Vedlegg",
                                    under: gjett(r.epost.fra_navn, r.epost.fra, r.epost.emne, r.vedlegg.filnavn, r.vedlegg.tekst)
                                        ?? "\(r.epost.avsender) – \(r.epost.emne ?? "")",
                                    dato: datoTekst(r.epost.dato),
                                    ikon: "envelope",
                                    jobber: sender == r.vedlegg.id)
                            }
                            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                                Button { Task { await tilFiken(r.vedlegg) } } label: {
                                    Label("Til Fiken", systemImage: "tray.and.arrow.down")
                                }
                                .tint(.accentColor)
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button { ignorer(r.vedlegg) } label: { Label("Ferdig", systemImage: "checkmark") }
                                    .tint(.gray)
                            }
                            .contextMenu {
                                Button { Task { await tilFiken(r.vedlegg) } } label: {
                                    Label("Send til Fiken-innboksen", systemImage: "tray.and.arrow.down")
                                }
                                Button { ignorer(r.vedlegg) } label: { Label("Ikke et bilag – fjern", systemImage: "checkmark") }
                            }
                        }
                    } header: {
                        Text("Fra e-post (\(epostrader.count))")
                    } footer: {
                        Text("Vedlegg i kasserer-e-posten de siste 120 dagene. Sveip til høyre for å sende til Fiken-innboksen, til venstre når det ikke er et bilag.")
                    }
                }
            }
            .navigationTitle("Innboks")
            .navigationSubtitle(store.laster ? "Oppdaterer …" : "")
            .navigationDestination(for: Kilde.self) { BokforView(kilde: $0) }
            .searchable(text: $sok)
            .refreshable { await store.oppdaterFraFiken() }
        }
    }

    /// Hvilken leverandør appen tror det er, ut fra det vi vet uten å åpne filen
    private func gjett(_ deler: String?...) -> String? {
        let tekst = deler.compactMap { $0 }.joined(separator: "\n")
        if let lagret = store.gjettLager[tekst] { return lagret.isEmpty ? nil : lagret }
        let f = Tolker.forslag(tekst: tekst, data: store.data)
        var t = ""
        if let navn = f.leverandornavn, f.sikkerhet >= 0.45 {
            t = navn
            if let k = f.konto { t += " · \(store.konto(k)?.navn ?? k)" }
        }
        store.gjettLager[tekst] = t
        return t.isEmpty ? nil : t
    }

    private func tilFiken(_ v: Vedlegg) async {
        sender = v.id
        defer { sender = nil }
        do {
            _ = try await API.handling("send_til_innboks", ["vedlegg_id": v.id])
            store.melding = "Sendt til Fiken-innboksen."
            await store.last()
        } catch {
            store.feil = error.localizedDescription
        }
    }

    private func ignorer(_ v: Vedlegg) {
        if let i = store.data.epost.firstIndex(where: { ($0.vedlegg ?? []).contains(v) }),
           let j = store.data.epost[i].vedlegg?.firstIndex(of: v) {
            store.data.epost[i].vedlegg?[j].sendt = "ignorert"
        }
        Task { try? await API.ignorer(vedlegg: v.id) }
        let s = store
        store.vis(.init(tekst: "Fjernet fra innboksen") {
            try? await API.ignorer(vedlegg: v.id, angre: true)
            await s.last()
        })
    }
}

struct Rad: View {
    let tittel: String
    var under: String?
    var dato: String?
    var ikon: String
    var jobber = false

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: ikon).foregroundStyle(.secondary).frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(tittel).lineLimit(1)
                    Spacer()
                    if jobber { ProgressView() } else if let dato { Text(dato).font(.footnote).foregroundStyle(.secondary) }
                }
                if let under, !under.isEmpty {
                    Text(under).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
    }
}
