import SwiftUI
import UserNotifications

// MARK: - Skjermene for spill og eksperimenter (delt mellom iPhone og Mac, Tor 3.12.2026)

/// Boblen nederst som spør om en spillfunksjon hjalp. Samme plass og form som angre-boblen.
struct SporsmalBanner: View {
    @EnvironmentObject var store: Store
    let s: Sporsmal

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: s.eks.symbol).foregroundStyle(accent).accessibilityHidden(true)
            Text(s.tekst).font(.subheadline).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            Button { Task { await store.svar(s, 1) } } label: {
                Image(systemName: "hand.thumbsup.fill").frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityLabel("Ja, det hjalp")
            Button { Task { await store.svar(s, -1) } } label: {
                Image(systemName: "hand.thumbsdown.fill").frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityLabel("Nei, det var i veien")
            .tint(.secondary)
        }
        .buttonStyle(.borderless)
        .padding(.leading, 16)
        .padding(.trailing, 6)
        .background(.regularMaterial, in: Capsule())
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
        .transition(.move(edge: .bottom).combined(with: .opacity))
        .id(s.id)
    }
}

/// Angre-boblen eller spørsmålet, aldri begge samtidig.
struct BunnBobler<Undo: View>: View {
    @EnvironmentObject var store: Store
    let undo: (UndoItem) -> Undo
    var body: some View {
        Group {
            if let u = store.undoItem { undo(u) }
            else if let s = store.sporsmal { SporsmalBanner(s: s) }
        }
        .animation(.spring(duration: 0.3), value: store.undoItem?.id)
        .animation(.spring(duration: 0.3), value: store.sporsmal?.id)
    }
}

// MARK: - Sorteringsrunden

struct SorteringView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var runde: [String] = []
    @State private var pos = 0
    @State private var historikk: [(TaskRow, SortValg)] = []
    @State private var drag: CGSize = .zero
    @State private var ajourFor = ""
    @State private var opptatt = false
    static let rundeStr = 20

    private var ferdig: Bool { !runde.isEmpty && pos >= runde.count }
    private var gjeldende: TaskRow? {
        guard pos < runde.count else { return nil }
        return store.tasks.first { $0.id == runde[pos] }
    }

    var body: some View {
        NavigationStack {
            Group {
                if runde.isEmpty {
                    ContentUnavailableView("Ingenting å sortere", systemImage: "checkmark.circle",
                                           description: Text("Nye oppgaver fra Claude dukker opp her."))
                } else if ferdig {
                    oppsummering
                } else if let t = gjeldende {
                    VStack(spacing: 16) {
                        kort(t)
                        knapper(t)
                    }
                    .padding()
                }
            }
            .navigationTitle(ferdig || runde.isEmpty ? "Sortering" : "Kort \(pos + 1) av \(runde.count)")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Ferdig") { avslutt() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button { angre() } label: { Label("Angre", systemImage: "arrow.uturn.backward") }
                        .disabled(historikk.isEmpty)
                        .keyboardShortcut("z", modifiers: .command)
                }
            }
        }
        .onAppear { nyRunde() }
        #if os(iOS)
        .presentationDragIndicator(.visible)
        #else
        .frame(width: 520, height: 520)
        #endif
    }

    private func kort(_ t: TaskRow) -> some View {
        let dx: CGFloat = drag.width
        let grader: Double = reduceMotion ? 0 : Double(dx) / 25
        return kortInnhold(t)
            .overlay(alignment: .topTrailing) { kortStempel(dx) }
            .offset(x: dx, y: drag.height * 0.2)
            .rotationEffect(.degrees(grader))
            .gesture(kortSveip(t))
            .accessibilityElement(children: .combine)
            .accessibilityAction(named: "Behold") { velg(t, .behold) }
            .accessibilityAction(named: "I morgen") { velg(t, .imorgen) }
            .accessibilityAction(named: "Stryk") { velg(t, .stryk) }
    }

    @ViewBuilder
    private func kortStempel(_ dx: CGFloat) -> some View {
        if dx > 40 { stempel("Behold", accent) } else if dx < -40 { stempel("Stryk", .red) }
    }

    private func kortSveip(_ t: TaskRow) -> some Gesture {
        DragGesture()
            .onChanged { drag = $0.translation }
            .onEnded { v in
                if v.translation.width > 110 { velg(t, .behold) }
                else if v.translation.width < -110 { velg(t, .stryk) }
                else { withAnimation(.spring(duration: 0.3)) { drag = .zero } }
            }
    }

    private func kortMeta(_ t: TaskRow) -> some View {
        HStack(spacing: 8) {
            if let k = store.kildeKort(t) { Label(k.0, systemImage: k.1) }
            if let p = t.p, let n = store.projects[p] { Label(n, systemImage: "folder") }
            Spacer()
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    private func kortInnhold(_ t: TaskRow) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            kortMeta(t)
            Text(t.t).font(.title3.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
            if let w = t.w, !w.isEmpty {
                Text(w).font(.subheadline).foregroundStyle(.secondary).lineLimit(5)
            }
            if let q = t.src?.first?.q {
                Text("«\(q)»").font(.footnote).italic().foregroundStyle(.secondary).lineLimit(3)
            }
            Spacer(minLength: 0)
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.background.secondary, in: .rect(cornerRadius: 22))
    }

    private func stempel(_ tekst: String, _ farge: Color) -> some View {
        Text(tekst).font(.headline).foregroundStyle(.white)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(farge, in: Capsule())
            .padding(14)
    }

    /// Stryk til venstre, Behold til høyre (der tommelen hviler er det trygge valget).
    private func knapper(_ t: TaskRow) -> some View {
        HStack(spacing: 10) {
            Button { velg(t, .stryk) } label: { Label("Stryk", systemImage: "xmark").frame(maxWidth: .infinity, minHeight: 36) }
                .tint(.red)
                .keyboardShortcut(.leftArrow, modifiers: [])
            Button { velg(t, .imorgen) } label: { Label("I morgen", systemImage: "arrow.turn.up.right").frame(maxWidth: .infinity, minHeight: 36) }
                .tint(.orange)
                .keyboardShortcut(.downArrow, modifiers: [])
            Button { velg(t, .behold) } label: { Label("Behold", systemImage: "checkmark").frame(maxWidth: .infinity, minHeight: 36) }
                .tint(accent)
                .keyboardShortcut(.rightArrow, modifiers: [])
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
        .labelStyle(.titleAndIcon)
    }

    private var oppsummering: some View {
        let strøket = historikk.filter { $0.1 == .stryk }.count
        let igjen = store.sorteringsListe().count
        return VStack(spacing: 14) {
            Image(systemName: "checkmark.seal.fill").font(.largeTitle).imageScale(.large).foregroundStyle(accent)
            Text("Runden er ferdig").font(.title2.bold())
            Text("\(historikk.count) sortert · \(strøket) strøket").font(.headline)
            if ajourFor != store.ajourTekst() {
                Text("\(ajourFor) → \(store.ajourTekst())").foregroundStyle(.secondary)
            }
            HStack {
                Button("Ferdig") { avslutt() }.buttonStyle(.bordered)
                if igjen > 0 {
                    Button("Ta \(min(Self.rundeStr, igjen)) til") {
                        let n = historikk.count
                        Task { await store.loggSpill(.sortering, "runde", verdi: n, data: ["stroket": strøket]) }
                        nyRunde()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(accent)
                }
            }
            .controlSize(.large)
        }
        .padding()
    }

    private func nyRunde() {
        runde = Array(store.sorteringsListe().prefix(Self.rundeStr).map(\.id))
        pos = 0
        historikk = []
        drag = .zero
        ajourFor = store.ajourTekst()
    }

    private func velg(_ t: TaskRow, _ v: SortValg) {
        guard !opptatt else { return }
        opptatt = true
        let ut: CGFloat = v == .stryk ? -600 : (v == .behold ? 600 : 0)
        withAnimation(reduceMotion ? nil : .spring(duration: 0.28)) {
            drag = CGSize(width: ut, height: v == .imorgen ? 500 : 0)
        }
        Task {
            if let prev = await store.sorter(t, v) { historikk.append((prev, v)) }
            try? await Task.sleep(for: .milliseconds(reduceMotion ? 0 : 180))
            drag = .zero
            pos += 1
            opptatt = false
        }
    }

    private func angre() {
        guard !opptatt, let siste = historikk.popLast() else { return }
        Task { await store.angreSortering(siste.0) }
        pos = max(0, pos - 1)
        drag = .zero
    }

    private func avslutt() {
        let strøket = historikk.filter { $0.1 == .stryk }.count
        let n = historikk.count
        Task { await store.sorteringFerdig(sortert: n, strøket: strøket) }
        historikk = []
        dismiss()
    }
}

// MARK: - Innstillinger: eksperimentene

struct EksperimentSections: View {
    @EnvironmentObject var store: Store
    @State private var merkeTillatt = true

    var body: some View {
        Section {
            ForEach(Eksperiment.allCases) { e in rad(e) }
        } header: {
            Text("Spill og eksperimenter")
        } footer: {
            Text("Appen spør av og til med 👍/👎 om en funksjon hjalp deg. I Auto er gull og kombo på noen dager og av andre, så vi kan se hva som får deg til å gjøre mer. «Fortsatte» er hvor ofte du tok en ny oppgave innen 10 minutter etterpå.")
        }
        #if os(iOS)
        .task {
            let s = await UNUserNotificationCenter.current().notificationSettings()
            merkeTillatt = s.badgeSetting != .disabled
        }
        #endif
    }

    private func rad(_ e: Eksperiment) -> some View {
        let st = store.spillStat(e)
        return VStack(alignment: .leading, spacing: 6) {
            Picker(selection: Binding(get: { store.modus(e) }, set: { v in
                var s = store.settings; s.spill[e.rawValue] = v; store.saveSettings(s); store.oppdaterMerke()
            })) {
                Text("Auto").tag("auto")
                Text("På").tag("pa")
                Text("Av").tag("av")
            } label: {
                Label(e.navn, systemImage: e.symbol)
            }
            Text(e.forklaring).font(.footnote).foregroundStyle(.secondary)
            #if os(iOS)
            if e == .merke && store.aktiv(.merke) && !merkeTillatt {
                Button("Merker er slått av for Gjøreliste i iPhone-varslene – slå på") {
                    if let u = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(u) }
                }
                .font(.footnote)
            }
            #endif
            Text(statTekst(e, st)).font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
            if !st.siste.isEmpty {
                HStack(spacing: 3) {
                    ForEach(Array(st.siste.enumerated()), id: \.offset) { _, v in
                        Image(systemName: v > 0 ? "hand.thumbsup.fill" : "hand.thumbsdown.fill")
                            .font(.caption2).foregroundStyle(v > 0 ? accent : .secondary)
                    }
                }
                .accessibilityLabel("Svar de siste dagene")
            }
        }
        .padding(.vertical, 2)
    }

    private func statTekst(_ e: Eksperiment, _ st: SpillStat) -> String {
        var d: [String] = []
        if e.tilfeldig && store.modus(e) == "auto" { d.append(store.aktiv(e) ? "på i dag" : "av i dag") }
        d.append("👍 \(st.opp) · 👎 \(st.ned)")
        if st.utlost > 0 { d.append("skjedd \(st.utlost) ganger") }
        if let f = st.fortsatte {
            var s = "fortsatte \(Int((f * 100).rounded())) %"
            if let v = st.vanlig { s += " (vanlig \(Int((v * 100).rounded())) %)" }
            d.append(s)
        }
        if let a = st.snittPa, let b = st.snittAv {
            d.append(String(format: "%.1f oppgaver på dager med, %.1f uten", a, b).replacingOccurrences(of: ".", with: ","))
        }
        return d.joined(separator: " · ")
    }
}

// MARK: - Prioritet: hev eller demp med ett klikk (Tor 3.12.2026, delt mellom iPhone og Mac)

/// To knapper i oppgaven: ↑ Hev og ↓ Demp. Trykk igjen på den som er valgt for å gå tilbake til normal.
struct PrioritetKnapper: View {
    @EnvironmentObject var store: Store
    let task: TaskRow

    var body: some View {
        let p = store.prioritet(task)
        HStack(spacing: 8) {
            Text("Prioritet")
            Spacer(minLength: 8)
            knapp(p == .hevet ? "Hevet" : "Hev", symbol: "arrow.up", aktiv: p == .hevet, farge: accent) {
                Task { await store.hev(task) }
            }
            .accessibilityHint(p == .hevet ? "Trykk for normal prioritet" : "Hever prioriteten")
            knapp(p == .dempet ? "Dempet" : "Demp", symbol: "arrow.down", aktiv: p == .dempet, farge: .gray) {
                Task { await store.demp(task) }
            }
            .accessibilityHint(p == .dempet ? "Trykk for normal prioritet" : "Demper prioriteten")
        }
        .sensoryFeedback(.selection, trigger: p)
    }

    @ViewBuilder
    private func knapp(_ tekst: String, symbol: String, aktiv: Bool, farge: Color, _ handling: @escaping () -> Void) -> some View {
        if aktiv {
            Button(action: handling) { Label(tekst, systemImage: symbol).frame(minHeight: 30) }
                .buttonStyle(.borderedProminent)
                .tint(farge)
        } else {
            Button(action: handling) { Label(tekst, systemImage: symbol).frame(minHeight: 30) }
                .buttonStyle(.bordered)
        }
    }
}

/// Valgene i menyer (langt trykk, høyreklikk og poengkapselen).
struct PrioritetMenyvalg: View {
    @EnvironmentObject var store: Store
    let task: TaskRow
    var body: some View {
        let p = store.prioritet(task)
        Button { Task { await store.hev(task) } } label: {
            Label(p == .hevet ? "Hevet – trykk for normal" : "Hev", systemImage: p == .hevet ? "checkmark" : "arrow.up")
        }
        Button { Task { await store.demp(task) } } label: {
            Label(p == .dempet ? "Dempet – trykk for normal" : "Demp", systemImage: p == .dempet ? "checkmark" : "arrow.down")
        }
    }
}
