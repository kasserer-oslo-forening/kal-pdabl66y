import SwiftUI
import WebKit

/// Bruker Apples egne beholdere (TabView + NavigationStack med .toolbar), slik at
/// iOS selv legger fanene og knappene på høyre side på iPhone Duo og nederst/øverst
/// på vanlige iPhoner. En hjemmelaget fanelinje ville blitt liggende i bunnen.
struct ContentView: View {
    @StateObject private var store = WebStore()
    @Environment(\.scenePhase) private var scenePhase
    @State private var backgroundSince: Date?

    /// Trykk på fanen du allerede står i = gå til startsiden for den siden.
    private var selection: Binding<Site> {
        Binding(
            get: { store.selected },
            set: { new in
                if new == store.selected { store.goHome(new) } else { store.selected = new }
            })
    }

    var body: some View {
        TabView(selection: selection) {
            ForEach(Site.allCases) { site in
                Tab(site.title, systemImage: site.symbol, value: site) {
                    if site == .tpo { TPOPage(store: store) } else { SitePage(site: site, store: store) }
                }
            }
        }
        // Menyen med alle sidene skal alltid stå fremme, aldri krympes til bare gjeldende side
        .tabBarMinimizeBehavior(.never)
        // Telefonlisten hentes fra SharePoint av seg selv (én gang i døgnet)
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active {
                store.refreshPhonebook()
                store.wakeUp(after: Date().timeIntervalSince(backgroundSince ?? .distantPast))
            } else if phase == .background {
                backgroundSince = Date()
            }
        }
        // Se etter vognopptaket jevnlig (det legges ut like før avgang)
        .alert("Alarmen ble ikke satt", isPresented: Binding(get: { store.alarmError != nil }, set: { if !$0 { store.alarmError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(store.alarmError ?? "") }
        .sensoryFeedback(.success, trigger: store.alarmSetCount)
        .sensoryFeedback(.success, trigger: store.skjemaResult)
        .confirmationDialog(store.alarmRequest.map { "Oppmøte kl. \(Self.hm($0.oppmote))" } ?? "",
                            isPresented: Binding(get: { store.alarmRequest != nil }, set: { if !$0 { store.alarmRequest = nil } }),
                            titleVisibility: .visible, presenting: store.alarmRequest) { req in
            ForEach(req.leads, id: \.self) { h in
                let at = req.oppmote.addingTimeInterval(TimeInterval(-h * 3600))
                if at > Date() {
                    Button("\(h) t før – kl. \(Self.hm(at)) og \(Self.hm(at.addingTimeInterval(TimeInterval(JobbAlarm.backupMinutes * 60))))") {
                        store.setAlarms(req, hours: h)
                    }
                }
            }
            Button("Avbryt", role: .cancel) {}
        } message: { req in
            Text("\(req.natt ? "Nattevakt: 2 t før er foreslått. " : "")To alarmer med vanlig alarmlyd, nr. 2 \(JobbAlarm.backupMinutes) min etter.")
        }
        .sheet(isPresented: $store.showAlarms, onDismiss: { store.pushAlarmState() }) { AlarmsSheet() }
        .sheet(item: $store.skjema) { SkjemaSheet(req: $0) }
        .sheet(item: $store.sporvalg) { v in SporSheet(valg: v) { store.setSpor(v, $0) } }
        .sheet(isPresented: Binding(get: { store.stederFokus != nil }, set: { if !$0 { store.stederFokus = nil } })) {
            StederSheet(store: store, fokus: store.stederFokus == "" ? nil : store.stederFokus)
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10 * 60))
                store.runBriefing()
                store.refreshLok()
            }
        }
    }

    static func hm(_ d: Date) -> String { d.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)) }
}

/// Én jobbside med sine knapper. Knappene ligger i systemets verktøylinje, så de
/// flyttes ut på siden sammen med fanene på iPhone Duo.
struct SitePage: View {
    let site: Site
    @ObservedObject var store: WebStore

    var body: some View {
        NavigationStack {
            WebViewHost(webView: store.view(for: site))
                .overlay(alignment: .top) {
                    if store.loading[site] == true {
                        ProgressView().progressViewStyle(.linear).tint(.orange)
                    }
                }
                .navigationTitle(site.title)
                .navigationBarTitleDisplayMode(.inline)
                // Vognopptak (PDF) i SharePoint: ATC-tabellen i et ark under, så PDF-en kan leses samtidig
                .sheet(isPresented: Binding(
                    get: { site == .vognopptak && store.selected == .vognopptak && store.spPdf != nil && !store.atcHidden },
                    set: { if !$0 { store.atcHidden = true } })) {
                    let a = store.atcTrain()
                    ATCSheet(tog: a.0, vogn: a.1)
                        .presentationDetents([.fraction(0.35), .medium, .large])
                        .presentationBackgroundInteraction(.enabled(upThrough: .medium))
                        .presentationDragIndicator(.visible)
                }
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { store.back(site) } label: { Label("Tilbake", systemImage: "chevron.backward") }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { store.reload(site) } label: { Label("Last inn på nytt", systemImage: "arrow.clockwise") }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            Button { store.goHome(site) } label: { Label("Til start", systemImage: "house") }
                            if let url = store.views[site]?.url {
                                Button { UIApplication.shared.open(url) } label: { Label("Åpne i Safari", systemImage: "safari") }
                            }
                            Button { store.showAlarms = true } label: { Label("Alarmer", systemImage: "alarm") }
                            Button { store.stederFokus = "" } label: { Label("Koder og telefonnumre", systemImage: "key") }
                            if site == .vognopptak && store.spPdf != nil {
                                Button { store.atcHidden = false } label: { Label("ATC-tabell", systemImage: "tablecells") }
                            }
                            Divider()
                            Button { store.refreshPhonebook(force: true) } label: {
                                Label(store.phonebookCount > 0 ? "Oppdater telefonliste (\(store.phonebookCount))" : "Hent telefonliste",
                                      systemImage: "person.crop.circle.badge.checkmark")
                            }
                            if !store.phonebookStatus.isEmpty { Text(store.phonebookStatus) }
                            Button { store.syncContacts(userInitiated: true) } label: {
                                Label("Synk kolleger til Kontakter", systemImage: "person.crop.circle.badge.plus")
                            }
                            if !store.contactsStatus.isEmpty { Text(store.contactsStatus) }
                        } label: {
                            Label("Mer", systemImage: "ellipsis.circle")
                        }
                    }
                }
        }
    }
}

/// Viser et eksisterende nettvindu i SwiftUI uten å lage det på nytt.
struct WebViewHost: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

/// Alarmene Jobb har satt. iOS viser ikke alarmer fra andre apper i Klokke, så de vises her.
struct AlarmsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var entries: [JobbAlarm.Entry] = []
    @State private var error: String?
    @State private var testCount = 0

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if entries.isEmpty {
                        Text("Ingen alarmer fra Jobb står nå.").foregroundStyle(.secondary)
                    }
                    ForEach(entries) { e in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(e.date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)))
                                .font(.system(.largeTitle, design: .rounded).weight(.light)).monospacedDigit()
                            Text("\(e.date.formatted(.dateTime.weekday(.wide).day().month(.wide))) · \(e.kind.label)")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) { JobbAlarm.cancel(e.id); reload() } label: { Label("Slett", systemImage: "trash") }
                        }
                    }
                } header: {
                    Text("Satt av Jobb")
                } footer: {
                    Text("iOS viser ikke alarmer fra andre apper i Klokke. Listen her er det iOS har registrert for Jobb akkurat nå. Alarmene ringer som Klokke-alarmer, også i stille modus.")
                }
                Section {
                    Button { test() } label: { Label("Prøv alarmene", systemImage: "alarm.waves.left.and.right") }
                } footer: {
                    Text("Ringer om 1 og 2 min med vanlig alarmlyd. Alarmene før jobb røres ikke.")
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Alarmer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Ferdig") { dismiss() } } }
            .refreshable { reload() }
            .alert("Alarmene ble ikke satt", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(error ?? "") }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .sensoryFeedback(.success, trigger: testCount)
        .task {
            while !Task.isCancelled { reload(); try? await Task.sleep(for: .seconds(5)) }
        }
    }

    private func reload() { entries = JobbAlarm.registered() }
    private func test() {
        Task {
            do { try await JobbAlarm.scheduleTest(); testCount += 1 } catch { self.error = error.localizedDescription }
            reload()
        }
    }
}

struct SporValg: Identifiable {
    let id = UUID()
    let key: String, felt: String, valg: [String], valgt: String, tittel: String
}

/// Store knapper for å velge spor – lett å treffe med én tommel, også i farta.
struct SporSheet: View {
    let valg: SporValg
    let pick: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var picked = 0

    var body: some View {
        NavigationStack {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                ForEach(valg.valg, id: \.self) { spor in
                    Button {
                        picked += 1
                        pick(spor)
                        dismiss()
                    } label: {
                        Text(spor)
                            .font(.system(size: 34, weight: .bold, design: .rounded)).monospacedDigit()
                            .frame(maxWidth: .infinity, minHeight: 84)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(spor == valg.valgt ? Color.accentColor : Color(.secondarySystemFill))
                    .foregroundStyle(spor == valg.valgt ? Color.white : Color.primary)
                    .buttonBorderShape(.roundedRectangle(radius: 16))
                    .accessibilityLabel("Spor \(spor)")
                }
            }
            .padding(.horizontal)
            .padding(.top, 8)
            .frame(maxHeight: .infinity, alignment: .top)
            .navigationTitle(valg.tittel)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Avbryt") { dismiss() } } }
        }
        .presentationDetents([.height(valg.valg.count > 4 ? 420 : 320), .medium])
        .presentationDragIndicator(.visible)
        .sensoryFeedback(.selection, trigger: picked)
    }
}
