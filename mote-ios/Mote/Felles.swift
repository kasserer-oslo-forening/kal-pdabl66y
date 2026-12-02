import SwiftUI
import QuickLook

// MARK: - Innlogging

struct LoginView: View {
    var ferdig: () -> Void
    @State private var epost = ""
    @State private var passord = ""
    @State private var melding = ""
    @State private var opptatt = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("Logg inn med samme konto som i Gjøreliste og de andre appene dine.")
                        .foregroundStyle(.secondary)
                }
                Section {
                    TextField("E-post", text: $epost)
                        .textContentType(.emailAddress)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Passord", text: $passord)
                        .textContentType(.password)
                }
                Section {
                    Button(opptatt ? "Logger inn …" : "Logg inn") { Task { await loggInn() } }
                        .disabled(opptatt || epost.isEmpty || passord.isEmpty)
                    if !melding.isEmpty { Text(melding).foregroundStyle(.red).font(.footnote) }
                }
            }
            .navigationTitle("Møter")
        }
    }

    private func loggInn() async {
        opptatt = true
        defer { opptatt = false }
        do {
            try await API.shared.signIn(email: epost.trimmingCharacters(in: .whitespaces).lowercased(), password: passord)
            ferdig()
        } catch { melding = error.localizedDescription }
    }
}

// MARK: - Angre-boble (som i Mail)

struct AngreBoble: View {
    @Environment(Store.self) private var store
    @State private var vis: Store.Angre?

    var body: some View {
        Group {
            if let a = vis {
                HStack(spacing: 16) {
                    Text(a.tekst).font(.subheadline)
                    Button("Angre") { a.handling(); store.angre = nil }
                        .font(.subheadline.bold())
                }
                .padding(.horizontal, 18).padding(.vertical, 12)
                .glassEffect(.regular, in: .capsule)
                .padding(.bottom, 70)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring, value: vis?.id)
        .onChange(of: store.angre?.id) { _, _ in vis = store.angre }
        .task(id: vis?.id) {
            guard vis != nil else { return }
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled { vis = nil; store.angre = nil }
        }
    }
}

// MARK: - Tekst med Markdown

/// Viser saksframstillingen som lesbar tekst på mobilen: avsnitt, fet skrift og punktlister.
struct MarkdownTekst: View {
    let tekst: String
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(avsnitt.enumerated()), id: \.offset) { _, a in
                if a.hasPrefix("### ") || a.hasPrefix("## ") {
                    Text(a.drop { $0 == "#" || $0 == " " }).font(.headline).padding(.top, 6)
                } else if a == "---" {
                    Divider()
                } else {
                    Text(attr(a))
                }
            }
        }
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var avsnitt: [String] {
        tekst.replacingOccurrences(of: "\r", with: "")
            .components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.hasPrefix("<!--") }
    }
    private func attr(_ s: String) -> AttributedString {
        let linjer = s.components(separatedBy: "\n").map { l -> String in
            let t = l.trimmingCharacters(in: .whitespaces)
            return t.hasPrefix("- ") ? "•\u{00A0}" + t.dropFirst(2) : t
        }.joined(separator: "\n")
        return (try? AttributedString(markdown: linjer, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(linjer)
    }
}

// MARK: - Merker

struct StatusMerke: View {
    let status: String
    var body: some View {
        switch status {
        case "ny": merke("Ny", .blue)
        case "endret": merke("Endret", .orange)
        case "trukket": merke("Trukket", .secondary)
        case "utsatt": merke("Utsatt", .secondary)
        default: EmptyView()
        }
    }
    private func merke(_ t: String, _ farge: Color) -> some View {
        Text(t).font(.caption2.bold()).foregroundStyle(farge)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(farge.opacity(0.15), in: .capsule)
    }
}

// MARK: - Åpne originaldokument

/// Åpner originalen i Kvikkvisning (lagret fil) eller e-posten/Drive-dokumentet i nettleseren.
struct DokumentRad: View {
    @Environment(Store.self) private var store
    @Environment(\.openURL) private var openURL
    let dok: Dokument
    @State private var forhand: URL?
    @State private var henter = false
    @State private var feil = false

    var body: some View {
        Button {
            guard !henter else { return }
            Task {
                henter = true
                defer { henter = false }
                do {
                    if let u = try await store.apne(dok) {
                        if u.isFileURL { forhand = u } else { openURL(u) }
                    } else { feil = true }
                } catch {
                    // Fikk ikke hentet filen: åpne e-posten/Drive i stedet, ellers si fra.
                    if let k = dok.kilde.flatMap(URL.init(string:)), k.scheme?.hasPrefix("http") == true { openURL(k) } else { feil = true }
                }
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: dok.symbol).foregroundStyle(.tint).frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(dok.filnavn).lineLimit(2)
                    HStack(spacing: 6) {
                        Text(dok.rolleNavn)
                        Text(Dato.kort(Dato.les(dok.mottatt)))
                        if dok.status == "behandles" || dok.status == "ny" { Text("· Leses av KI …") }
                        if dok.status == "feilet" { Text("· Kunne ikke leses").foregroundStyle(.red) }
                    }
                    .font(.caption).foregroundStyle(.secondary)
                    if let s = dok.sammendrag { Text(s).font(.caption).foregroundStyle(.secondary).lineLimit(3) }
                }
                Spacer(minLength: 0)
                if henter { ProgressView() }
            }
        }
        .foregroundStyle(.primary)
        .quickLookPreview($forhand)
        .alert("Kunne ikke åpne dokumentet", isPresented: $feil) {
            Button("OK", role: .cancel) {}
        } message: { Text("Originalen ble ikke funnet. Prøv igjen senere.") }
        .accessibilityHint("Åpner originaldokumentet")
    }
}

// MARK: - KI-svar

struct SamtaleBoble: View {
    let s: Samtale
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(s.sporsmal).font(.subheadline.bold())
            if let svar = s.svar { MarkdownTekst(tekst: svar).font(.subheadline) }
        }
        .padding(.vertical, 4)
    }
}

/// Ark for å stille KI et spørsmål om et møte eller en sak, med forslag til vanlige spørsmål.
struct KIArk: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var lukk
    var moteId: String?
    var sakId: String?
    var tittel: String
    var forslag: [String]
    var startSporsmal: String?

    @State private var samtaler: [Samtale] = []
    @State private var tekst = ""
    @State private var venter = false
    @State private var feil: String?

    var body: some View {
        NavigationStack {
            List {
                if samtaler.isEmpty && !venter {
                    Section("Forslag") {
                        ForEach(forslag, id: \.self) { f in
                            Button(f) { Task { await send(f) } }
                        }
                    }
                }
                ForEach(samtaler) { s in Section { SamtaleBoble(s: s) } }
                if venter {
                    Section { HStack { ProgressView(); Text("Claude leser sakspapirene …").foregroundStyle(.secondary) } }
                }
                if let feil { Section { Text(feil).foregroundStyle(.red).font(.footnote) } }
                Section {
                    TextField("Spør om noe …", text: $tekst, axis: .vertical)
                        .lineLimit(1...5)
                        .onSubmit { Task { await send(tekst) } }
                    Button("Send", systemImage: "paperplane") { Task { await send(tekst) } }
                        .disabled(tekst.trimmingCharacters(in: .whitespaces).isEmpty || venter)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(tittel)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Lukk", systemImage: "xmark") { lukk() }
                }
            }
            .task {
                samtaler = await store.samtaler(moteId: moteId, sakId: sakId)
                if let s = startSporsmal { await send(s) }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func send(_ q: String) async {
        let q = q.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, !venter else { return }
        tekst = ""
        venter = true
        feil = nil
        defer { venter = false }
        do { samtaler.append(try await store.spor(q, moteId: moteId, sakId: sakId)) }
        catch { feil = error.localizedDescription }
    }
}

// MARK: - Import fra «Del»

struct ImportArk: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var lukk
    let fil: URL
    @State private var valgt: String? = nil
    @State private var sender = false
    @State private var feil: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Label(fil.lastPathComponent, systemImage: "doc")
                } footer: {
                    Text("Claude leser dokumentet, finner sakene og legger dem inn i møtet. Originalen lagres, så du kan åpne den senere.")
                }
                Section("Hvilket møte?") {
                    Picker("Møte", selection: $valgt) {
                        Text("La Claude finne møtet").tag(String?.none)
                        ForEach(store.kommende + store.tidligere.prefix(10)) { m in
                            Text("\(m.tittel) – \(Dato.kort(m.startDato))").tag(Optional(m.id))
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
                if let feil { Section { Text(feil).foregroundStyle(.red) } }
            }
            .navigationTitle("Legg til sakspapir")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Avbryt") { lukk() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(sender ? "Sender …" : "Legg til") {
                        Task {
                            sender = true
                            defer { sender = false }
                            do {
                                try await store.lastOpp(fil: fil, moteId: valgt)
                                lukk()
                                try? await Task.sleep(for: .seconds(20))
                                await store.lastMoter()
                            } catch { feil = error.localizedDescription }
                        }
                    }
                    .disabled(sender)
                }
            }
            .task { if store.moter.isEmpty { await store.lastMoter() } }
        }
    }
}
