import SwiftUI
import WebKit

/// Bruker Apples egne beholdere (TabView + NavigationStack med .toolbar), slik at
/// iOS selv legger fanene og knappene på høyre side på iPhone Duo og nederst/øverst
/// på vanlige iPhoner. En hjemmelaget fanelinje ville blitt liggende i bunnen.
struct ContentView: View {
    @StateObject private var store = WebStore()
    @ObservedObject private var innst = Innstillinger.shared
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
            ForEach(innst.synlige) { site in
                Tab(site.title, systemImage: site.symbol, value: site) {
                    if site == .tpo { TPOPage(store: store) }
                    else if site == .innstillinger { InnstillingerPage(store: store) }
                    else { SitePage(site: site, store: store) }
                }
            }
        }
        // Sidepanel med alle sidene på den indre skjermen til iPhone Duo og på iPad (design-review 30.11.2026)
        .tabViewStyle(.sidebarAdaptable)
        // Menyen med alle sidene skal alltid stå fremme, aldri krympes til bare gjeldende side
        .tabBarMinimizeBehavior(.never)
        .onAppear { Innstillinger.shared.onChange = { [weak store] in store?.pushFido() } }
        // Trykk på «Åpne TPO» i et varsel
        .onReceive(NotificationCenter.default.publisher(for: JobbVarsler.visSide)) { n in
            if let id = n.object as? String, let side = Site(rawValue: id) { store.selected = side }
        }
        // Telefonlisten hentes fra SharePoint av seg selv (én gang i døgnet)
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active {
                JobbAlarm.removeAll()
                store.refreshPhonebook()
                store.refreshTPO()   // henter ferske TPO-data hvis du fortsatt er innlogget
                store.wakeUp(after: Date().timeIntervalSince(backgroundSince ?? .distantPast))
            } else if phase == .background {
                backgroundSince = Date()
            }
        }
        // Se etter vognopptaket jevnlig (det legges ut like før avgang)
        .sensoryFeedback(.success, trigger: store.skjemaResult)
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

struct SporValg: Identifiable {
    let id = UUID()
    let key: String, felt: String, valg: [String], valgt: String, tittel: String
    /// Parkering av stammen: først gruppe 1–4, så spor 1–9 i gruppen (gruppe 2, spor 3 = R23)
    var totrinn = false
}

/// Store knapper for å velge spor – lett å treffe med én tommel, også i farta.
struct SporSheet: View {
    let valg: SporValg
    let pick: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var picked = 0
    @State private var gruppe: Int?

    private var knapper: [String] {
        guard valg.totrinn else { return valg.valg }
        if let g = gruppe { return (1...9).map { "R\(g)\($0)" } }
        return (1...4).map { "Gruppe \($0)" } + ["G-spor 🎉"]
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                    ForEach(knapper, id: \.self) { k in
                        Button {
                            picked += 1
                            if valg.totrinn && gruppe == nil, !k.hasPrefix("G-spor"), let g = Int(k.filter(\.isNumber)) {
                                withAnimation { gruppe = g }
                            } else {
                                pick(k)
                                dismiss()
                            }
                        } label: {
                            Text(k)
                                .font(.system(size: k.hasPrefix("Gruppe") || k.hasPrefix("G-spor") ? 28 : 34, weight: .bold, design: .rounded)).monospacedDigit()
                                .frame(maxWidth: .infinity, minHeight: 84)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(k == valg.valgt ? Color.accentColor : Color(.secondarySystemFill))
                        .foregroundStyle(k == valg.valgt ? Color.white : Color.primary)
                        .buttonBorderShape(.roundedRectangle(radius: 16))
                        .accessibilityLabel(k.hasPrefix("Gruppe") ? k : "Spor \(k)")
                    }
                }
                .padding(.horizontal)
                .padding(.top, 8)
            }
            .navigationTitle(valg.totrinn ? (gruppe.map { "Gruppe \($0) – velg spor" } ?? "Velg gruppe") : valg.tittel)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if valg.totrinn, gruppe != nil {
                        Button { withAnimation { gruppe = nil } } label: { Label("Gruppe", systemImage: "chevron.left") }
                    } else {
                        Button("Avbryt") { dismiss() }
                    }
                }
            }
        }
        .presentationDetents(valg.totrinn ? [.large] : [.height(valg.valg.count > 4 ? 420 : 320), .medium])
        .presentationDragIndicator(.visible)
        .sensoryFeedback(.selection, trigger: picked)
    }
}
