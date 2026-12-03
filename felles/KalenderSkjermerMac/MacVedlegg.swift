import SwiftUI
import UniformTypeIdentifiers

/// Vedleggene på en hendelse, som i Google Kalender
struct MacVedleggListe: View {
    let vedlegg: [Vedlegg]
    var onFjern: ((Vedlegg) -> Void)? = nil
    @Environment(\.openURL) private var openURL

    var body: some View {
        ForEach(vedlegg) { v in
            HStack(spacing: 8) {
                Image(systemName: v.symbol)
                    .foregroundStyle(Theme.accent)
                    .frame(width: 18)
                Button(v.tittel) { openURL(v.url) }
                    .buttonStyle(.link)
                    .lineLimit(1)
                    .help(v.url.absoluteString)
                Spacer(minLength: 0)
                if let onFjern {
                    Button { onFjern(v) } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless)
                        .help("Fjern vedlegget fra hendelsen (filen blir liggende i Disk)")
                }
            }
            .contextMenu {
                Button("Åpne") { openURL(v.url) }
                Button("Kopier lenke") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(v.url.absoluteString, forType: .string)
                }
                if let onFjern { Divider(); Button("Fjern", role: .destructive) { onFjern(v) } }
            }
        }
    }
}

/// Knappene «Lag møtenotater» og «Legg ved» (lenke fra Disk eller fil fra Macen)
struct MacVedleggKnapper: View {
    /// Google-kontoen filene lages på (kontoen til kalenderen)
    let konto: Account?
    let tittel: String
    let start: Date
    let end: Date
    let allDay: Bool
    let sted: String
    let deltakere: [Attendee]
    let onLagt: (Vedlegg) -> Void

    @EnvironmentObject var calendar: CalendarStore
    @State private var jobber = false
    @State private var feil: Error?
    @State private var visLenke = false
    @State private var lenke = ""
    @State private var lenkeTittel = ""
    @State private var velgFil = false
    @State private var delMedDeltakere = true

    private var gjester: [Attendee] { deltakere.filter { !$0.isSelf } }

    var body: some View {
        HStack(spacing: 8) {
            Button {
                Task { await møtenotater() }
            } label: {
                Label("Lag møtenotater", systemImage: "doc.badge.plus")
            }
            .help("Lager et Google-dokument for notater og legger det ved hendelsen" + (gjester.isEmpty ? "" : ". Deltakerne får tilgang."))
            Menu {
                Button("Lenke fra Google Disk …") { visLenke = true }
                Button("Fil fra Macen …") { velgFil = true }
            } label: {
                Label("Legg ved", systemImage: "paperclip")
            }
            .fixedSize()
            if jobber { ProgressView().controlSize(.small) }
        }
        .disabled(konto == nil || jobber)
        .fileImporter(isPresented: $velgFil, allowedContentTypes: [.item], allowsMultipleSelection: true) { resultat in
            guard case .success(let filer) = resultat else { return }
            Task { await lastOpp(filer) }
        }
        .sheet(isPresented: $visLenke) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Legg ved fra Google Disk").font(.headline)
                Text("Lim inn lenken til dokumentet (Del → Kopier lenke i Disk).")
                    .font(.callout).foregroundStyle(.secondary)
                TextField("https://docs.google.com/…", text: $lenke)
                    .textFieldStyle(.roundedBorder)
                TextField("Navn (valgfritt)", text: $lenkeTittel)
                    .textFieldStyle(.roundedBorder)
                HStack {
                    Spacer()
                    Button("Avbryt") { visLenke = false }
                        .keyboardShortcut(.cancelAction)
                    Button("Legg ved") {
                        if let v = GoogleDrive.vedlegg(fraLenke: lenke, tittel: lenkeTittel) { onLagt(v) }
                        lenke = ""; lenkeTittel = ""; visLenke = false
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(GoogleDrive.vedlegg(fraLenke: lenke, tittel: lenkeTittel) == nil)
                }
            }
            .padding(20)
            .frame(width: 440)
        }
        .alert("Vedlegg", isPresented: Binding(get: { feil != nil }, set: { if !$0 { feil = nil } })) {
            if case .manglerTilgang? = feil as? GoogleDrive.Feil, let konto {
                Button("Gi tilgang til Google Disk") { Task { await calendar.grantAccess(konto) } }
            }
            Button("OK", role: .cancel) {}
        } message: {
            Text(feil.map { KalenderApp.beskriv($0) } ?? "")
        }
    }

    private func møtenotater() async {
        guard let konto else { return }
        jobber = true
        defer { jobber = false }
        do {
            let v = try await GoogleDrive.lagMøtenotater(tittel: tittel, start: start, end: end, allDay: allDay, sted: sted,
                                                       deltakere: gjester, konto: konto.id,
                                                       delMed: delMedDeltakere ? gjester.map(\.email) : [])
            onLagt(v)
            NSWorkspace.shared.open(v.url)
        } catch {
            feil = error
        }
    }

    private func lastOpp(_ filer: [URL]) async {
        guard let konto else { return }
        jobber = true
        defer { jobber = false }
        for fil in filer {
            do { onLagt(try await GoogleDrive.lastOpp(fil: fil, konto: konto.id)) }
            catch { feil = error; return }
        }
    }
}

/// Lagrer nye eller fjernede vedlegg på en hendelse som finnes (bare denne forekomsten i en serie)
enum MacVedleggLagring {
    @MainActor
    static func sett(_ vedlegg: [Vedlegg], på e: CalEvent, calendar: CalendarStore) async -> String? {
        guard let cal = calendar.calendar(e.calendarKey) else { return "Fant ikke kalenderen." }
        var d = EventDraft.editing(e)
        d.vedlegg = vedlegg
        do {
            _ = try await calendar.save(d, in: cal, scope: .this, send: false)
            return nil
        } catch {
            return KalenderApp.beskriv(error)
        }
    }
}
