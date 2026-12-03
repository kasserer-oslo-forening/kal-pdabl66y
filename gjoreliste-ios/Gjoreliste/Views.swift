import SwiftUI
import UIKit
import UserNotifications

private let accent = Color(red: 0.12, green: 0.42, blue: 0.33)

struct LoginView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    var adding = false
    @State private var email = ""
    @State private var password = ""
    @State private var message = ""
    @State private var busy = false

    var body: some View {
        Form {
            Section {
                Text(adding ? "Legg til konto" : "Gjøreliste").font(.largeTitle.bold())
                Text("Logg inn med e-posten og passordet du laget på nettsiden (knappen «Lag passord» nederst i lista).")
                    .foregroundStyle(.secondary)
            }
            Section {
                TextField("E-post", text: $email)
                    .textContentType(.emailAddress)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("Passord", text: $password)
                    .textContentType(.password)
            }
            Section {
                Button(busy ? "Logger inn …" : "Logg inn") { Task { await login() } }
                    .disabled(busy || email.isEmpty || password.isEmpty)
                if !message.isEmpty {
                    Text(message).foregroundStyle(.red).font(.footnote)
                }
            }
        }
    }

    private func login() async {
        busy = true
        defer { busy = false }
        let mail = email.trimmingCharacters(in: .whitespaces).lowercased()
        do {
            try await API.shared.signIn(email: mail, password: password)
            UserDefaults.standard.set(mail, forKey: "email")
            password = ""
            if adding { dismiss() }
            await store.accountAdded()
        } catch {
            message = "Kunne ikke logge inn: \(error.localizedDescription)"
        }
    }
}

/// Listene i sidepanelet på den indre skjermen.
enum SideList: Hashable {
    case idag, gjoremal, husarbeid, senereIDag, imorgen, senere, gjort, prosjekt(String)
}

struct MainView: View {
    @EnvironmentObject var store: Store
    @State private var selected: TaskRow?
    @State private var extra = 0   // hvor mange flere enn toppen som vises («Vis fem til»)
    @State private var extraChores = 0
    @State private var showSettings = false
    @State private var showNew = false
    @State private var showSort = false
    @State private var liste: SideList? = .idag
    /// Søk i oppgavene (2.12.2026, likt på nettsiden)
    @State private var sok = ""
    @Environment(\.horizontalSizeClass) private var bredde

    var body: some View {
        Group {
            if bredde == .regular { wide } else { narrow }
        }
        .tint(accent)
        .onChange(of: store.openTaskId) { _, _ in openRequested() }
        .onReceive(store.$tasks) { _ in openRequested() }
        .sheet(isPresented: $showSettings) {
            SettingsView().environmentObject(store)
        }
        // «Ny oppgave» nederst i søylen åpner et lite ark i stedet for et fast felt i lista (Tor 1.12.2026, forslag A)
        .sheet(isPresented: $showNew) {
            NewTaskSheet().environmentObject(store)
        }
        .overlay(alignment: .bottom) {
            BunnBobler { UndoBanner(item: $0) }
        }
        .sheet(isPresented: $showSort) {
            SorteringView().environmentObject(store)
        }
    }

    // MARK: Ytre skjerm: én liste
    private var narrow: some View {
        NavigationStack {
            List {
                if !sok.trimmingCharacters(in: .whitespaces).isEmpty {
                    sokeresultat(bred: false)
                } else {
                    Section {
                        HeroView()
                            .listRowBackground(Color.clear)
                            .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 4, trailing: 4))
                    }
                    todaySections(bred: false)
                }
            }
            .searchable(text: $sok, prompt: "Søk i oppgavene")
            .refreshable { await store.load() }
            .task { await ticker() }
            .toolbar { mainToolbar }
            .sheet(item: $selected) { t in
                DetailView(taskId: t.id).environmentObject(store)
            }
        }
    }

    // MARK: Indre skjerm: lister | oppgaver | oppgaven, som Påminnelser (Tor 1.12.2026)
    private var wide: some View {
        NavigationSplitView {
            List(selection: $liste) {
                Section {
                    HeroView()
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 4, trailing: 4))
                        .selectionDisabled()
                }
                Section("Lister") {
                    sideRow(.idag, "I dag", "sun.max", store.todoList().count + store.choreList().count)
                    sideRow(.gjoremal, "Gjøremål", "checklist", store.todoList().filter { !store.isChore($0) }.count)
                    sideRow(.husarbeid, "Husarbeid", "house", store.openList().filter(store.isChore).count)
                    let later = store.laterToday().count
                    if later > 0 { sideRow(.senereIDag, "Senere i dag", "clock", later) }
                    sideRow(.imorgen, "I morgen", "sunrise", store.tomorrowList().count)
                    sideRow(.senere, "Senere", "calendar", store.laterList().count)
                    sideRow(.gjort, "Gjort i dag", "checkmark.circle", store.doneToday().count)
                }
                let prosjekter = store.projects.keys.sorted { (store.projects[$0] ?? $0) < (store.projects[$1] ?? $1) }
                    .map { ($0, store.projectList($0).count) }.filter { $0.1 > 0 }
                if !prosjekter.isEmpty {
                    Section("Prosjekter") {
                        ForEach(prosjekter, id: \.0) { k, n in
                            sideRow(.prosjekt(k), store.projects[k] ?? k, "folder", n)
                        }
                    }
                }
            }
            .navigationTitle("Gjøreliste")
            .navigationSplitViewColumnWidth(min: 240, ideal: 290, max: 340)
        } content: {
            List {
                if !sok.trimmingCharacters(in: .whitespaces).isEmpty {
                    sokeresultat(bred: true)
                } else {
                    content(for: liste ?? .idag)
                }
            }
            .searchable(text: $sok, prompt: "Søk i oppgavene")
            .navigationTitle(title(for: liste ?? .idag))
            .refreshable { await store.load() }
            .task { await ticker() }
            .toolbar { mainToolbar }
            .navigationSplitViewColumnWidth(min: 300, ideal: 380, max: 480)
        } detail: {
            if let t = selected {
                DetailView(taskId: t.id, iPanel: true).environmentObject(store).id(t.id)
            } else {
                ContentUnavailableView("Velg en oppgave", systemImage: "checklist",
                                       description: Text("Trykk på en oppgave for å se den her. Dra oppgaver til listene til venstre for å flytte dem."))
            }
        }
        .navigationSplitViewStyle(.balanced)
    }

    /// En liste i sidepanelet. Du kan slippe oppgaver på den for å flytte dem.
    private func sideRow(_ l: SideList, _ navn: String, _ symbol: String, _ n: Int) -> some View {
        NavigationLink(value: l) {
            Label(navn, systemImage: symbol)
                .badge(n)
        }
        .dropDestination(for: String.self) { ids, _ in
            let ts = ids.compactMap { id in store.tasks.first { $0.id == id } }
            guard !ts.isEmpty else { return false }
            Task { for t in ts { await flytt(t, til: l) } }
            return true
        }
    }

    private func flytt(_ t: TaskRow, til l: SideList) async {
        switch l {
        case .idag, .gjoremal: await store.bringBack(t)
        case .imorgen: await store.snooze(t, to: Day.add(store.today, 1))
        case .senere: await store.snooze(t, to: Day.nextMonday(store.today))
        case .gjort: await store.complete(t)
        case .prosjekt(let k): await store.setProject(t, k)
        case .husarbeid, .senereIDag: break
        }
    }

    private func title(for l: SideList) -> String {
        switch l {
        case .idag: return "I dag"
        case .gjoremal: return "Gjøremål"
        case .husarbeid: return "Husarbeid"
        case .senereIDag: return "Senere i dag"
        case .imorgen: return "I morgen"
        case .senere: return "Senere"
        case .gjort: return "Gjort i dag"
        case .prosjekt(let k): return store.projects[k] ?? k
        }
    }

    @ViewBuilder
    private func content(for l: SideList) -> some View {
        switch l {
        case .idag:
            todaySections(bred: true)
        case .gjoremal:
            rows(store.todoList().filter { !store.isChore($0) }, leadFirst: store.settings.forste_stor, empty: "Alt er gjort. Ta fri.")
        case .husarbeid:
            rows(store.ranked(store.openList().filter(store.isChore)), empty: "Ikke noe husarbeid nå.")
        case .senereIDag:
            rows(store.laterToday(), empty: "Ingenting senere i dag.")
        case .imorgen:
            rows(store.tomorrowList(), empty: "Ingenting utsatt til i morgen.")
        case .senere:
            rows(store.laterList(), empty: "Ingenting utsatt lenger.")
        case .gjort:
            let done = store.doneToday()
            Section {
                if done.isEmpty {
                    Text("Ingenting gjort ennå i dag. Den første gir poeng.").foregroundStyle(.secondary)
                }
                ForEach(done) { t in
                    Button { selected = t } label: {
                        Label { Text(t.t) } icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(accent) }
                    }
                    .foregroundStyle(.primary)
                }
            } footer: {
                if !done.isEmpty { Text("\(done.count) gjort i dag. Godt jobbet.") }
            }
        case .prosjekt(let k):
            rows(store.projectList(k), empty: "Ingen åpne oppgaver i prosjektet.")
        }
    }

    @ViewBuilder
    private func rows(_ list: [TaskRow], leadFirst: Bool = false, empty: String) -> some View {
        Section {
            if list.isEmpty { Text(empty).foregroundStyle(.secondary) }
            ForEach(list) { t in
                TaskRowView(task: t, lead: leadFirst && t.id == list.first?.id, bred: true) { selected = t }
            }
        }
        .animation(.spring(duration: 0.45), value: list.map(\.id))
    }

    /// Treff i alle oppgavene: åpne først, så gjort og strøket (dempet)
    @ViewBuilder
    private func sokeresultat(bred: Bool) -> some View {
        let treff = store.sok(sok)
        Section {
            if treff.isEmpty {
                Text("Ingen oppgaver med «\(sok)».").foregroundStyle(.secondary)
            }
            ForEach(treff) { t in
                let ferdig = (t.done ?? false) || (t.dropped ?? false)
                if ferdig {
                    Button { selected = t } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(t.t).foregroundStyle(.secondary).strikethrough(t.done ?? false)
                            Text((t.dropped ?? false) ? "Strøket" : "Gjort").font(.caption).foregroundStyle(.tertiary)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                } else {
                    TaskRowView(task: t, lead: false, bred: bred) { selected = t }
                }
            }
        } header: {
            Text(treff.count == 1 ? "1 treff" : "\(treff.count) treff")
        }
    }

    /// Gjøremål og husarbeid (og senere i dag), brukt på den ytre skjermen og under «I dag» på den indre.
    @ViewBuilder
    private func todaySections(bred: Bool) -> some View {
        // To lister: gjøremål og husarbeid, hver sortert etter score (eller én samleliste, se Innstillinger).
        let todo = store.todoList()
        listSection(store.settings.tody_samlet ? "Gjøremål og husarbeid" : "Gjøremål", todo, extra: $extra,
                    empty: "Alt er gjort. Ta fri.", leadFirst: store.settings.forste_stor, bred: bred)
        if !store.settings.tody_samlet {
            listSection("Husarbeid", store.choreList(), extra: $extraChores, empty: "Ikke noe husarbeid nå.", bred: bred)
        }
        let later = store.laterToday()
        if !later.isEmpty {
            Section("Senere i dag") {
                ForEach(later) { t in
                    Button { selected = t } label: {
                        LabeledContent(t.t, value: t.kl ?? "")
                    }
                    .foregroundStyle(.secondary)
                }
            }
        }
        if let e = store.error {
            Section { Text(e).foregroundStyle(.red).font(.footnote) }
        }
        if let a = store.account {
            Section {
                Button { showSettings = true } label: {
                    Label("Innlogget som \(a)", systemImage: "person.crop.circle")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
    }

    @ToolbarContentBuilder
    private var mainToolbar: some ToolbarContent {
        // Vanlige ikonknapper havner i knapperaden på siden. Tallet for i dag tegnes inn i ikonet.
        ForEach(Chains.groups, id: \.id) { g in
            ToolbarItem(placement: .topBarTrailing) { ChainToolbarButton(group: g) }
        }
        // Sorteringsrunden for nye oppgaver fra Claude (Tor 3.12.2026). Merket viser bare én runde (maks 20).
        if store.aktiv(.sortering) && !store.sorteringsListe().isEmpty {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showSort = true } label: {
                    Label("Sorter nye oppgaver", systemImage: "rectangle.stack")
                }
                .badge(min(store.sorteringsListe().count, SorteringView.rundeStr))
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button { showSettings = true } label: {
                Label("Innstillinger og historikk", systemImage: "ellipsis.circle")
            }
        }
        // «Ny oppgave» uthevet nederst i søylen, der tommelen hviler (Tor 30.11.2026)
        ToolbarItemGroup(placement: .bottomBar) {
            Spacer()
            Button { showNew = true } label: { Label("Ny oppgave", systemImage: "plus") }
                .buttonStyle(.glassProminent)
                .accessibilityLabel("Ny oppgave")
        }
    }

    /// Oppgaver med klokkeslett dukker opp når tiden er inne.
    private func ticker() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(30))
            store.tick()
        }
    }

    /// Viser de øverste (antall i innstillingene) og «Vis 5 til» for resten. Den brede skjermen viser 5 flere.
    @ViewBuilder
    private func listSection(_ title: String, _ list: [TaskRow], extra: Binding<Int>, empty: String,
                             leadFirst: Bool = false, bred: Bool = false) -> some View {
        let n = min(list.count, max(1, store.settings.antall) + (bred ? 5 : 0))
        let shown = min(extra.wrappedValue, list.count - n)
        let left = list.count - n - shown
        Section {
            if list.isEmpty { Text(empty).foregroundStyle(.secondary) }
            ForEach(Array(list.prefix(n + shown))) { t in
                TaskRowView(task: t, lead: leadFirst && t.id == list.first?.id, bred: bred) { selected = t }
            }
            if left > 0 {
                Button {
                    withAnimation { extra.wrappedValue = shown + 5 }
                } label: {
                    Label("Vis \(min(5, left)) til", systemImage: "chevron.down")
                }
            } else if shown > 0 {
                Button {
                    withAnimation { extra.wrappedValue = 0 }
                } label: {
                    Label("Vis færre", systemImage: "chevron.up")
                }
            }
        } header: {
            Text(title)
        } footer: {
            if left > 0 { Text("\(left) til i lista.") }
        }
        .animation(.spring(duration: 0.45), value: list.map(\.id))
    }

    /// Åpner oppgaven en widget pekte på, når lista er lastet.
    private func openRequested() {
        guard let id = store.openTaskId, let t = store.tasks.first(where: { $0.id == id }) else { return }
        selected = t
        store.openTaskId = nil
    }
}

/// Lite ark for ny oppgave. Retur legger til og lukker; «Neste» lar deg skrive en til; «Gjort med en gang» huker av.
struct NewTaskSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    private var tom: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        NavigationStack {
            Form {
                // Retur slipper ikke tastaturet først, så arket og tastaturet går ned sammen i én bevegelse
                // (ellers faller arket til en mellomstilling før det forsvinner – Tor 1.12.2026).
                ReturnField(placeholder: "Noe du må huske?", text: $text,
                            onDone: { legg(.gjort) }, onNext: { legg(.neste) }) { legg(.lukk) }
                    .frame(minHeight: 22)
            }
            .navigationTitle("Ny oppgave")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Avbryt") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Legg til") { legg(.lukk) }.disabled(tom) }
            }
        }
        .presentationDetents([.height(220)])
        .presentationDragIndicator(.visible)
    }

    private enum Modus { case lukk, neste, gjort }
    private func legg(_ m: Modus) {
        let v = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !v.isEmpty else { return }
        text = ""
        switch m {
        case .lukk: Task { await store.add(v) }; dismiss()
        case .neste: Task { await store.add(v) }
        case .gjort: Task { await store.addDone(v) }; dismiss()
        }
    }
}

// MARK: - Toppen: det store tallet (Tor 30.11.2026, se gjoreliste-ios/DESIGN.md)
// A «Poengtavla» er standard. B «Dagens strekning» velges i Innstillinger. Nettsiden har det samme.

struct HeroView: View {
    @EnvironmentObject var store: Store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .largeTitle) private var big: CGFloat = 72
    @State private var gain = 0
    @State private var showGain = false

    private static func greeting(_ d: Date = Date()) -> String {
        switch Calendar.current.component(.hour, from: d) {
        case 5..<10: return "God morgen"
        case 10..<17: return "God dag"
        case 17..<23: return "God kveld"
        default: return "God natt"
        }
    }

    var body: some View {
        let st = store.todayStats()
        let goal = store.goal
        let ms = store.malStatus()
        let reached = ms.nadd
        Group {
            if reached {
                reachedCard(st)
            } else if store.settings.topp == "strekning" {
                strekning(st, goal: goal, ms: ms)
            } else {
                tavle(st, goal: goal, ms: ms)
            }
        }
        .animation(reduceMotion ? nil : .spring(duration: 0.45, bounce: 0.3), value: st.p)
        .sensoryFeedback(.success, trigger: reached) { old, new in !old && new }
        .onChange(of: st.p) { old, new in
            guard new > old, Date().timeIntervalSince(store.lastAction) < 3 else { return }
            gain = new - old
            withAnimation(reduceMotion ? nil : .spring(duration: 0.35, bounce: 0.5)) { showGain = true }
            Task {
                try? await Task.sleep(for: .seconds(1.4))
                withAnimation(.easeOut(duration: 0.4)) { showGain = false }
            }
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: A · Poengtavla

    private func tavle(_ st: (n: Int, p: Int), goal: Int, ms: (verdi: Int, mal: Int, tekst: String, nadd: Bool)) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(Self.greeting()).font(.subheadline).foregroundStyle(.secondary)
            HStack(alignment: .lastTextBaseline, spacing: 12) {
                bigNumber(st.p)
                VStack(alignment: .leading, spacing: 2) {
                    Text("poeng i dag").font(.headline)
                    Text(ms.tekst).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .overlay(alignment: .topTrailing) { gainBadge }
            bar(value: Double(ms.verdi) / Double(max(1, ms.mal)))
            chips(st)
            syncNote
        }
        .padding(.vertical, 4)
    }

    // MARK: B · Dagens strekning

    private func strekning(_ st: (n: Int, p: Int), goal: Int, ms: (verdi: Int, mal: Int, tekst: String, nadd: Bool)) -> some View {
        let frac = min(1, Double(ms.verdi) / Double(max(1, ms.mal)))
        let dagsmal = store.aktiv(.dagsmal)
        let next = ((st.p / 25) + 1) * 25
        return VStack(alignment: .leading, spacing: 8) {
            Text("\(Self.greeting()) · \(st.n) gjort").font(.subheadline).foregroundStyle(.secondary)
            HStack(alignment: .lastTextBaseline, spacing: 10) {
                bigNumber(st.p)
                Text(dagsmal ? "poeng · \(ms.verdi) av \(ms.mal) unna" : "av \(goal)").font(.title3.weight(.semibold)).foregroundStyle(.secondary)
            }
            .overlay(alignment: .topTrailing) { gainBadge }
            TrackView(fraction: frac)
                .frame(height: 54)
                .accessibilityHidden(true)
            Text(dagsmal ? "\(ms.tekst)." : (next >= goal ? "\(goal - st.p) poeng igjen til målet." : "Neste stasjon om \(next - st.p) poeng."))
                .font(.subheadline).foregroundStyle(.secondary)
            syncNote
        }
        .padding(.vertical, 4)
    }

    // MARK: Målet nådd (begge variantene)

    private func reachedCard(_ st: (n: Int, p: Int)) -> some View {
        let streak = store.streak()
        let best = store.weekBest()
        var extra: [String] = [store.aktiv(.dagsmal) ? "\(store.lukket(on: store.today)) unna" : "\(st.n) gjort"]
        if streak > 1 { extra.append("\(streak) dager på rad") }
        if st.p > best, best > 0 { extra.append("ny ukerekord") }
        return VStack(alignment: .leading, spacing: 4) {
            Text("Dagsmålet er nådd!").font(.headline).opacity(0.9)
            bigNumber(st.p, color: .white)
            Text(extra.joined(separator: " · ")).font(.subheadline.weight(.medium)).opacity(0.9)
            Text("Alt etter målet er bonus. Ta fri, eller ta én til.")
                .font(.footnote).opacity(0.85).padding(.top, 6)
            syncNote
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(accent.gradient, in: .rect(cornerRadius: 26))
        .overlay(alignment: .topTrailing) { Confetti().allowsHitTesting(false).accessibilityHidden(true) }
        .overlay(alignment: .topTrailing) { gainBadge.foregroundStyle(.white).padding(14) }
    }

    // MARK: Deler

    private func bigNumber(_ p: Int, color: Color = accent) -> some View {
        Text("\(p)")
            .font(.system(size: big, weight: .heavy, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(color)
            .contentTransition(.numericText(value: Double(p)))
            .lineLimit(1)
            .minimumScaleFactor(0.6)
    }

    @ViewBuilder private var gainBadge: some View {
        if showGain {
            Text("+\(gain)")
                .font(.title2.weight(.heavy))
                .foregroundStyle(.green)
                .transition(reduceMotion ? .opacity : .asymmetric(insertion: .scale(scale: 0.4).combined(with: .opacity),
                                                                    removal: .move(edge: .top).combined(with: .opacity)))
                .accessibilityHidden(true)
        }
    }

    private func bar(value: Double) -> some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(accent.opacity(0.14))
                Capsule().fill(accent.gradient).frame(width: max(10, g.size.width * min(1, value)))
            }
        }
        .frame(height: 10)
        .accessibilityHidden(true)
    }

    private func chips(_ st: (n: Int, p: Int)) -> some View {
        let streak = store.streak()
        let best = store.weekBest()
        // Alltid én lav linje (Tor 1.12.2026: brikkene tok for mye høyde stablet)
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) { chipItems(st, streak: streak, best: best) }
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    @ViewBuilder private func chipItems(_ st: (n: Int, p: Int), streak: Int, best: Int) -> some View {
        if streak > 0 { Chip(symbol: "flame.fill", tint: .orange, text: "\(streak) d") .accessibilityLabel("\(streak) dager på rad") }
        Chip(symbol: "checkmark.circle.fill", tint: accent, text: "\(st.n) gjort")
        if best > 0 { Chip(symbol: "trophy.fill", tint: .yellow, text: "\(best)").accessibilityLabel("Ukas beste \(best)") }
        if store.aktiv(.ajour) { Chip(symbol: "target", tint: .teal, text: store.ajourTekst()) }
    }

    @ViewBuilder private var syncNote: some View {
        if store.syncing { Text("Oppdaterer …").font(.caption2).foregroundStyle(.secondary) }
    }
}

private struct Chip: View {
    let symbol: String
    let tint: Color
    let text: String
    var body: some View {
        Label { Text(text).fixedSize() } icon: { Image(systemName: symbol).foregroundStyle(tint) }
            .labelStyle(TettLabel())
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Color(.secondarySystemGroupedBackground), in: .capsule)
    }
}

/// Symbol og tekst tett sammen (systemets Label har stor luke i store skriftstørrelser)
private struct TettLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) { configuration.icon; configuration.title }
    }
}

/// B: toget kjører mot dagsmålet, med en stasjon for hver 25. del.
private struct TrackView: View {
    let fraction: Double
    private let stations: [Double] = [0, 0.25, 0.5, 0.75, 1]
    var body: some View {
        GeometryReader { g in
            let w = g.size.width - 16
            let y: CGFloat = 32
            ZStack(alignment: .topLeading) {
                Path { p in p.move(to: CGPoint(x: 8, y: y)); p.addLine(to: CGPoint(x: 8 + w, y: y)) }
                    .stroke(Color(.systemGray3), style: StrokeStyle(lineWidth: 4, lineCap: .round, dash: [8, 4]))
                Path { p in p.move(to: CGPoint(x: 8, y: y)); p.addLine(to: CGPoint(x: 8 + w * fraction, y: y)) }
                    .stroke(accent, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                ForEach(stations, id: \.self) { s in
                    let on = fraction >= s
                    Circle()
                        .fill(on ? accent : Color(.systemBackground))
                        .strokeBorder(on ? accent : Color(.systemGray3), lineWidth: 3)
                        .frame(width: 16, height: 16)
                        .position(x: 8 + w * s, y: y)
                    if s > 0 {
                        Text(s == 1 ? "Mål" : "\(Int(s * 100))")
                            .font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                            .position(x: 8 + w * s, y: y + 18)
                    }
                }
                Image(systemName: "train.side.front.car")
                    .font(.title2)
                    .foregroundStyle(accent)
                    .position(x: 8 + w * fraction, y: y - 18)
            }
        }
    }
}

/// Litt konfetti i hjørnet når dagsmålet er nådd. Står stille (ingen animasjon), så den passer også med «Reduser bevegelse».
private struct Confetti: View {
    private let bits: [(x: CGFloat, y: CGFloat, r: Double, c: Color)] = [
        (-30, 14, 20, .yellow), (-80, 28, -30, .orange), (-130, 10, 50, .cyan),
        (-50, 52, -10, .pink), (-110, 60, 70, .white), (-170, 34, -60, .green),
    ]
    var body: some View {
        ZStack(alignment: .topTrailing) {
            ForEach(bits.indices, id: \.self) { i in
                RoundedRectangle(cornerRadius: 2)
                    .fill(bits[i].c)
                    .frame(width: 7, height: 12)
                    .rotationEffect(.degrees(bits[i].r))
                    .offset(x: bits[i].x, y: bits[i].y)
            }
        }
        .frame(width: 200, height: 80, alignment: .topTrailing)
    }
}

struct TaskRowView: View {
    @EnvironmentObject var store: Store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let task: TaskRow
    let lead: Bool
    var bred: Bool = false
    let open: () -> Void
    @State private var huket = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            // Sirkelen fylles, telefonen gir et lite «suksess»-dunk, og raden står litt før den forsvinner,
            // som i Påminnelser (Tor 30.11.2026)
            Button {
                guard !huket else { return }
                withAnimation(reduceMotion ? nil : .spring(duration: 0.3, bounce: 0.4)) { huket = true }
                Task {
                    try? await Task.sleep(for: .seconds(reduceMotion ? 0.2 : 0.8))
                    await store.complete(task)
                }
            } label: {
                Image(systemName: huket ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(huket ? AnyShapeStyle(accent) : AnyShapeStyle(.secondary))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.leading, -8)
            .padding(.vertical, -10)
            .sensoryFeedback(.success, trigger: huket) { _, ny in ny }
            .accessibilityLabel("Merk som gjort")

            VStack(alignment: .leading, spacing: 3) {
                if lead {
                    Text("Neste").font(.caption.bold()).textCase(.uppercase).foregroundStyle(accent)
                }
                // Kompakt (forslag A, Tor 1.12.2026): litt mindre skrift og maks to linjer. Den store første viser alt.
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(task.t)
                        .font(lead ? .headline : .subheadline)
                        .lineLimit(lead ? nil : 2)
                    Spacer(minLength: 0)
                }
                // Indre skjerm: kilde og frist på samme linje
                if bred, store.kildeKort(task) != nil || task.frist != nil {
                    HStack(spacing: 10) {
                        if let k = store.kildeKort(task) { Label(k.0, systemImage: k.1) }
                        if let f = task.frist {
                            Label("Frist " + Day.label(f, today: store.today).lowercased(), systemImage: "calendar")
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .labelStyle(TettLabel())
                }
                if task.star == 1 {
                    Label("viktig", systemImage: "star.fill").font(.caption).foregroundStyle(.orange)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: open)
            Spacer(minLength: 0)
            ImportanceMenu(task: task)
        }
        .modifier(DraIndreSkjerm(on: bred, id: task.id))
        // Langt trykk: de samme handlingene som sveipene, og viktighet (design-review 1.12.2026)
        .contextMenu {
            Button { Task { await store.complete(task) } } label: { Label("Gjort", systemImage: "checkmark.circle") }
            Button { Task { await store.snooze(task, to: Day.add(store.today, 1)) } } label: { Label("I morgen", systemImage: "arrow.turn.up.right") }
            Menu {
                ForEach([5, 4, 3, 2, 1], id: \.self) { n in
                    Button { Task { await store.setImp(task, n) } } label: {
                        if store.imp(task) == n { Label("\(n)", systemImage: "checkmark") } else { Text("\(n)") }
                    }
                }
            } label: { Label("Viktighet", systemImage: "flag") }
            Button(action: open) { Label("Åpne", systemImage: "info.circle") }
            Divider()
            Button(role: .destructive) { Task { await store.drop(task) } } label: { Label("Stryk", systemImage: "xmark") }
        }
        // Sveip til venstre: stryk. Sveip til høyre: utsett til i morgen.
        // Én handling per side, så et langt sveip utfører den med en gang uten trykk (som i Mail).
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button(role: .destructive) { Task { await store.drop(task) } } label: {
                Label("Stryk", systemImage: "xmark")
            }
        }
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button { Task { await store.snooze(task, to: Day.add(store.today, 1)) } } label: {
                Label("I morgen", systemImage: "clock.arrow.circlepath")
            }
            .tint(.orange)
        }
    }

}

/// Viktighet 1–5 til høyre i raden. Trykk for å velge en annen.
struct ImportanceMenu: View {
    @EnvironmentObject var store: Store
    let task: TaskRow
    static let names = [5: "Haster mest", 4: "Viktig", 3: "Vanlig", 2: "Kan vente litt", 1: "Kan vente"]

    var body: some View {
        let v = store.imp(task)
        Menu {
            Picker("Viktighet", selection: Binding(get: { store.imp(task) },
                                                  set: { n in Task { await store.setImp(task, n) } })) {
                ForEach([5, 4, 3, 2, 1], id: \.self) { n in
                    Text("\(n) – \(Self.names[n] ?? "")").tag(n)
                }
            }
        } label: {
            // Bonuspoengene for å fullføre, ikke 1–5-tallet (Tor 1.12.2026: mest dopaminvennlig).
            // De viktigste (4–5) har fylt grønn kapsel. Trykk for å endre viktigheten.
            let p = store.pts(task)
            let topp = v >= 4
            Text("+\(p)")
                .font(.footnote.weight(.bold).monospacedDigit())
                .foregroundStyle(topp ? Color.white : accent)
                .padding(.horizontal, 8)
                .frame(minHeight: 24)
                .background(Capsule().fill(topp ? accent : accent.opacity(0.12)))
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("\(store.pts(task)) poeng. Viktighet \(v) av 5")
        .accessibilityHint("Trykk for å endre viktigheten")
    }
    /// Myke farger: grønn (appens farge) for de viktige, grått for resten.
    static func color(_ v: Int) -> Color {
        switch v { case 5: return accent; case 4: return accent.opacity(0.8); case 3: return .secondary; default: return Color(.tertiaryLabel) }
    }
}

struct DetailView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    let taskId: String
    /// I panelet på den indre skjermen: ingen egen «Ferdig»-knapp
    var iPanel = false
    @State private var date = Date().addingTimeInterval(86_400)
    /// Endre tekst (2.12.2026): tittelen og notatet kan skrives rett i feltene, som i Påminnelser
    @State private var tittel = ""
    @State private var notat = ""
    @FocusState private var skriver: Bool

    var body: some View {
        NavigationStack {
            Group {
                if let t = store.tasks.first(where: { $0.id == taskId }) {
                    form(t)
                } else {
                    Text("Oppgaven finnes ikke lenger.").foregroundStyle(.secondary)
                }
            }
            .overlay(alignment: .bottom) {
                if let u = store.undoItem { UndoBanner(item: u) }
            }
            .animation(.spring(duration: 0.3), value: store.undoItem?.id)
            .onAppear { hentTekst() }
            .onChange(of: gjeldende?.t) { _, _ in if !skriver { hentTekst() } }
            .onChange(of: gjeldende?.w) { _, _ in if !skriver { hentTekst() } }
            .onChange(of: skriver) { _, på in if !på, let t = gjeldende { lagreTekst(t) } }
            .onDisappear { if let t = gjeldende { lagreTekst(t) } }
            .toolbar {
                if !iPanel {
                    ToolbarItem(placement: .confirmationAction) { Button("Ferdig") { dismiss() } }
                }
            }
        }
    }

    private var gjeldende: TaskRow? { store.tasks.first { $0.id == taskId } }

    private func hentTekst() {
        guard let t = gjeldende else { return }
        tittel = t.t
        notat = t.w ?? ""
    }

    private func lagreTekst(_ t: TaskRow) {
        let ny = tittel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !ny.isEmpty else { tittel = t.t; return }
        guard ny != t.t || notat.trimmingCharacters(in: .whitespacesAndNewlines) != (t.w ?? "") else { return }
        let (a, b) = (tittel, notat)
        Task { await store.endreTekst(t, tittel: a, notat: b) }
    }

    @ViewBuilder
    private func form(_ t: TaskRow) -> some View {
        let sources = t.src ?? []
        let docs: [(String, URL)] = (t.docs ?? []).compactMap { d in
            guard let u = d.url, let url = URL(string: u) else { return nil }
            return (d.t ?? "Åpne", url)
        }
        Form {
            Section {
                TextField("Oppgave", text: $tittel, axis: .vertical)
                    .font(.headline)
                    .focused($skriver)
                    .submitLabel(.done)
                    .onChange(of: tittel) { _, ny in
                        // Retur i tittelen lagrer (tittelen er én linje som kan bryte over flere)
                        if ny.contains("\n") { tittel = ny.replacingOccurrences(of: "\n", with: ""); skriver = false }
                    }
                TextField("Notat", text: $notat, axis: .vertical)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .focused($skriver)
                    .lineLimit(1...8)
                // Det du gjør oftest, øverst (design-review 1.12.2026)
                HStack(spacing: 10) {
                    Button { Task { await store.complete(t); dismiss() } } label: {
                        Label("Gjort", systemImage: "checkmark.circle.fill").frame(maxWidth: .infinity, minHeight: 36)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(accent)
                    Button { snooze(Day.add(store.today, 1)) } label: {
                        Label("I morgen", systemImage: "arrow.turn.up.right").frame(maxWidth: .infinity, minHeight: 36)
                    }
                    .buttonStyle(.bordered)
                    .tint(.orange)
                }
                .listRowSeparator(.hidden)
            }
            Section {
                Picker("Viktighet", selection: Binding(get: { store.imp(t) },
                                                      set: { n in Task { await store.setImp(t, n) } })) {
                    ForEach(1...5, id: \.self) { Text("\($0)").tag($0) }
                }
                .pickerStyle(.segmented)
                HStack {
                    Text("Score").bold()
                    Spacer()
                    Text("\(store.score(t)) av 100").bold().monospacedDigit()
                }
                DisclosureGroup("Vis hvorfor") {
                ForEach(store.scoreParts(t)) { part in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(part.title)
                            Spacer()
                            Text(part.points > 0 ? "+\(part.points)" : "\(part.points)")
                                .monospacedDigit().foregroundStyle(.secondary)
                        }
                        Text(part.detail + (part.weight != 1 && part.raw > 0 ? " Teller ×\(Self.num(part.weight)) i innstillingene." : ""))
                            .font(.footnote).foregroundStyle(.secondary)
                        if part.adjustable && part.raw > 0 {
                            Picker(part.title, selection: Binding(get: { part.adjust },
                                                                  set: { v in Task { await store.setAdjust(t, part.key, v) } })) {
                                Text("Full").tag(1.0)
                                Text("Halv").tag(0.5)
                                Text("Av").tag(0.0)
                            }
                            .pickerStyle(.segmented)
                        }
                    }
                    .padding(.vertical, 2)
                }
                }
            } header: {
                Text("Viktighet og score")
            } footer: {
                Text("Lista sorteres etter scoren. Er du uenig i en del, sett den til Halv eller Av.")
            }
            ForEach(Array((t.weeks ?? []).enumerated()), id: \.offset) { _, wk in
                Section(wk.title ?? "Uka") {
                    MiniWeek(week: wk)
                }
            }
            if !sources.isEmpty {
                Section("Hvor kommer dette fra") {
                    ForEach(sources, id: \.self) { s in
                        VStack(alignment: .leading, spacing: 4) {
                            let metaText = [s.at, s.who, s.k].compactMap { $0 }.joined(separator: " · ")
                            if !metaText.isEmpty {
                                Text(metaText).font(.caption).foregroundStyle(.secondary)
                            }
                            if let q = s.q { Text("«\(q)»").italic() }
                            if let u = s.url, let url = URL(string: u) {
                                Link(s.t ?? "Åpne", destination: url).font(.footnote)
                            } else if let tt = s.t {
                                Text(tt).font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            if !docs.isEmpty {
                Section("Dokumenter") {
                    ForEach(docs.indices, id: \.self) { i in
                        Link(docs[i].0, destination: docs[i].1)
                    }
                }
            }
            Section {
                Toggle("Ikke før klokka", isOn: Binding(
                    get: { t.kl != nil },
                    set: { on in Task { await store.setTime(t, on ? (t.kl ?? "18:00") : nil) } }
                ))
                if t.kl != nil {
                    DatePicker("Tidspunkt", selection: Binding(
                        get: { Self.time(t.kl) },
                        set: { d in Task { await store.setTime(t, Self.hhmm(d)) } }
                    ), displayedComponents: .hourAndMinute)
                }
            } header: {
                Text("Tidspunkt")
            } footer: {
                Text("Oppgaven dukker ikke opp i lista før dette klokkeslettet den dagen den skal gjøres.")
            }
            Section {
                Button { Task { await store.star(t, 1) } } label: {
                    Label(t.star == 1 ? "Viktig for meg (valgt)" : "Viktig for meg", systemImage: t.star == 1 ? "star.fill" : "star")
                }
                Button { Task { await store.star(t, -1) } } label: {
                    Label(t.star == -1 ? "Kan vente (valgt)" : "Kan vente", systemImage: "tortoise")
                }
            }
            Section("Utsett til") {
                Button("I morgen") { snooze(Day.add(store.today, 1)) }
                Button("Mandag") { snooze(Day.nextMonday(store.today)) }
                Button("Om en uke") { snooze(Day.add(store.today, 7)) }
                DatePicker("Annen dag", selection: $date, in: Date()..., displayedComponents: .date)
                Button("Utsett til valgt dag") { snooze(Day.iso(date)) }
            }
            Section {
                Button("Ikke aktuelt – stryk", role: .destructive) {
                    Task { await store.drop(t); dismiss() }
                }
            }
        }
    }

    static func num(_ d: Double) -> String { d == d.rounded() ? String(Int(d)) : String(d).replacingOccurrences(of: ".", with: ",") }

    private static func time(_ kl: String?) -> Date {
        let hm = (kl ?? "18:00").split(separator: ":").compactMap { Int($0) }
        return Calendar.current.date(bySettingHour: hm.first ?? 18, minute: hm.count > 1 ? hm[1] : 0, second: 0, of: Date()) ?? Date()
    }
    private static func hhmm(_ d: Date) -> String {
        let c = Calendar.current.dateComponents([.hour, .minute], from: d)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }

    private func snooze(_ to: String) {
        guard let t = store.tasks.first(where: { $0.id == taskId }) else { return }
        Task {
            await store.snooze(t, to: to)
            dismiss()
        }
    }
}

struct UndoBanner: View {
    @EnvironmentObject var store: Store
    let item: UndoItem

    var body: some View {
        // Liten boble nederst, som «Angre» i e-postappene.
        HStack(spacing: 12) {
            Text(item.text).font(.subheadline).lineLimit(1)
            Button("Angre") { Task { await store.undo(item) } }
                .font(.subheadline.bold())
                .frame(minHeight: 44)
        }
        .padding(.horizontal, 18)
        .background(.regularMaterial, in: Capsule())
        .padding(.bottom, 8)
        .transition(.move(edge: .bottom).combined(with: .opacity))
        .id(item.id)
    }
}


/// Hurtigknapp med teller over ikonet. Hvert trykk lagres i historikken.
struct ChoreButton: View {
    @EnvironmentObject var store: Store
    let chore: String
    let symbol: String
    let label: String

    var body: some View {
        Button {
            Task { await store.logChore(chore) }
        } label: {
            VStack(spacing: 1) {
                Text("\(store.choreCount(chore))")
                    .font(.caption2.weight(.bold).monospacedDigit())
                    .contentTransition(.numericText())
                Image(systemName: symbol)
            }
            .foregroundStyle(accent)
            .animation(.default, value: store.choreCount(chore))
        }
        .accessibilityLabel(label)
        .accessibilityValue("\(store.choreCount(chore)) ganger")
    }
}

/// Stor hurtigknapp for klesvasken, med dagens antall. Hvert trykk lagres i historikken.
struct LaundryButton: View {
    @EnvironmentObject var store: Store
    let chore: String
    let label: String

    var body: some View {
        let n = store.choreToday(chore)
        Button {
            Task { await store.logChore(chore) }
        } label: {
            VStack(spacing: 4) {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: Store.choreInfo[chore]?.symbol ?? "checkmark")
                        .font(.title2)
                        .frame(maxWidth: .infinity)
                    if n > 0 {
                        Text("\(n)")
                            .font(.caption.weight(.heavy).monospacedDigit())
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .background(Capsule().fill(accent))
                            .foregroundStyle(.white)
                            .contentTransition(.numericText())
                    }
                }
                Text(label).font(.footnote.weight(.semibold))
            }
            .frame(maxWidth: .infinity, minHeight: 56)
            .foregroundStyle(accent)
            .background(RoundedRectangle(cornerRadius: 12).fill(accent.opacity(0.12)))
            .animation(.default, value: n)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Store.choreInfo[chore]?.name ?? label)
        .accessibilityValue("\(n) i dag")
    }
}

struct SettingsView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var showAdd = false

    var body: some View {
        NavigationStack {
            List {
                // Lista og toppen først, historikken for husarbeid lenger ned (design-review 1.12.2026)
                ListSettingsSections()
                EksperimentSections()
                Section {
                    Toggle("Synk med Påminnelser", isOn: $store.syncReminders)
                }
                Section {
                    if store.chores.isEmpty {
                        Text("Ingen trykk ennå.").foregroundStyle(.secondary)
                    }
                    ForEach(store.chores) { c in
                        HStack(spacing: 12) {
                            Image(systemName: Store.choreInfo[c.chore]?.symbol ?? Chains.step(c.chore)?.symbol ?? (c.kind == "bonus" ? "star.fill" : "checkmark"))
                                .foregroundStyle(accent)
                                .frame(width: 24)
                            Text(Store.choreInfo[c.chore]?.name ?? c.label ?? Chains.step(c.chore)?.task ?? c.chore)
                            Spacer()
                            Text(Self.when(c.at)).font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    .onDelete { offsets in
                        let ids = offsets.map { store.chores[$0].id }
                        Task { for id in ids { await store.removeChore(id) } }
                    }
                } header: {
                    Text("Historikk – oppvask \(store.choreCount("oppvask")), søppel \(store.choreCount("soppel")), klesvask \(store.choreCount("vask"))")
                } footer: {
                    Text("Sveip mot venstre for å fjerne et feiltrykk.")
                }
                Section {
                    ForEach(API.shared.accounts, id: \.self) { mail in
                        Button {
                            if mail != store.account { Task { await store.switchAccount(mail) } }
                        } label: {
                            HStack {
                                Label(mail, systemImage: "person.crop.circle")
                                Spacer()
                                if mail == store.account { Image(systemName: "checkmark").foregroundStyle(accent) }
                            }
                        }
                        .foregroundStyle(.primary)
                    }
                    Button { showAdd = true } label: { Label("Legg til konto", systemImage: "plus") }
                    Button("Logg ut av \(store.account ?? "kontoen")", role: .destructive) {
                        dismiss()
                        store.logout()
                    }
                } header: {
                    Text("Kontoer")
                } footer: {
                    Text("Alle kontoene er logget inn samtidig. Trykk på en for å bytte.")
                }
            }
            .navigationTitle("Innstillinger")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $showAdd) { LoginView(adding: true).environmentObject(store) }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Ferdig") { dismiss() } }
            }
        }
    }

    private static let out: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "nb_NO")
        f.dateFormat = "EEE d.M. 'kl.' HH:mm"
        return f
    }()

    static func when(_ iso: String) -> String {
        let clean = iso.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
        guard let d = ISO8601DateFormatter().date(from: clean) else { return "" }
        return out.string(from: d)
    }
}


/// Innstillinger for hvordan lista settes opp. Lagres i Supabase, så nettsiden bruker de samme.
struct ListSettingsSections: View {
    @EnvironmentObject var store: Store

    private func bind<T>(_ kp: WritableKeyPath<ListSettings, T>) -> Binding<T> {
        Binding(get: { store.settings[keyPath: kp] }, set: { v in var s = store.settings; s[keyPath: kp] = v; store.saveSettings(s) })
    }
    private func stdBind(_ k: String) -> Binding<Int> {
        Binding(get: { store.settings.std(k) }, set: { v in var s = store.settings; s.standard[k] = v; store.saveSettings(s) })
    }
    private func vektBind(_ k: String) -> Binding<Double> {
        Binding(get: { store.settings.w(k) }, set: { v in var s = store.settings; s.vekt[k] = v; store.saveSettings(s) })
    }

    var body: some View {
        Section {
            Picker("Toppen", selection: bind(\.topp)) {
                Text("Poengtavla").tag("tavle")
                Text("Dagens strekning").tag("strekning")
            }
            Toggle("Første oppgave stor", isOn: bind(\.forste_stor))
            Toggle("Husarbeid i samme liste", isOn: bind(\.tody_samlet))
            Stepper("Vis \(store.settings.antall) om gangen", value: bind(\.antall), in: 3...15)
        } header: {
            Text("Lista")
        } footer: {
            Text("Toppen: Poengtavla viser det store tallet med fremdrift og rekorder. Dagens strekning viser et tog som kjører mot dagsmålet. Første oppgave stor: den viktigste står øverst med hele teksten. Husarbeid av: gjøremål og husarbeid (Tody) vises i hver sin liste.")
        }
        Section {
            ForEach(ListSettings.kilder, id: \.key) { k in
                Picker(k.name, selection: stdBind(k.key)) {
                    ForEach([5, 4, 3, 2, 1], id: \.self) { Text("\($0)").tag($0) }
                }
            }
        } header: {
            Text("Standard viktighet")
        } footer: {
            Text("Hvor nye oppgaver starter, etter hvor de kommer fra. Oppgaver der du har valgt viktighet selv, endres ikke.")
        }
        Section {
            ForEach(ListSettings.deler, id: \.key) { d in
                Picker(d.name, selection: vektBind(d.key)) {
                    Text("Teller ikke").tag(0.0)
                    Text("Halvt").tag(0.5)
                    Text("Vanlig").tag(1.0)
                    Text("Mye").tag(1.5)
                    Text("Dobbelt").tag(2.0)
                }
            }
        } header: {
            Text("Hvor mye teller")
        } footer: {
            Text("Scoren er opptil 100: din viktighet × 10 (opptil 50) og Claudes del (opptil 50) – frist (opptil 20), Claudes vurdering av hast (opptil 20) og hvor lenge oppgaven har ventet (opptil 10).")
        }
    }
}

/// Tegner hurtigknappens ikon med dagens antall som stort tall over symbolet.
func choreIcon(_ symbol: String, count: Int) -> UIImage {
    let size = CGSize(width: 30, height: 34)
    let renderer = UIGraphicsImageRenderer(size: size)
    let img = renderer.image { _ in
        if count > 0 {
            let num = "\(count)" as NSString
            let font = UIFont.systemFont(ofSize: 17, weight: .heavy)
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.black]
            let ns = num.size(withAttributes: attrs)
            num.draw(at: CGPoint(x: (size.width - ns.width) / 2, y: -2), withAttributes: attrs)
            if let sym = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold)) {
                let r = CGRect(x: (size.width - sym.size.width) / 2, y: size.height - sym.size.height - 1,
                               width: sym.size.width, height: sym.size.height)
                sym.withTintColor(.black).draw(in: r)
            }
        } else if let sym = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 19, weight: .regular)) {
            let r = CGRect(x: (size.width - sym.size.width) / 2, y: (size.height - sym.size.height) / 2,
                           width: sym.size.width, height: sym.size.height)
            sym.withTintColor(.black).draw(in: r)
        }
    }
    return img.withRenderingMode(.alwaysTemplate)
}


/// Viser en uke med det som skjer hver dag, og markerer forslaget med ►.
struct MiniWeek: View {
    let week: WeekProp

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let note = week.note, !note.isEmpty {
                Text(note).font(.footnote).foregroundStyle(.secondary).padding(.bottom, 2)
            }
            ForEach(week.days ?? [], id: \.d) { day in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(day.mark == true ? "►" : " ")
                        .font(.caption.bold())
                        .foregroundStyle(accent)
                        .frame(width: 12)
                    Text(Self.label(day.d))
                        .font(.caption.monospaced())
                        .foregroundStyle(day.d == Day.today ? Color.red : Color.secondary)
                        .frame(width: 66, alignment: .leading)
                    FlowChips(items: day.items ?? [])
                }
                .padding(.vertical, 3)
                .padding(.horizontal, 4)
                .background(RoundedRectangle(cornerRadius: 6).fill(day.mark == true ? accent.opacity(0.14) : Color.clear))
            }
        }
    }

    static func label(_ d: String) -> String {
        let date = Day.parse(d)
        let wd = ["søn", "man", "tir", "ons", "tor", "fre", "lør"][Calendar.current.component(.weekday, from: date) - 1]
        return "\(wd) \(Calendar.current.component(.day, from: date)).\(Calendar.current.component(.month, from: date))"
    }
}

private struct FlowChips: View {
    let items: [WeekItem]
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if items.isEmpty {
                Text("–").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(Array(items.enumerated()), id: \.offset) { _, it in
                Text(it.t)
                    .font(.caption.weight(it.k == "forslag" ? .semibold : .regular))
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .foregroundStyle(fg(it.k))
                    .background(Capsule().fill(bg(it.k)))
            }
        }
    }
    private func fg(_ k: String?) -> Color {
        switch k {
        case "forslag": return .white
        case "vakt": return .orange
        case "mote": return .blue
        case "reise": return .red
        default: return .primary
        }
    }
    private func bg(_ k: String?) -> Color {
        switch k {
        case "forslag": return accent
        case "vakt": return Color.orange.opacity(0.15)
        case "mote": return Color.blue.opacity(0.13)
        case "reise": return Color.red.opacity(0.13)
        default: return Color.secondary.opacity(0.12)
        }
    }
}


// MARK: - Kjedeknapper (oppvask, klesvask, søppel)

/// Tre knapper. Trykk på én, så folder stegene i kjeden seg ut horisontalt.
struct ChainsSection: View {
    @EnvironmentObject var store: Store
    @State private var open: String?

    var body: some View {
        Section {
            HStack(spacing: 8) {
                ForEach(Chains.groups, id: \.id) { g in
                    let on = open == g.id
                    Button {
                        withAnimation(.snappy) { open = on ? nil : g.id }
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: g.symbol).font(.title2)
                            Text(g.name).font(.footnote.weight(.semibold))
                        }
                        .frame(maxWidth: .infinity, minHeight: 56)
                        .foregroundStyle(on ? Color.white : accent)
                        .background(RoundedRectangle(cornerRadius: 12).fill(on ? accent : accent.opacity(0.12)))
                        .overlay(alignment: .topTrailing) {
                            if store.groupHasOpenRun(g.id) {
                                Circle().fill(Color.orange).frame(width: 9, height: 9).padding(6)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(g.name + (store.groupHasOpenRun(g.id) ? ", ikke ferdig" : ""))
                }
            }
            .listRowInsets(EdgeInsets(top: 6, leading: 8, bottom: 6, trailing: 8))
            if let g = open {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 14) {
                        ForEach(Chains.chains(in: g), id: \.id) { c in ChainRow(chain: c) }
                    }
                    .padding(.vertical, 2)
                }
                .listRowInsets(EdgeInsets(top: 6, leading: 8, bottom: 6, trailing: 8))
                .transition(.move(edge: .leading).combined(with: .opacity))
            }
        } footer: {
            if open != nil { Text("Hold inne på et steg for «Var allerede ren», «Elisabeth tok den» eller «Ikke aktuelt».") }
        }
        .onAppear {
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        }
    }
}

struct ChainRow: View {
    @EnvironmentObject var store: Store
    let chain: Chain

    var body: some View {
        let run = store.displayRun(chain)
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                ForEach(chain.steps, id: \.id) { s in
                    StepChip(step: s, kind: store.stepKind(s.id, run: run))
                }
            }
            if chain.bonus > 0 {
                if store.bonusEarned(chain, run: run) {
                    Label("Hele kjeden gjort: +\(chain.bonus) bonus", systemImage: "star.fill")
                        .font(.caption.weight(.bold)).foregroundStyle(.green)
                } else {
                    Text("Gjør alle \(chain.steps.count) for +\(chain.bonus) bonus")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}

struct StepChip: View {
    @EnvironmentObject var store: Store
    let step: ChainStep
    let kind: String?

    var body: some View {
        let mine = kind == "done" || kind == "clean"
        Button {
            Task { await store.logStep(step.id) }
        } label: {
            VStack(spacing: 3) {
                Image(systemName: kind == nil ? step.symbol : (mine ? "checkmark.circle.fill" : "minus.circle"))
                    .font(.title3)
                Text(step.title).font(.caption.weight(.semibold)).lineLimit(1)
                Text(kind == nil ? "+\(store.stepPoints(step))" : (mine ? "gjort" : (kind == "elisabeth" ? "Elisabeth" : "ikke aktuelt")))
                    .font(.caption2.weight(.bold).monospacedDigit())
                    .foregroundStyle(mine ? Color.green : Color.secondary)
            }
            .frame(minWidth: 72, minHeight: 64)
            .padding(.horizontal, 4)
            .foregroundStyle(kind == nil ? accent : (mine ? Color.green : Color.secondary))
            .background(RoundedRectangle(cornerRadius: 12).fill(mine ? Color.green.opacity(0.15) : accent.opacity(0.08)))
            .animation(.default, value: kind)
        }
        .buttonStyle(.plain)
        .disabled(kind != nil)
    }
}


/// Knapp i sidemenyen. Trykk, så spretter stegene i kjeden ut som en liten meny ved knappen.
struct ChainToolbarButton: View {
    @EnvironmentObject var store: Store
    let group: ChainGroup
    @State private var open = false

    var body: some View {
        let n = store.groupStepsToday(group.id)
        Button { open = true } label: {
            // Bare ikonet får ny id når tallet endres. Får selve knappen ny id mens menyen er åpen,
            // blir menyen hengende usynlig, og da virker ingen av knappene i sidemenyen.
            // SF Symbol med systemets merke (badge) for antallet i dag (Tor 30.11.2026, se DESIGN.md)
            Label { Text(group.name) } icon: { Image(systemName: group.symbol) }
        }
        .badge(n)
        .accessibilityValue(store.groupHasOpenRun(group.id) ? "ikke ferdig" : "\(n) i dag")
        .popover(isPresented: $open, arrowEdge: .top) {
            VStack(alignment: .leading, spacing: 8) {
                Text(group.name).font(.headline)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 14) {
                        ForEach(Chains.chains(in: group.id), id: \.id) { c in ChainRow(chain: c) }
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: 360)
            .environmentObject(store)
            .presentationCompactAdaptation(.popover)
        }
    }
}

/// Dra oppgaver til listene i sidepanelet – bare på den indre skjermen, så langt trykk på den ytre er som før.
private struct DraIndreSkjerm: ViewModifier {
    let on: Bool
    let id: String
    func body(content: Content) -> some View {
        if on { content.draggable(id) } else { content }
    }
}

/// Tekstfelt der Retur kaller `onReturn` uten å lukke tastaturet først.
struct ReturnField: UIViewRepresentable {
    let placeholder: String
    @Binding var text: String
    var onDone: (() -> Void)? = nil
    var onNext: (() -> Void)? = nil
    let onReturn: () -> Void

    func makeUIView(context: Context) -> UITextField {
        let f = UITextField()
        f.placeholder = placeholder
        f.font = .preferredFont(forTextStyle: .body)
        f.adjustsFontForContentSizeCategory = true
        f.returnKeyType = .done
        f.enablesReturnKeyAutomatically = true
        f.delegate = context.coordinator
        f.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .editingChanged)
        f.setContentHuggingPriority(.defaultLow, for: .horizontal)
        // «Gjort med en gang» og «Neste» over tastaturet
        let bar = UIToolbar()
        bar.sizeToFit()
        let c = context.coordinator
        let done = UIBarButtonItem(title: "Gjort med en gang", image: UIImage(systemName: "checkmark.circle"),
                                   primaryAction: UIAction { _ in c.parent.onDone?() })
        let next = UIBarButtonItem(title: "Neste", image: UIImage(systemName: "plus"),
                                   primaryAction: UIAction { _ in c.parent.onNext?() })
        done.isEnabled = false; next.isEnabled = false
        c.buttons = [done, next]
        bar.items = [done, .flexibleSpace(), next]
        f.inputAccessoryView = bar
        DispatchQueue.main.async { f.becomeFirstResponder() }
        return f
    }
    func updateUIView(_ f: UITextField, context: Context) {
        if f.text != text { f.text = text }
        context.coordinator.parent = self
        context.coordinator.buttons.forEach { $0.isEnabled = !text.trimmingCharacters(in: .whitespaces).isEmpty }
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: ReturnField
        var buttons: [UIBarButtonItem] = []
        init(_ p: ReturnField) { parent = p }
        @objc func changed(_ f: UITextField) { parent.text = f.text ?? "" }
        func textFieldShouldReturn(_ f: UITextField) -> Bool {
            parent.onReturn()
            return false   // behold tastaturet; arket lukkes med det
        }
    }
}
