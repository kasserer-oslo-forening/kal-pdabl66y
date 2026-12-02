#if os(macOS)
import SwiftUI

/// Mac (Tor 2.12.2026): når et møte åpnes, blir sakslista menyen til venstre,
/// og det du klikker på (møtet, en sak eller et opptak) vises til høyre.
enum MacDetalj: Hashable {
    case oversikt(String)                       // møtet: info, forrige møte, notater, dokumenter
    case sak(String)
    case opptak(moteId: String, opptakId: String?, sakId: String?)
}

/// Sakslista som meny til venstre, med opptakene rett under saken de hører til.
struct SaksMeny: View {
    @Environment(Store.self) private var store
    let moteId: String
    @Binding var detalj: MacDetalj?
    let tilbake: () -> Void

    private var mote: Mote? { store.mote(moteId) }
    private var saker: [Sak] { store.saker[moteId] ?? [] }
    private var o: OpptakStore { OpptakStore.shared }

    var body: some View {
        List(selection: $detalj) {
            Section {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Om møtet")
                        if let m = mote {
                            Text(Dato.medTid(m.startDato)).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                } icon: { Image(systemName: "info.circle") }
                .tag(MacDetalj.oversikt(moteId))

                let hele = o.opptak(forMote: moteId).filter { !$0.gjelderEn(av: saker) }
                ForEach(hele) { op in
                    OpptakRad(opptak: op).tag(MacDetalj.opptak(moteId: moteId, opptakId: op.id, sakId: nil))
                }
                if hele.isEmpty {
                    Label(o.erAktivt(forMote: moteId) && o.aktivt?.sak_id == nil ? "Opptak pågår" : "Ta opp møtet", systemImage: "waveform")
                        .tag(MacDetalj.opptak(moteId: moteId, opptakId: nil, sakId: nil))
                }
            }

            Section {
                ForEach(saker) { sak in
                    SakRad(sak: sak)
                        .tag(MacDetalj.sak(sak.id))
                        .contextMenu {
                            ForEach(Standpunkt.allCases) { s in
                                Button(s.navn, systemImage: s.symbol) { store.settStandpunkt(sak, s) }
                            }
                            Button(sak.lest ? "Merk som ulest" : "Merk som lest", systemImage: sak.lest ? "circle.fill" : "circle") {
                                store.oppdaterSak(sak, ["lest": !sak.lest])
                            }
                            Divider()
                            Button("Ta opp denne saken", systemImage: "waveform") {
                                detalj = .opptak(moteId: moteId, opptakId: nil, sakId: sak.id)
                            }
                        }
                    ForEach(o.opptak(forSak: sak)) { op in
                        OpptakRad(opptak: op)
                            .padding(.leading, 34)
                            .tag(MacDetalj.opptak(moteId: moteId, opptakId: op.id, sakId: sak.id))
                    }
                }
                if saker.isEmpty && store.lasterMote.contains(moteId) {
                    HStack { ProgressView(); Text("Henter sakslista …").foregroundStyle(.secondary) }
                } else if saker.isEmpty {
                    Text("Ingen saksliste ennå.").foregroundStyle(.secondary)
                }
            } header: {
                Text("Saksliste")
            }
        }
        .navigationTitle(mote?.tittel ?? "Møte")
        .navigationSubtitle(mote?.organKort ?? "")
        .refreshable { await store.lastMote(moteId); await o.hent() }
        .task(id: moteId) {
            Task { await o.hent() }
            await store.lastMote(moteId)
        }
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button("Alle møter", systemImage: "chevron.backward", action: tilbake)
                    .keyboardShortcut("[", modifiers: .command)
                    .help("Tilbake til alle møter (⌘[)")
            }
        }
    }
}

/// Det som vises til høyre på Mac
struct MacDetaljVisning: View {
    @Environment(Store.self) private var store
    let detalj: MacDetalj

    var body: some View {
        NavigationStack {
            switch detalj {
            case .oversikt(let id):
                MoteView(moteId: id, sakslisteIMenyen: true)
            case .sak(let id):
                SakView(sakId: id)
            case .opptak(let moteId, let opptakId, let sakId):
                OpptakView(moteId: moteId, opptakId: opptakId, sakId: sakId)
            }
        }
    }
}
#endif
