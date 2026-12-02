import SwiftUI
import UserNotifications

enum Route: Hashable {
    case record(auto: Bool)
    case session(String)
}

// MARK: - Start: innlogging eller listen

struct RootView: View {
    @Environment(SessionStore.self) private var store
    @AppStorage("skipLogin") private var skipLogin = false

    var body: some View {
        if store.loggedIn || skipLogin {
            ContentView()
        } else {
            LoginView(onSkip: { skipLogin = true })
        }
    }
}

struct LoginView: View {
    @Environment(SessionStore.self) private var store
    var onSkip: (() -> Void)?
    @State private var email = ""
    @State private var password = ""
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("Logg inn med samme e-post og passord som gjørelista. Da synkes opptakene mellom iPhone, PC og nettleser, og Gemini-nøkkelen hentes automatisk.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Section {
                    TextField("E-post", text: $email)
                        .textContentType(.username).keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField("Passord", text: $password).textContentType(.password)
                }
                if let error { Section { Text(error).foregroundStyle(.red) } }
                Section {
                    Button(busy ? "Logger inn …" : "Logg inn") {
                        Task {
                            busy = true; error = nil
                            do { try await store.signIn(email: email, password: password) }
                            catch { self.error = "Feil e-post eller passord." }
                            busy = false
                        }
                    }
                    .disabled(busy || email.isEmpty || password.isEmpty)
                    if let onSkip { Button("Fortsett uten synk", action: onSkip).foregroundStyle(.secondary) }
                }
            }
            .navigationTitle("Referat")
        }
    }
}

// MARK: - Liste over opptak

struct ContentView: View {
    @Environment(SessionStore.self) private var store
    @Environment(\.scenePhase) private var phase
    @State private var search = ""
    @State private var showSettings = false
    @State private var path: [Route] = []
    @State private var slettes: RecSession?
    @State private var angre: RecSession?
    @State private var skjult: Set<String> = []
    @Environment(\.horizontalSizeClass) private var bredde
    /// Det som vises til høyre på den indre skjermen (Tor 30.11.2026: opptakene til venstre, opptaket til høyre)
    @State private var valgt: Route?
    private let launch = LaunchAction.shared

    private var filtered: [RecSession] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        let list = store.sessions.filter { $0.hasContent && !skjult.contains($0.id) }.sorted { $0.date > $1.date }
        guard !q.isEmpty else { return list }
        return list.filter { s in
            (s.title + " " + s.segments.map(\.text).joined(separator: " ") + " " + s.notes.map { $0.text + " " + ($0.answer ?? "") }.joined(separator: " "))
                .lowercased().contains(q)
        }
    }

    /// Skjuler opptaket med en gang og sletter det først når angre-tiden er ute.
    private func slettMedAngre(_ s: RecSession) {
        withAnimation(.snappy) { skjult.insert(s.id); angre = s }
        Task {
            try? await Task.sleep(for: .seconds(6))
            guard skjult.contains(s.id) else { return }   // angret
            store.delete(ids: [s.id])
            skjult.remove(s.id)
            if angre?.id == s.id { withAnimation(.snappy) { angre = nil } }
        }
    }

    private func handleLaunch() {
        guard launch.startRequested else { return }
        launch.startRequested = false
        if bredde == .regular { valgt = .record(auto: true) } else { path = [.record(auto: true)] }
    }

    var body: some View {
        Group {
            if bredde == .regular {
                NavigationSplitView {
                    liste
                } detail: {
                    NavigationStack {
                        if let r = valgt { mal(r).id(r) } else {
                            ContentUnavailableView("Velg et opptak", systemImage: "waveform", description: Text("Eller start et nytt."))
                        }
                    }
                }
            } else {
                NavigationStack(path: $path) {
                    liste.navigationDestination(for: Route.self) { mal($0) }
                }
            }
        }
        .sheet(isPresented: $showSettings) { SettingsView() }
        .onAppear { handleLaunch() }
        .onChange(of: launch.startRequested) { _, _ in handleLaunch() }
        .task {
            await store.pullSettings()
            // Hent endringer fra de andre enhetene jevnlig mens appen er åpen
            while !Task.isCancelled {
                if phase == .active { Transkripsjon.shared.start(); await store.pull() }
                try? await Task.sleep(for: .seconds(10))
            }
        }
    }

    @ViewBuilder private func mal(_ route: Route) -> some View {
        switch route {
        case .record(let auto): RecordView(autostart: auto)
        case .session(let id): SessionDetail(id: id)
        }
    }

    /// Smal skjerm: vanlig lenke. Bred skjerm: velger det som vises til høyre.
    /// Opptaket går videre om du velger et annet; den røde raden tar deg tilbake (Tor 1.12.2026).
    @ViewBuilder private func lenke<L: View>(_ route: Route, @ViewBuilder label: () -> L) -> some View {
        if bredde == .regular {
            Button {
                valgt = route
            } label: { label() }
            .tint(.primary)
            .listRowBackground(valgt == route ? Color.accentColor.opacity(0.15) : nil)
        } else {
            NavigationLink(value: route) { label() }
        }
    }

    private var liste: some View {
            List {
                // Mens et opptak går: rød rad øverst som tar deg tilbake til opptaket, som i Taleopptak (Tor 1.12.2026)
                if let r = store.opptaker, r.isRecording {
                    Section {
                        lenke(.record(auto: false)) {
                            HStack {
                                Image(systemName: "record.circle.fill")
                                    .symbolEffect(.pulse, isActive: true)
                                Text(r.session.title.isEmpty ? "Opptak pågår" : r.session.title).lineLimit(1)
                                Spacer()
                                Text(stamp(r.elapsed)).monospacedDigit()
                            }
                            .font(.headline)
                            .foregroundStyle(.red)
                        }
                        .accessibilityLabel("Opptak pågår, \(stamp(r.elapsed)). Gå til opptaket")
                    }
                }
                Section {
                    lenke(.record(auto: false)) {
                        Label("Nytt opptak", systemImage: "record.circle")
                            .font(.headline)
                            .foregroundStyle(.red)
                    }
                }
                Section {
                    if filtered.isEmpty {
                        Text(search.isEmpty ? "Ingen opptak ennå" : "Ingen treff").foregroundStyle(.secondary)
                    }
                    ForEach(filtered) { s in
                        lenke(store.opptakPagar && store.opptaker?.session.id == s.id ? .record(auto: false) : .session(s.id)) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(s.title.isEmpty ? "Uten tittel" : s.title).font(.headline)
                                Text("\(s.date.formatted(date: .abbreviated, time: .shortened)) · \(stamp(s.dur))")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        // Et opptak kan ikke tas opp igjen: sveip spør først, og du kan angre etterpå (Tor 1.12.2026)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) { slettes = s } label: { Label("Slett", systemImage: "trash") }
                        }
                        .contextMenu {
                            ShareLink(item: s.exportText) { Label("Del referatet", systemImage: "square.and.arrow.up") }
                            Button(role: .destructive) { slettes = s } label: { Label("Slett opptaket", systemImage: "trash") }
                        }
                    }
                } header: {
                    HStack {
                        Text("Tidligere opptak")
                        Spacer()
                        if store.loggedIn { Text(store.syncStatus).font(.caption2) }
                    }
                }
            }
            .confirmationDialog("Slette opptaket?", isPresented: Binding(get: { slettes != nil }, set: { if !$0 { slettes = nil } }),
                                titleVisibility: .visible, presenting: slettes) { s in
                Button("Slett «\(s.title.isEmpty ? "Uten tittel" : s.title)»", role: .destructive) { slettMedAngre(s) }
                Button("Avbryt", role: .cancel) {}
            } message: { _ in
                Text("Lyd, transkripsjon og sammendrag slettes. Du kan angre i noen sekunder.")
            }
            .overlay(alignment: .bottom) {
                if let a = angre {
                    AngreBoble(tekst: "Opptaket er slettet") { withAnimation(.snappy) { skjult.remove(a.id); angre = nil } }
                }
            }
            .sensoryFeedback(.warning, trigger: angre?.id)
            .searchable(text: $search, prompt: "Søk i opptak og notater")
            .refreshable { await store.pull() }
            .navigationTitle("Referat")
            .toolbar {
                Button { showSettings = true } label: { Image(systemName: "gearshape") }
                    .accessibilityLabel("Innstillinger")
            }
    }
}

// MARK: - Opptak

/// Henter opptakeren fra appen (SessionStore), så opptaket lever videre når du forlater skjermen.
struct RecordView: View {
    var autostart = false
    @Environment(SessionStore.self) private var store
    @State private var rec: Recorder?

    var body: some View {
        Group {
            if let rec { OpptakSkjerm(rec: rec, autostart: autostart) } else { ProgressView() }
        }
        .onAppear { if rec == nil { rec = store.hentOpptaker() } }
    }
}

struct OpptakSkjerm: View {
    @Bindable var rec: Recorder
    var autostart = false
    @Environment(SessionStore.self) private var store
    @AppStorage("chunkSeconds") private var chunkSeconds = 60.0
    @State private var noteText = ""
    @State private var anchor: Int?
    @State private var confirmStop = false
    @State private var folger = true
    @State private var nyTekst = false
    @AppStorage("geminiModel") private var model = "gemini-flash-latest"
    @FocusState private var noteFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        TextField("Tittel (lages automatisk)", text: $rec.session.title)
                            .textFieldStyle(.roundedBorder)

                        // Start er stor her. Stopp ligger øverst i søylen og må bekreftes, så den ikke trykkes ved et uhell
                        // mens Tor skriver notater (Tor 30.11.2026, se motelogg-ios/DESIGN.md).
                        HStack(spacing: 18) {
                            if !rec.isRecording {
                                Button { Task { await startRecording() } } label: {
                                    Text("Start")
                                        .font(.headline).foregroundStyle(.white)
                                        .frame(width: 82, height: 82)
                                        .background(Circle().fill(Color.red))
                                }
                                .accessibilityLabel("Start opptak")
                            } else if rec.isPaused {
                                // Pause (1.3): stor knapp for å fortsette der Start sto
                                Button { Task { await rec.fortsett() } } label: {
                                    Text("Fortsett")
                                        .font(.subheadline.bold()).foregroundStyle(.white)
                                        .frame(width: 82, height: 82)
                                        .background(Circle().fill(Color.red))
                                }
                                .accessibilityLabel("Fortsett opptaket")
                            } else {
                                Button { rec.pause() } label: {
                                    Image(systemName: "pause.fill")
                                        .font(.largeTitle)
                                        .foregroundStyle(.red)
                                        .symbolEffect(.pulse, isActive: rec.isRecording)
                                        .frame(width: 82, height: 82)
                                        .background(Circle().stroke(Color.red, lineWidth: 3))
                                }
                                .accessibilityLabel("Pause opptaket")
                            }
                            VStack(alignment: .leading) {
                                Text(stamp(rec.elapsed)).font(.largeTitle.monospacedDigit().bold())
                                Text(rec.statusText).foregroundStyle(.secondary)
                            }
                        }
                        if let e = rec.lastError ?? Transkripsjon.shared.sisteFeil { Text(e).foregroundStyle(.red).font(.callout) }
                        if !rec.isRecording && Transkripsjon.shared.harLyd(rec.session.id) {
                            LydSpiller(opptak: rec.session.id, tittel: rec.session.title)
                        }

                        // Når opptaket er stoppet, er sammendraget det viktigste: det står da øverst (Tor 1.12.2026)
                        if !rec.isRecording && (summarizing || rec.session.summary != nil || summaryError != nil) {
                            SummaryView(session: rec.session, busy: summarizing, error: summaryError) { Task { await summarize() } }
                        }
                        Text("Transkripsjon").font(.headline)
                        TranscriptView(session: $rec.session, live: rec.liveMinute, anchor: $anchor,
                                       placeholder: "Teksten kommer omtrent hvert \(Int(chunkSeconds)). sekund. Du kan låse skjermen.",
                                       spillFra: !rec.isRecording && Transkripsjon.shared.harLyd(rec.session.id)
                                           ? { t in Task { await Avspiller.shared.spill(rec.session.id, tittel: rec.session.title, fra: t) } } : nil)

                        if rec.isRecording || !(summarizing || rec.session.summary != nil || summaryError != nil) {
                            SummaryView(session: rec.session, busy: summarizing, error: summaryError) { Task { await summarize() } }
                        }
                        Color.clear.frame(height: 1).id("bottom")
                    }
                    .padding()
                }
                // Følg bunnen bare når du allerede er der; ellers «Ny tekst ↓» (Tor 30.11.2026)
                .modifier(FolgBunn(folger: $folger))
                .onChange(of: rec.session.segments.count) { _, _ in
                    if folger { withAnimation { proxy.scrollTo("bottom", anchor: .bottom) } } else { nyTekst = true }
                }
                .overlay(alignment: .bottom) {
                    if nyTekst && !folger {
                        Button {
                            withAnimation { proxy.scrollTo("bottom", anchor: .bottom) }
                            nyTekst = false
                        } label: { Label("Ny tekst", systemImage: "arrow.down") }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .padding(.bottom, 8)
                            .transition(.opacity)
                    }
                }
            }
            NoteComposer(text: $noteText, anchor: $anchor, focused: $noteFocused, isLive: rec.isRecording) {
                rec.addNote(noteText, minute: anchor)
                noteText = ""; anchor = nil
            }
        }
        // Tilbake og sveip fra venstre kant virker alltid; opptaket fortsetter (Tor 1.12.2026)
        .navigationTitle("Opptak")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // Øverst i søylen: Stopp (med bekreftelse) og rask velger for språkmodell, som på nettappen.
            if rec.isRecording {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { confirmStop = true } label: { Image(systemName: "stop.fill") }
                        .tint(.red)
                        .accessibilityLabel("Stopp opptaket")
                        .confirmationDialog("Stoppe opptaket?", isPresented: $confirmStop, titleVisibility: .visible) {
                            Button("Stopp og lag referat", role: .destructive) { stopRecording() }
                            Button("Fortsett opptaket", role: .cancel) {}
                        } message: {
                            Text("Referatet lages når siste bit er transkribert.")
                        }
                }
            }
            ToolbarItem(placement: .topBarTrailing) { ModelMenu(model: $model) }
        }
        .sensoryFeedback(.impact(weight: .medium), trigger: rec.isRecording)
        .sensoryFeedback(.impact(weight: .light), trigger: rec.isPaused)
        .task {
            if autostart && !rec.isRecording && !rec.session.hasContent { await startRecording() }
        }
    }

    private var summarizing: Bool { store.oppsummerer.contains(rec.session.id) }
    private var summaryError: String? { store.oppsummeringsfeil[rec.session.id] }

    private func startRecording() async { await store.startOpptak(rec, chunk: chunkSeconds) }

    private func stopRecording() { store.stoppOpptak(rec) }

    private func summarize() async { await store.oppsummer(rec) }
}

// MARK: - Et lagret opptak (oppdateres når det endres på en annen enhet)

struct SessionDetail: View {
    let id: String
    @Environment(SessionStore.self) private var store
    @State private var anchor: Int?
    @State private var noteText = ""
    @State private var summarizing = false
    @State private var summaryError: String?
    @AppStorage("geminiModel") private var model = "gemini-flash-latest"
    @FocusState private var noteFocused: Bool

    private var binding: Binding<RecSession> {
        Binding(get: { store.session(id) ?? RecSession() }, set: { store.upsert($0) })
    }

    var body: some View {
        let s = binding.wrappedValue
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    TextField("Tittel", text: binding.title).font(.title2.bold())
                    Text("\(s.date.formatted(date: .long, time: .shortened)) · \(stamp(s.dur))").foregroundStyle(.secondary)
                    if Transkripsjon.shared.harLyd(id) && store.opptaker?.session.id != id {
                        LydSpiller(opptak: id, tittel: s.title)
                    }
                    SummaryView(session: s, busy: summarizing, error: summaryError) { Task { await summarize() } }
                    HStack {
                        Text("Transkripsjon").font(.headline)
                        Spacer()
                        let venter = Transkripsjon.shared.ventende(id)
                        if venter > 0 {
                            Label("\(venter) bit(er) venter", systemImage: "clock.arrow.circlepath")
                                .font(.footnote).foregroundStyle(.secondary)
                        } else if Transkripsjon.shared.harLyd(id) {
                            Button("Transkriber på nytt") { Transkripsjon.shared.transkriberPaaNytt(id) }
                                .font(.footnote)
                        }
                    }
                    TranscriptView(session: binding, live: nil, anchor: $anchor, placeholder: "Ingen tekst.",
                                   spillFra: Transkripsjon.shared.harLyd(id) && !store.opptakPagar
                                       ? { t in Task { await Avspiller.shared.spill(id, tittel: s.title, fra: t) } } : nil)
                }
                .padding()
            }
            NoteComposer(text: $noteText, anchor: $anchor, focused: $noteFocused, isLive: false) { addNote() }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { ModelMenu(model: $model) }
            ToolbarItem(placement: .topBarTrailing) { ShareLink(item: s.exportText) }
        }
        .navigationBarTitleDisplayMode(.inline)
    }

    private func addNote() {
        var text = noteText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        var x = binding.wrappedValue
        let kind = text.hasPrefix("?") ? "q" : "note"
        if kind == "q" { text = String(text.dropFirst()).trimmingCharacters(in: .whitespaces) }
        let t = anchor.map { Double($0 * 60) + 30 } ?? x.dur
        x.notes.append(Note(id: newId(), t: t, text: text, kind: kind, answer: ""))
        binding.wrappedValue = x
        noteText = ""; anchor = nil
    }

    private func summarize() async {
        summarizing = true; summaryError = nil
        do {
            var x = binding.wrappedValue
            let m = try await Gemini.summarize(x)
            x.summary = m
            if x.title.isEmpty, let t = m.title { x.title = t }
            binding.wrappedValue = x
        } catch { summaryError = error.localizedDescription }
        summarizing = false
    }
}

// MARK: - Transkripsjon per minutt, med notater og spørsmål

struct TranscriptView: View {
    @Binding var session: RecSession
    var live: Int?
    @Binding var anchor: Int?
    var placeholder: String
    /// Trykk på tidsmerket spiller av fra der (1.3). nil = ingen lyd på telefonen.
    var spillFra: ((Double) -> Void)? = nil

    var body: some View {
        let blocks = session.blocks(live: live)
        let a = Avspiller.shared
        let spillerMinutt: Int? = a.opptak == session.id && (a.spiller || a.tid > 0) ? Int(a.tid / 60) : nil
        if blocks.isEmpty {
            Text(placeholder).foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(blocks) { b in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .top, spacing: 10) {
                            if let spillFra {
                                Button { spillFra(Double(b.id * 60)) } label: {
                                    Text(stamp(Double(b.id * 60)))
                                        .font(.caption.monospacedDigit())
                                        .frame(width: 44, height: 44, alignment: .topLeading)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("Spill av fra \(stamp(Double(b.id * 60)))")
                            } else {
                                Text(stamp(Double(b.id * 60)))
                                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                    .frame(width: 44, alignment: .leading)
                            }
                            VStack(alignment: .leading) {
                                let text = b.segs.map { $0.status == "fail" ? "[en bit kunne ikke transkriberes]" : $0.text }.joined(separator: " ")
                                if !text.isEmpty { Text(text).textSelection(.enabled) }
                                if b.id == live {
                                    Text(b.segs.isEmpty ? "Lytter … teksten kommer snart" : "Lytter …").italic().foregroundStyle(.secondary)
                                }
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(8)
                        .background(RoundedRectangle(cornerRadius: 8).fill(anchor == b.id ? Color.blue.opacity(0.15)
                                                                          : spillerMinutt == b.id ? Color.red.opacity(0.10) : Color.clear))
                        .contentShape(Rectangle())
                        .onTapGesture { anchor = (anchor == b.id || b.id == live) ? nil : b.id }

                        ForEach(b.notes) { n in
                            NoteRow(note: n, answer: answerBinding(n.id)) {
                                session.notes.removeAll { $0.id == n.id }
                            }
                            .padding(.leading, 54)
                        }
                    }
                }
            }
        }
    }

    private func answerBinding(_ id: String) -> Binding<String> {
        Binding(
            get: { session.notes.first { $0.id == id }?.answer ?? "" },
            set: { v in if let i = session.notes.firstIndex(where: { $0.id == id }) { session.notes[i].answer = v } }
        )
    }
}

struct NoteRow: View {
    let note: Note
    @Binding var answer: String
    var onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("\(note.kind == "q" ? "SPØRSMÅL" : "NOTAT") · \(stamp(note.t))")
                    .font(.caption2.bold()).foregroundStyle(.secondary)
                Spacer()
            }
            Text(note.text)
            if note.kind == "q" {
                TextField("Svar …", text: $answer, axis: .vertical).textFieldStyle(.roundedBorder)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(note.kind == "q" ? Color.yellow.opacity(0.2) : Color.blue.opacity(0.12)))
        // Slett med langt trykk, ikke en liten knapp man kan treffe ved et uhell (Tor 1.12.2026)
        .contextMenu {
            Button { UIPasteboard.general.string = note.text } label: { Label("Kopier", systemImage: "doc.on.doc") }
            Button(role: .destructive, action: onDelete) { Label(note.kind == "q" ? "Slett spørsmålet" : "Slett notatet", systemImage: "trash") }
        }
    }
}

/// Liten boble nederst med «Angre», som i Mail (Tor 1.12.2026: angre-boble, ikke risting).
struct AngreBoble: View {
    let tekst: String
    let angre: () -> Void
    var body: some View {
        HStack(spacing: 12) {
            Text(tekst).font(.subheadline).lineLimit(1)
            Button("Angre", action: angre)
                .font(.subheadline.bold())
                .frame(minHeight: 44)
        }
        .padding(.horizontal, 18)
        .background(.regularMaterial, in: Capsule())
        .padding(.bottom, 8)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}

struct NoteComposer: View {
    @Binding var text: String
    @Binding var anchor: Int?
    var focused: FocusState<Bool>.Binding
    var isLive: Bool
    var onAdd: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(anchor.map { "Knyttes til minuttet \(stamp(Double($0 * 60)))" } ?? (isLive ? "Notatet havner i minuttet som pågår" : "Notatet havner i siste minutt"))
                    .font(.caption).foregroundStyle(.secondary)
                if anchor != nil { Button("Fjern") { anchor = nil }.font(.caption) }
            }
            HStack {
                TextField("Notat … eller ?spørsmål", text: $text)
                    .textFieldStyle(.roundedBorder)
                    .focused(focused)
                    .submitLabel(.done)
                    .onSubmit(onAdd)
                Button("Legg til", action: onAdd)
                    .buttonStyle(.bordered)
                    .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(.horizontal).padding(.vertical, 8)
        .background(.bar)
    }
}

// MARK: - Oppsummering

struct SummaryView: View {
    let session: RecSession
    var busy: Bool
    var error: String?
    var onSummarize: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Oppsummering").font(.headline)
                Spacer()
                Button(busy ? "Oppsummerer …" : (session.summary == nil ? "Oppsummer" : "Lag på nytt"), action: onSummarize)
                    .buttonStyle(.borderedProminent)
                    .disabled(busy || !session.hasContent)
            }
            if let error { Text(error).foregroundStyle(.red).font(.callout) }
            if let m = session.summary {
                VStack(alignment: .leading, spacing: 12) {
                    if let type = m.type, !type.isEmpty {
                        Text(type).font(.caption.bold())
                            .padding(.horizontal, 10).padding(.vertical, 3)
                            .background(Capsule().fill(Color.secondary.opacity(0.2)))
                    }
                    if let s = m.summary {
                        VStack(alignment: .leading, spacing: 4) { Text("Sammendrag").font(.subheadline.bold()); Text(s) }
                    }
                    bullets("Hovedpunkter", m.keyPoints)
                    bullets("Beslutninger", m.decisions)
                    bullets("Oppgaver", m.tasks?.map { t in
                        let who = (t.who ?? "").isEmpty ? "Uavklart hvem" : (t.who ?? "")
                        let due = (t.due ?? "").isEmpty ? "" : " (frist \(t.due ?? ""))"
                        return "\(who): \(t.what)\(due)"
                    })
                    bullets("Spørsmål og svar", m.qa?.map { "\($0.q)\n→ \(($0.a ?? "").isEmpty ? "Ikke besvart" : ($0.a ?? ""))" })
                    bullets("Mine notater", m.notes)
                    bullets("Uavklart / til oppfølging", m.open)
                }
                .textSelection(.enabled)
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 14).fill(Color(.secondarySystemBackground)))
            } else if !busy {
                Text("Oppsummeringen lages automatisk når du trykker Stopp.").foregroundStyle(.secondary).font(.callout)
            }
        }
    }

    @ViewBuilder private func bullets(_ title: String, _ items: [String]?) -> some View {
        if let items, !items.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.subheadline.bold())
                ForEach(Array(items.enumerated()), id: \.offset) { _, x in Text("• " + x) }
            }
        }
    }
}

// MARK: - Rask velger for språkmodell (øverst, som på nettappen)

struct ModelMenu: View {
    @Binding var model: String
    @Environment(SessionStore.self) private var store

    static let choices: [(id: String, name: String)] = [
        ("gemini-flash-latest", "Gemini Flash (anbefalt)"),
        ("gemini-3.5-flash", "Gemini 3.5 Flash"),
        ("gemini-3-flash-preview", "Gemini 3 Flash (forhåndsvisning)"),
        ("gemini-flash-lite-latest", "Gemini Flash-Lite (raskest)"),
    ]

    var body: some View {
        Menu {
            Picker("Språkmodell", selection: Binding(get: { model.isEmpty ? "gemini-flash-latest" : model },
                                                     set: { model = $0; Task { await store.pushSettings() } })) {
                ForEach(Self.choices, id: \.id) { Text($0.name).tag($0.id) }
                if !Self.choices.contains(where: { $0.id == model }), !model.isEmpty {
                    Text(model).tag(model)
                }
            }
        } label: {
            Image(systemName: "sparkles")
        }
        .accessibilityLabel("Språkmodell: \(Self.choices.first { $0.id == model }?.name ?? model)")
    }
}

// MARK: - Innstillinger

struct SettingsView: View {
    @Environment(SessionStore.self) private var store
    @State private var key = GeminiNokkel.verdi
    @AppStorage("geminiModel") private var model = "gemini-flash-latest"
    @AppStorage("chunkSeconds") private var chunkSeconds = 60.0
    @AppStorage("vocab") private var vocab = ""
    @AppStorage("skipLogin") private var skipLogin = false
    @AppStorage("lydDager") private var lydDager = 90
    @State private var lydPlass = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if store.loggedIn {
                        Label("Logget inn – synker", systemImage: "checkmark.icloud")
                        Button("Logg ut", role: .destructive) { store.signOut(); skipLogin = false }
                    } else {
                        Button("Logg inn for synk") { skipLogin = false; dismiss() }
                    }
                } header: { Text("Synk") }
                Section {
                    SecureField("API-nøkkel", text: $key)
                        .onChange(of: key) { _, k in GeminiNokkel.verdi = k.trimmingCharacters(in: .whitespacesAndNewlines); Transkripsjon.shared.start() }
                    Link("Hent nøkkelen: aistudio.google.com/apikey (prosjekt Nettsidene)", destination: URL(string: "https://aistudio.google.com/apikey")!)
                        .font(.footnote)
                    TextField("Modell", text: $model).autocorrectionDisabled().textInputAutocapitalization(.never)
                } header: { Text("Gemini") } footer: { Text("Nøkkelen deles automatisk mellom enhetene når du er logget inn.") }
                Section {
                    TextField("Ord og navn, komma mellom", text: $vocab, axis: .vertical)
                } header: { Text("Ord og navn") } footer: { Text("Hjelper transkripsjonen å skrive navn og fagord riktig.") }
                Section {
                    Stepper("Sekunder per bit: \(Int(chunkSeconds))", value: $chunkSeconds, in: 10...120, step: 10)
                    Picker("Behold lyden", selection: $lydDager) {
                        Text("30 dager").tag(30)
                        Text("90 dager").tag(90)
                        Text("1 år").tag(365)
                        Text("Alltid").tag(0)
                    }
                    .onChange(of: lydDager) { _, _ in Transkripsjon.shared.ryddGammelLyd(); lydPlass = Self.plass() }
                    LabeledContent("Lyd på telefonen", value: lydPlass)
                } header: { Text("Opptak") } footer: {
                    Text("Lyden lagres komprimert, omtrent 14 MB i timen. Et konferansedøgn på 8 timer tar rundt 115 MB.")
                }
            }
            .navigationTitle("Innstillinger")
            .toolbar { Button("Ferdig") { Task { await store.pushSettings() }; dismiss() } }
            .onAppear { lydPlass = Self.plass() }
        }
    }

    private static func plass() -> String {
        ByteCountFormatter.string(fromByteCount: Transkripsjon.lydStorrelse(), countStyle: .file)
    }
}

// MARK: - Avspilling (1.3)

struct LydSpiller: View {
    let opptak: String
    let tittel: String
    @Environment(SessionStore.self) private var store

    var body: some View {
        let a = Avspiller.shared
        let aktiv = a.opptak == opptak
        let tid = aktiv ? a.tid : 0
        let lengde = aktiv ? a.lengde : 0
        VStack(spacing: 4) {
            HStack(spacing: 4) {
                Button { a.hopp(-15) } label: { Image(systemName: "gobackward.15").frame(width: 44, height: 44) }
                    .disabled(!aktiv)
                    .accessibilityLabel("15 sekunder tilbake")
                Button {
                    if aktiv { a.veksle() } else { Task { await a.spill(opptak, tittel: tittel) } }
                } label: {
                    Image(systemName: aktiv && a.spiller ? "pause.fill" : "play.fill")
                        .font(.title2)
                        .frame(width: 44, height: 44)
                        .contentTransition(.symbolEffect(.replace))
                }
                .accessibilityLabel(aktiv && a.spiller ? "Pause avspillingen" : "Spill av opptaket")
                Button { a.hopp(15) } label: { Image(systemName: "goforward.15").frame(width: 44, height: 44) }
                    .disabled(!aktiv)
                    .accessibilityLabel("15 sekunder fram")
                Spacer()
                if a.laster && !aktiv { ProgressView() }
                Menu {
                    Picker("Fart", selection: Binding(get: { a.fart }, set: { a.fart = $0 })) {
                        Text("1×").tag(Float(1))
                        Text("1,25×").tag(Float(1.25))
                        Text("1,5×").tag(Float(1.5))
                        Text("2×").tag(Float(2))
                    }
                } label: {
                    Text(a.fart == 1 ? "1×" : a.fart.formatted(.number.precision(.fractionLength(0...2))) + "×")
                        .font(.subheadline.monospacedDigit().bold())
                        .frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel("Avspillingsfart")
            }
            .buttonStyle(.borderless)
            .tint(.red)
            Slider(value: Binding(get: { tid }, set: { a.sok(til: $0) }), in: 0...max(lengde, 1))
                .disabled(!aktiv)
                .tint(.red)
                .accessibilityLabel("Posisjon i opptaket")
            HStack {
                Text(stamp(tid))
                Spacer()
                Text(aktiv ? "−" + stamp(max(0, lengde - tid)) : "Trykk på et tidsmerke for å høre stedet")
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            if let f = a.feil, !aktiv { Text(f).font(.footnote).foregroundStyle(.red) }
        }
        .disabled(store.opptakPagar)
        .sensoryFeedback(.selection, trigger: a.spiller)
    }
}

/// Holder styr på om lista står nederst (iOS 18+). På eldre iOS følger den alltid bunnen, som før.
struct FolgBunn: ViewModifier {
    @Binding var folger: Bool
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollGeometryChange(for: Bool.self) { g in
                g.contentOffset.y + g.containerSize.height >= g.contentSize.height - 60
            } action: { _, nede in
                folger = nede
            }
        } else {
            content
        }
    }
}
