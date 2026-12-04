import SwiftUI
import AppKit
import UserNotifications

/// Appens grønne farge, den samme som på iPhone.
let accent = Color(red: 0.12, green: 0.42, blue: 0.33)

// MARK: - Listene i sidepanelet

enum MacListe: Hashable {
    case idag, gjoremal, husarbeid, senereIDag, imorgen, senere, gjort, prosjekt(String)

    /// Listene med fast plass (⌘1–⌘7).
    static let faste: [MacListe] = [.idag, .gjoremal, .husarbeid, .senereIDag, .imorgen, .senere, .gjort]

    @MainActor var title: String {
        switch self {
        case .idag: return "I dag"
        case .gjoremal: return "Gjøremål"
        case .husarbeid: return "Husarbeid"
        case .senereIDag: return "Senere i dag"
        case .imorgen: return "I morgen"
        case .senere: return "Senere"
        case .gjort: return "Gjort i dag"
        case .prosjekt(let k): return Store.shared.projects[k] ?? k
        }
    }
    var symbol: String {
        switch self {
        case .idag: return "sun.max"
        case .gjoremal: return "checklist"
        case .husarbeid: return "house"
        case .senereIDag: return "clock"
        case .imorgen: return "sunrise"
        case .senere: return "calendar"
        case .gjort: return "checkmark.circle"
        case .prosjekt: return "folder"
        }
    }
}

// MARK: - Hovedvinduet: lister | oppgaver | oppgaven

struct MacMainView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var ui: MacUI
    @State private var extra = 0
    @State private var extraChores = 0

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 230, ideal: 270, max: 340)
        } content: {
            content
                .navigationSplitViewColumnWidth(min: 340, ideal: 440)
        } detail: {
            if let id = ui.selectedId, store.tasks.contains(where: { $0.id == id }) {
                MacDetailView(taskId: id).id(id)
            } else {
                ContentUnavailableView("Velg en oppgave", systemImage: "checklist",
                                       description: Text("Klikk på en oppgave for å se den her. Dra oppgaver til listene til venstre for å flytte dem."))
            }
        }
        .sheet(isPresented: $ui.showNew) { MacNewTaskSheet().environmentObject(store) }
        .sheet(isPresented: $ui.showSort) { SorteringView().environmentObject(store) }
        .overlay(alignment: .bottom) {
            BunnBobler { MacUndoBanner(item: $0) }
        }
        .task { await ticker() }
        .onAppear { apneLenke() }
        .onChange(of: store.openTaskId) { _, _ in apneLenke() }
        .onChange(of: store.tasks.count) { _, _ in apneLenke() }
    }

    /// gjoreliste://task/<id> (f.eks. fra Brev): vis lista oppgaven ligger i og marker den.
    /// Venter til oppgavene er lastet hvis lenken kom ved oppstart.
    private func apneLenke() {
        guard let id = store.openTaskId, let t = store.tasks.first(where: { $0.id == id }) else { return }
        store.openTaskId = nil
        let has: ([TaskRow]) -> Bool = { $0.contains { $0.id == id } }
        let liste: MacListe
        if t.done == true || t.dropped == true { liste = .gjort }
        else if has(store.todoList().filter { !store.isChore($0) }) { liste = .gjoremal }
        else if store.isChore(t) { liste = .husarbeid }
        else if has(store.laterToday()) { liste = .senereIDag }
        else if has(store.tomorrowList()) { liste = .imorgen }
        else if has(store.laterList()) { liste = .senere }
        else { liste = .prosjekt(t.p ?? "inn") }
        ui.search = ""
        ui.liste = liste
        ui.selectedId = id
        NSApp.activate()
    }

    // MARK: Sidepanelet

    private var sidebar: some View {
        List(selection: $ui.liste) {
            Section {
                MacHero()
                    .selectionDisabled()
                    .listRowSeparator(.hidden)
            }
            Section("Lister") {
                sideRow(.idag, store.todoList().count + store.choreList().count)
                sideRow(.gjoremal, store.todoList().filter { !store.isChore($0) }.count)
                sideRow(.husarbeid, store.openList().filter(store.isChore).count)
                let later = store.laterToday().count
                if later > 0 { sideRow(.senereIDag, later) }
                sideRow(.imorgen, store.tomorrowList().count)
                sideRow(.senere, store.laterList().count)
                sideRow(.gjort, store.doneToday().count)
            }
            let prosjekter = store.projects.keys.sorted { (store.projects[$0] ?? $0) < (store.projects[$1] ?? $1) }
                .map { ($0, store.projectList($0).count) }.filter { $0.1 > 0 }
            if !prosjekter.isEmpty {
                Section("Prosjekter") {
                    ForEach(prosjekter, id: \.0) { k, n in sideRow(.prosjekt(k), n) }
                }
            }
        }
        .listStyle(.sidebar)
    }

    private func sideRow(_ l: MacListe, _ n: Int) -> some View {
        Label(l.title, systemImage: l.symbol)
            .badge(n)
            .tag(l)
            .dropDestination(for: String.self) { ids, _ in
                let ts = ids.compactMap { id in store.tasks.first { $0.id == id } }
                guard !ts.isEmpty else { return false }
                Task { for t in ts { await flytt(t, til: l) } }
                return true
            }
    }

    private func flytt(_ t: TaskRow, til l: MacListe) async {
        switch l {
        case .idag, .gjoremal: await store.bringBack(t)
        case .imorgen: await store.snooze(t, to: Day.add(store.today, 1))
        case .senere: await store.snooze(t, to: Day.nextMonday(store.today))
        case .gjort: await store.complete(t)
        case .prosjekt(let k): await store.setProject(t, k)
        case .husarbeid, .senereIDag: break
        }
    }

    // MARK: Midten

    private var content: some View {
        let l = ui.liste ?? .idag
        return List(selection: $ui.selectedId) {
            switch l {
            case .idag:
                todaySections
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
                doneSection
            case .prosjekt(let k):
                rows(store.projectList(k), empty: "Ingen åpne oppgaver i prosjektet.")
            }
            if let e = store.error {
                Section { Text(e).foregroundStyle(.red).font(.footnote) }
            }
        }
        .listStyle(.inset)
        .navigationTitle(l.title)
        .navigationSubtitle(subtitle)
        .searchable(text: $ui.search, placement: .toolbar, prompt: "Søk i oppgavene")
        .onDeleteCommand {
            if let id = ui.selectedId, let t = store.tasks.first(where: { $0.id == id }) { Task { await store.drop(t) } }
        }
        .toolbar { toolbar }
        .refreshable { await store.load() }
    }

    private var subtitle: String {
        let st = store.todayStats()
        return "\(st.p) poeng i dag · \(st.n) gjort"
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            ForEach(Chains.groups, id: \.id) { g in MacChainMenu(group: g) }
            if store.aktiv(.sortering) && !store.sorteringsListe().isEmpty {
                Button { ui.showSort = true } label: {
                    Label("Sorter nye oppgaver", systemImage: "rectangle.stack")
                }
                .badge(min(store.sorteringsListe().count, SorteringView.rundeStr))
                .help("Sorter nye oppgaver fra Claude: ← stryk, ↓ i morgen, → behold (⇧⌘S)")
            }
            Button { Task { await store.load() } } label: {
                Label("Oppdater", systemImage: "arrow.clockwise")
            }
            .help("Hent det nyeste (⌘R)")
            Button { ui.showNew = true } label: {
                Label("Ny oppgave", systemImage: "plus")
            }
            .help("Ny oppgave (⌘N)")
        }
    }

    private func filtered(_ list: [TaskRow]) -> [TaskRow] {
        let q = ui.search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return list }
        return list.filter { $0.t.lowercased().contains(q) || ($0.w ?? "").lowercased().contains(q) }
    }

    @ViewBuilder
    private var todaySections: some View {
        let todo = filtered(store.todoList())
        listSection(store.settings.tody_samlet ? "Gjøremål og husarbeid" : "Gjøremål", todo, extra: $extra,
                    empty: "Alt er gjort. Ta fri.", leadFirst: store.settings.forste_stor)
        if !store.settings.tody_samlet {
            listSection("Husarbeid", filtered(store.choreList()), extra: $extraChores, empty: "Ikke noe husarbeid nå.")
        }
        let later = filtered(store.laterToday())
        if !later.isEmpty {
            Section("Senere i dag") {
                ForEach(later) { t in
                    LabeledContent(t.t, value: t.kl ?? "")
                        .foregroundStyle(.secondary)
                        .tag(t.id)
                }
            }
        }
    }

    @ViewBuilder
    private func rows(_ list: [TaskRow], leadFirst: Bool = false, empty: String) -> some View {
        let l = filtered(list)
        Section {
            if l.isEmpty { Text(ui.search.isEmpty ? empty : "Ingen treff.").foregroundStyle(.secondary) }
            ForEach(l) { t in
                MacTaskRow(task: t, lead: leadFirst && ui.search.isEmpty && t.id == l.first?.id).tag(t.id)
            }
        }
        .animation(.spring(duration: 0.45), value: l.map(\.id))
    }

    /// De øverste (antall i innstillingene + 5 på Mac) og «Vis 5 til» for resten.
    @ViewBuilder
    private func listSection(_ title: String, _ list: [TaskRow], extra: Binding<Int>, empty: String, leadFirst: Bool = false) -> some View {
        let n = min(list.count, max(1, store.settings.antall) + 5)
        let shown = min(extra.wrappedValue, list.count - n)
        let left = list.count - n - shown
        Section {
            if list.isEmpty { Text(ui.search.isEmpty ? empty : "Ingen treff.").foregroundStyle(.secondary) }
            ForEach(Array(list.prefix(n + shown))) { t in
                MacTaskRow(task: t, lead: leadFirst && ui.search.isEmpty && t.id == list.first?.id).tag(t.id)
            }
            if left > 0 {
                Button { withAnimation { extra.wrappedValue = shown + 5 } } label: {
                    Label("Vis \(min(5, left)) til (\(left) igjen)", systemImage: "chevron.down")
                }
                .buttonStyle(.link)
            } else if shown > 0 {
                Button { withAnimation { extra.wrappedValue = 0 } } label: {
                    Label("Vis færre", systemImage: "chevron.up")
                }
                .buttonStyle(.link)
            }
        } header: {
            Text(title)
        }
        .animation(.spring(duration: 0.45), value: list.map(\.id))
    }

    @ViewBuilder
    private var doneSection: some View {
        let done = filtered(store.doneToday())
        Section {
            if done.isEmpty {
                Text("Ingenting gjort ennå i dag. Den første gir poeng.").foregroundStyle(.secondary)
            }
            ForEach(done) { t in
                Label { Text(t.t) } icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(accent) }
                    .tag(t.id)
            }
        } footer: {
            if !done.isEmpty { Text("\(done.count) gjort i dag. Godt jobbet.") }
        }
    }

    private func ticker() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(30))
            store.tick()
        }
    }
}

// MARK: - En oppgave i lista

struct MacTaskRow: View {
    @EnvironmentObject var store: Store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let task: TaskRow
    let lead: Bool
    @State private var huket = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Button {
                guard !huket else { return }
                withAnimation(reduceMotion ? nil : .spring(duration: 0.3, bounce: 0.4)) { huket = true }
                Task {
                    try? await Task.sleep(for: .seconds(reduceMotion ? 0.2 : 0.6))
                    await store.complete(task)
                }
            } label: {
                Image(systemName: huket ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(huket ? AnyShapeStyle(accent) : AnyShapeStyle(.secondary))
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.plain)
            .help("Merk som gjort (⌘↩)")
            .accessibilityLabel("Merk som gjort")

            VStack(alignment: .leading, spacing: 3) {
                if lead {
                    Text("Neste").font(.caption.bold()).textCase(.uppercase).foregroundStyle(accent)
                }
                Text(task.t)
                    .font(lead ? .headline : .body)
                    .lineLimit(lead ? nil : 2)
                if store.kildeKort(task) != nil || task.frist != nil || task.star == 1 {
                    HStack(spacing: 10) {
                        if let k = store.kildeKort(task) { Label(k.0, systemImage: k.1) }
                        if let f = task.frist {
                            Label("Frist " + Day.label(f, today: store.today).lowercased(), systemImage: "calendar")
                        }
                        if task.star == 1 { Label("viktig", systemImage: "star.fill").foregroundStyle(.orange) }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            MacImportance(task: task)
        }
        .padding(.vertical, 3)
        .draggable(task.id)
        .contextMenu { MacTaskMenu(task: task) }
        // Sveip med to fingre på styreflaten: til venstre stryker, til høyre utsetter (som på iPhone)
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button(role: .destructive) { Task { await store.drop(task) } } label: { Label("Stryk", systemImage: "xmark") }
        }
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button { Task { await store.snooze(task, to: Day.add(store.today, 1)) } } label: {
                Label("I morgen", systemImage: "clock.arrow.circlepath")
            }
            .tint(.orange)
        }
    }
}

/// Høyreklikk-menyen på en oppgave.
struct MacTaskMenu: View {
    @EnvironmentObject var store: Store
    let task: TaskRow
    var body: some View {
        Button { Task { await store.complete(task) } } label: { Label("Gjort", systemImage: "checkmark.circle") }
        Button { Task { await store.snooze(task, to: Day.add(store.today, 1)) } } label: { Label("I morgen", systemImage: "arrow.turn.up.right") }
        Button { Task { await store.snooze(task, to: Day.nextMonday(store.today)) } } label: { Label("Mandag", systemImage: "calendar") }
        PrioritetMenyvalg(task: task)
        if !store.projects.isEmpty {
            Menu {
                ForEach(store.projects.keys.sorted { (store.projects[$0] ?? $0) < (store.projects[$1] ?? $1) }, id: \.self) { k in
                    Button(store.projects[k] ?? k) { Task { await store.setProject(task, k) } }
                }
            } label: { Label("Flytt til prosjekt", systemImage: "folder") }
        }
        Divider()
        Button { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(task.t, forType: .string) } label: {
            Label("Kopier tekst", systemImage: "doc.on.doc")
        }
        Divider()
        Button(role: .destructive) { Task { await store.drop(task) } } label: { Label("Stryk", systemImage: "xmark") }
    }
}

/// Poengene for å fullføre, til høyre i raden. Klikk for å endre viktigheten.
struct MacImportance: View {
    @EnvironmentObject var store: Store
    let task: TaskRow
    static let names = [5: "Haster mest", 4: "Viktig", 3: "Vanlig", 2: "Kan vente litt", 1: "Kan vente"]

    var body: some View {
        let pr = store.prioritet(task)
        let topp = pr == .hevet
        Menu {
            PrioritetMenyvalg(task: task)
        } label: {
            Text("+\(store.pts(task))")
                .font(.callout.weight(.bold).monospacedDigit())
                .foregroundStyle(topp ? Color.white : accent)
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
                .background(Capsule().fill(topp ? accent : accent.opacity(0.12)))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Prioritet: \(pr.navn.lowercased()) – klikk for å heve eller dempe (⌥⌘↑ / ⌥⌘↓)")
        .accessibilityLabel("\(store.pts(task)) poeng. Prioritet \(pr.navn.lowercased())")
    }
}

// MARK: - Poengtoppen

struct MacHero: View {
    @EnvironmentObject var store: Store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
            if reached { reachedCard(st) } else { tavle(st, goal: goal, ms: ms) }
        }
        .animation(reduceMotion ? nil : .spring(duration: 0.45, bounce: 0.3), value: st.p)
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

    private func tavle(_ st: (n: Int, p: Int), goal: Int, ms: (verdi: Int, mal: Int, tekst: String, nadd: Bool)) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(Self.greeting()).font(.subheadline).foregroundStyle(.secondary)
            HStack(alignment: .lastTextBaseline, spacing: 10) {
                bigNumber(st.p)
                VStack(alignment: .leading, spacing: 1) {
                    Text("poeng i dag").font(.headline)
                    Text(ms.tekst).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .overlay(alignment: .topTrailing) { gainBadge }
            bar(value: Double(ms.verdi) / Double(max(1, ms.mal)))
            chips(st)
            if store.syncing { Text("Oppdaterer …").font(.caption2).foregroundStyle(.secondary) }
        }
        .padding(.vertical, 6)
    }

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
            Text("Alt etter målet er bonus.").font(.footnote).opacity(0.85).padding(.top, 4)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(accent.gradient, in: .rect(cornerRadius: 18))
        .overlay(alignment: .topTrailing) { gainBadge.foregroundStyle(.white).padding(12) }
        .padding(.vertical, 6)
    }

    private func bigNumber(_ p: Int, color: Color = accent) -> some View {
        Text("\(p)")
            .font(.system(size: 56, weight: .heavy, design: .rounded))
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
                .transition(.scale(scale: 0.4).combined(with: .opacity))
                .accessibilityHidden(true)
        }
    }

    private func bar(value: Double) -> some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(accent.opacity(0.14))
                Capsule().fill(accent.gradient).frame(width: max(8, g.size.width * min(1, value)))
            }
        }
        .frame(height: 8)
        .accessibilityHidden(true)
    }

    private func chips(_ st: (n: Int, p: Int)) -> some View {
        let streak = store.streak()
        let best = store.weekBest()
        return HStack(spacing: 6) {
            if streak > 0 { chip("flame.fill", .orange, "\(streak) d").help("\(streak) dager på rad") }
            chip("checkmark.circle.fill", accent, "\(st.n) gjort")
            if best > 0 { chip("trophy.fill", .yellow, "\(best)").help("Ukas beste") }
            if store.aktiv(.ajour) { chip("target", .teal, store.ajourTekst()).help("Ajour med alt hvis du når dagsmålet hver dag") }
        }
    }

    private func chip(_ symbol: String, _ tint: Color, _ text: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).foregroundStyle(tint)
            Text(text).fixedSize()
        }
        .font(.callout.weight(.semibold))
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(Color(nsColor: .controlBackgroundColor), in: .capsule)
    }
}

// MARK: - Husarbeid-knappene i verktøylinja

struct MacChainMenu: View {
    @EnvironmentObject var store: Store
    let group: ChainGroup

    var body: some View {
        let n = store.groupStepsToday(group.id)
        Menu {
            ForEach(Chains.chains(in: group.id), id: \.id) { c in
                let run = store.displayRun(c)
                Section(c.steps.count > 1 ? (c.bonus > 0 ? "Alle \(c.steps.count) gir +\(c.bonus) bonus" : "") : "") {
                    ForEach(c.steps, id: \.id) { s in
                        let kind = store.stepKind(s.id, run: run)
                        Button {
                            Task { await store.logStep(s.id) }
                        } label: {
                            if kind == "done" || kind == "clean" {
                                Label("\(s.title) – gjort", systemImage: "checkmark.circle.fill")
                            } else if kind != nil {
                                Label("\(s.title) – \(kind == "elisabeth" ? "Elisabeth" : "ikke aktuelt")", systemImage: "minus.circle")
                            } else {
                                Label("\(s.title)  +\(store.stepPoints(s))", systemImage: s.symbol)
                            }
                        }
                        .disabled(kind != nil)
                    }
                }
            }
        } label: {
            Label(n > 0 ? "\(group.name) (\(n))" : group.name, systemImage: group.symbol)
        }
        .help(store.groupHasOpenRun(group.id) ? "\(group.name) – ikke ferdig" : "\(group.name): \(n) i dag")
    }
}

// MARK: - Oppgaven til høyre

struct MacDetailView: View {
    @EnvironmentObject var store: Store
    let taskId: String
    @State private var date = Date().addingTimeInterval(86_400)
    @State private var visHvorfor = false

    var body: some View {
        if let t = store.tasks.first(where: { $0.id == taskId }) {
            form(t)
        } else {
            ContentUnavailableView("Oppgaven finnes ikke lenger", systemImage: "questionmark.circle")
        }
    }

    @ViewBuilder
    private func form(_ t: TaskRow) -> some View {
        let sources = t.src ?? []
        let docs: [(String, URL)] = (t.docs ?? []).compactMap { d in
            guard let u = d.url, let url = URL(string: u) else { return nil }
            return (d.t ?? "Åpne", url)
        }
        let open = t.done != true && t.dropped != true
        Form {
            Section {
                Text(t.t).font(.title3.weight(.semibold)).textSelection(.enabled)
                if let w = t.w, !w.isEmpty {
                    Text(w).foregroundStyle(.secondary).textSelection(.enabled)
                }
                if open {
                    HStack(spacing: 10) {
                        Button { Task { await store.complete(t) } } label: {
                            Label("Gjort", systemImage: "checkmark.circle.fill").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(accent)
                        .controlSize(.large)
                        .keyboardShortcut(.return, modifiers: .command)
                        Button { Task { await store.snooze(t, to: Day.add(store.today, 1)) } } label: {
                            Label("I morgen", systemImage: "arrow.turn.up.right").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .tint(.orange)
                        .controlSize(.large)
                    }
                } else {
                    Label(t.done == true ? "Gjort" : "Strøket", systemImage: t.done == true ? "checkmark.circle.fill" : "xmark.circle")
                        .foregroundStyle(.secondary)
                }
            }
            Section {
                PrioritetKnapper(task: t)
                LabeledContent("Score") { Text("\(store.score(t)) av 100").bold().monospacedDigit() }
                DisclosureGroup(isExpanded: $visHvorfor) {
                    ForEach(store.scoreParts(t)) { part in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(part.title)
                                Spacer()
                                Text(part.points > 0 ? "+\(part.points)" : "\(part.points)").monospacedDigit().foregroundStyle(.secondary)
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
                                .labelsHidden()
                            }
                        }
                        .padding(.vertical, 2)
                    }
                } label: {
                    // Hele teksten kan klikkes, ikke bare pila (Tor 3.12.2026)
                    Text("Vis hvorfor")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .onTapGesture { withAnimation(.snappy) { visHvorfor.toggle() } }
                }
            } header: {
                Text("Prioritet og score")
            } footer: {
                Text("Lista sorteres etter scoren. Hev eller demp med ett klikk; klikk igjen for normal. Er du uenig i en del, sett den til Halv eller Av.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(Array((t.weeks ?? []).enumerated()), id: \.offset) { _, wk in
                Section(wk.title ?? "Uka") { MacMiniWeek(week: wk) }
            }
            if !sources.isEmpty {
                Section("Hvor kommer dette fra") {
                    ForEach(sources, id: \.self) { s in
                        VStack(alignment: .leading, spacing: 4) {
                            let metaText = [s.at, s.who, s.k].compactMap { $0 }.joined(separator: " · ")
                            if !metaText.isEmpty { Text(metaText).font(.caption).foregroundStyle(.secondary) }
                            if let q = s.q { Text("«\(q)»").italic().textSelection(.enabled) }
                            if let u = s.url, let url = URL(string: u) {
                                Link(s.t ?? "Åpne", destination: url).font(.callout)
                            } else if let tt = s.t {
                                Text(tt).font(.callout).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            if !docs.isEmpty {
                Section("Dokumenter") {
                    ForEach(docs.indices, id: \.self) { i in Link(docs[i].0, destination: docs[i].1) }
                }
            }
            if open {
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
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section {
                    Toggle("Viktig for meg", isOn: Binding(get: { t.star == 1 }, set: { _ in Task { await store.star(t, 1) } }))
                    Toggle("Kan vente", isOn: Binding(get: { t.star == -1 }, set: { _ in Task { await store.star(t, -1) } }))
                    if !store.projects.isEmpty {
                        Picker("Prosjekt", selection: Binding(get: { t.p ?? "inn" }, set: { k in Task { await store.setProject(t, k) } })) {
                            ForEach(store.projects.keys.sorted { (store.projects[$0] ?? $0) < (store.projects[$1] ?? $1) }, id: \.self) { k in
                                Text(store.projects[k] ?? k).tag(k)
                            }
                        }
                    }
                }
                Section("Utsett til") {
                    HStack {
                        Button("I morgen") { Task { await store.snooze(t, to: Day.add(store.today, 1)) } }
                        Button("Mandag") { Task { await store.snooze(t, to: Day.nextMonday(store.today)) } }
                        Button("Om en uke") { Task { await store.snooze(t, to: Day.add(store.today, 7)) } }
                    }
                    HStack {
                        DatePicker("Annen dag", selection: $date, in: Date()..., displayedComponents: .date)
                        Button("Utsett") { Task { await store.snooze(t, to: Day.iso(date)) } }
                    }
                    if t.snooze != nil {
                        Button("Hent tilbake til i dag") { Task { await store.bringBack(t) } }
                    }
                }
                Section {
                    Button("Ikke aktuelt – stryk", role: .destructive) { Task { await store.drop(t) } }
                }
            }
        }
        .formStyle(.grouped)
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
}

/// En uke med det som skjer hver dag, og forslaget markert med ►.
struct MacMiniWeek: View {
    let week: WeekProp
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let note = week.note, !note.isEmpty {
                Text(note).font(.footnote).foregroundStyle(.secondary).padding(.bottom, 2)
            }
            ForEach(week.days ?? [], id: \.d) { day in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(day.mark == true ? "►" : " ").font(.caption.bold()).foregroundStyle(accent).frame(width: 12)
                    Text(Self.label(day.d))
                        .font(.caption)
                        .foregroundStyle(day.d == Day.today ? Color.red : Color.secondary)
                        .frame(width: 66, alignment: .leading)
                    HStack(spacing: 4) {
                        if (day.items ?? []).isEmpty { Text("–").font(.caption).foregroundStyle(.secondary) }
                        ForEach(Array((day.items ?? []).enumerated()), id: \.offset) { _, it in
                            Text(it.t)
                                .font(.caption.weight(it.k == "forslag" ? .semibold : .regular))
                                .padding(.horizontal, 7).padding(.vertical, 2)
                                .foregroundStyle(it.k == "forslag" ? Color.white : Color.primary)
                                .background(Capsule().fill(it.k == "forslag" ? accent : Color.secondary.opacity(0.12)))
                        }
                    }
                }
                .padding(.vertical, 2)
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

// MARK: - Ny oppgave

struct MacNewTaskSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @FocusState private var fokus: Bool
    private var tom: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Ny oppgave").font(.headline)
            TextField("Noe du må huske?", text: $text)
                .textFieldStyle(.roundedBorder)
                .font(.title3)
                .focused($fokus)
                .onSubmit { legg(.lukk) }
            HStack {
                Button("Avbryt", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button { legg(.gjort) } label: { Label("Gjort med en gang", systemImage: "checkmark.circle") }
                    .keyboardShortcut(.return, modifiers: .command)
                    .help("Legg til og kryss av (⌘↩)")
                    .disabled(tom)
                Button { legg(.neste) } label: { Label("Neste", systemImage: "plus") }
                    .keyboardShortcut(.return, modifiers: .option)
                    .help("Legg til og skriv en til (⌥↩)")
                    .disabled(tom)
                Button("Legg til") { legg(.lukk) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(tom)
            }
        }
        .padding(20)
        .frame(width: 520)
        .onAppear { fokus = true }
    }

    private enum Modus { case lukk, neste, gjort }
    private func legg(_ m: Modus) {
        let v = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !v.isEmpty else { return }
        text = ""
        switch m {
        case .lukk: Task { await store.add(v) }; dismiss()
        case .neste: Task { await store.add(v) }; fokus = true
        case .gjort: Task { await store.addDone(v) }; dismiss()
        }
    }
}

// MARK: - Angre-boblen

struct MacUndoBanner: View {
    @EnvironmentObject var store: Store
    let item: UndoItem
    var body: some View {
        HStack(spacing: 12) {
            Text(item.text).lineLimit(1)
            Button("Angre") { Task { await store.undo(item) } }
                .buttonStyle(.link)
                .fontWeight(.semibold)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .background(.regularMaterial, in: Capsule())
        .shadow(color: .black.opacity(0.12), radius: 8, y: 2)
        .padding(.bottom, 14)
        .transition(.move(edge: .bottom).combined(with: .opacity))
        .id(item.id)
    }
}

// MARK: - Innlogging

struct MacLoginView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    var adding = false
    @State private var email = ""
    @State private var password = ""
    @State private var message = ""
    @State private var busy = false

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "checklist").font(.system(size: 44)).foregroundStyle(accent)
            Text(adding ? "Legg til konto" : "Gjøreliste").font(.largeTitle.bold())
            Text("Logg inn med e-posten og passordet du bruker i appen på iPhone.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Form {
                TextField("E-post", text: $email)
                    .textContentType(.username)
                SecureField("Passord", text: $password)
                    .textContentType(.password)
            }
            .formStyle(.grouped)
            .frame(width: 380, height: 130)
            HStack {
                if adding { Button("Avbryt") { dismiss() }.keyboardShortcut(.cancelAction) }
                Button(busy ? "Logger inn …" : "Logg inn") { Task { await login() } }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .tint(accent)
                    .disabled(busy || email.isEmpty || password.isEmpty)
            }
            if !message.isEmpty { Text(message).foregroundStyle(.red).font(.footnote) }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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

// MARK: - Innstillinger (⌘,)

struct MacSettingsView: View {
    var body: some View {
        TabView {
            MacListSettings().tabItem { Label("Lista", systemImage: "checklist") }
            MacChoreHistory().tabItem { Label("Husarbeid", systemImage: "house") }
            Form { EksperimentSections() }.formStyle(.grouped).tabItem { Label("Spill", systemImage: "sparkles") }
            MacAccounts().tabItem { Label("Kontoer", systemImage: "person.crop.circle") }
        }
        .frame(width: 560, height: 520)
    }
}

struct MacListSettings: View {
    @EnvironmentObject var store: Store

    private func bind<T>(_ kp: WritableKeyPath<ListSettings, T>) -> Binding<T> {
        Binding(get: { store.settings[keyPath: kp] }, set: { v in var s = store.settings; s[keyPath: kp] = v; store.saveSettings(s) })
    }
    private func stdBind(_ k: String) -> Binding<Int> {
        Binding(get: { Prioritet(imp: store.settings.std(k)).rawValue }, set: { v in var s = store.settings; s.standard[k] = v; store.saveSettings(s) })
    }
    private func vektBind(_ k: String) -> Binding<Double> {
        Binding(get: { store.settings.w(k) }, set: { v in var s = store.settings; s.vekt[k] = v; store.saveSettings(s) })
    }

    var body: some View {
        Form {
            Section {
                Toggle("Første oppgave stor", isOn: bind(\.forste_stor))
                Toggle("Husarbeid i samme liste", isOn: bind(\.tody_samlet))
                Stepper("Vis \(store.settings.antall) om gangen (+5 på Mac)", value: bind(\.antall), in: 3...15)
            } header: {
                Text("Lista")
            } footer: {
                Text("Innstillingene er de samme på iPhone, Mac og nettsiden.").font(.footnote).foregroundStyle(.secondary)
            }
            Section("Standard prioritet") {
                ForEach(ListSettings.kilder, id: \.key) { k in
                    Picker(k.name, selection: stdBind(k.key)) {
                        ForEach(Prioritet.allCases) { Text($0.navn).tag($0.rawValue) }
                    }
                }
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
                Text("Scoren er opptil 100: din prioritet (dempet 10, normal 30, hevet 50) og Claudes del (opptil 50) – frist (opptil 20), Claudes vurdering av hast (opptil 20) og hvor lenge oppgaven har ventet (opptil 10).")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

struct MacChoreHistory: View {
    @EnvironmentObject var store: Store
    var body: some View {
        Form {
            Section {
                if store.chores.isEmpty { Text("Ingen trykk ennå.").foregroundStyle(.secondary) }
                ForEach(store.chores) { c in
                    HStack(spacing: 10) {
                        Image(systemName: Store.choreInfo[c.chore]?.symbol ?? Chains.step(c.chore)?.symbol ?? (c.kind == "bonus" ? "star.fill" : "checkmark"))
                            .foregroundStyle(accent).frame(width: 22)
                        Text(Store.choreInfo[c.chore]?.name ?? c.label ?? Chains.step(c.chore)?.task ?? c.chore)
                        Spacer()
                        Text(Self.when(c.at)).foregroundStyle(.secondary)
                        Button { Task { await store.removeChore(c.id) } } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless)
                            .help("Fjern et feiltrykk")
                    }
                }
            } header: {
                Text("Historikk – oppvask \(store.choreCount("oppvask")), søppel \(store.choreCount("soppel")), klesvask \(store.choreCount("vask"))")
            }
        }
        .formStyle(.grouped)
    }

    private static let inn = ISO8601DateFormatter()   // lages én gang (4.12.2026)
    private static let out: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "nb_NO")
        f.dateFormat = "EEE d.M. 'kl.' HH:mm"
        return f
    }()
    static func when(_ iso: String) -> String {
        let clean = iso.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
        guard let d = inn.date(from: clean) else { return "" }
        return out.string(from: d)
    }
}

struct MacAccounts: View {
    @EnvironmentObject var store: Store
    @State private var showAdd = false
    var body: some View {
        Form {
            Section {
                ForEach(API.shared.accounts, id: \.self) { mail in
                    HStack {
                        Label(mail, systemImage: "person.crop.circle")
                        Spacer()
                        if mail == store.account {
                            Image(systemName: "checkmark").foregroundStyle(accent)
                        } else {
                            Button("Bytt til") { Task { await store.switchAccount(mail) } }
                        }
                    }
                }
                Button { showAdd = true } label: { Label("Legg til konto", systemImage: "plus") }
                Button("Logg ut av \(store.account ?? "kontoen")", role: .destructive) { store.logout() }
            } header: {
                Text("Kontoer")
            } footer: {
                Text("Alle kontoene er logget inn samtidig. Påminnelser synkes av iPhone-appen, ikke Mac-en.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section("Varsler") {
                Button("Slå på varsler for oppgaver med klokkeslett") {
                    UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
                }
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $showAdd) { MacLoginView(adding: true).environmentObject(store).frame(width: 460, height: 420) }
    }
}
