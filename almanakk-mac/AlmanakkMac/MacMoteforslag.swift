import SwiftUI

private let nb = Locale(identifier: "nb_NO")

private func dagTekst(_ d: Date) -> String {
    d.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).locale(nb)).capitalizedFirst
}
private func klTekst(_ a: Date, _ b: Date) -> String {
    MacRegler.tid.string(from: a) + "–" + MacRegler.tid.string(from: b)
}

/// Møteforslagene i sidemenyen
struct MacForslagSeksjon: View {
    @ObservedObject var store = MoteforslagStore.shared
    @ObservedObject var synk = AlmanakkSynk.shared
    @ObservedObject var ui = MacUI.shared

    var body: some View {
        Section("Møteforslag") {
            Button { ui.nyttForslag = true } label: {
                Label("Nytt møteforslag …", systemImage: "calendar.badge.plus")
            }
            .buttonStyle(.plain)
            .disabled(synk.innloggetSom == nil)
            ForEach(store.forslag.filter { $0.åpen || $0.oppdatert > Date().addingTimeInterval(-14 * 86400) }) { f in
                Button {
                    ui.valgtForslag = f.id
                    ui.søk = ""
                } label: {
                    HStack {
                        Image(systemName: f.åpen ? "checklist" : f.avgjort ? "checkmark.circle" : "xmark.circle")
                            .foregroundStyle(f.åpen ? Theme.accent : .secondary)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(f.tittel).lineLimit(1)
                            Text(f.statusTekst).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        if ui.valgtForslag == f.id { Image(systemName: "chevron.right").foregroundStyle(.secondary) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// Oversikten over ett møteforslag: alle svar, og knappen for å velge tid
struct MacForslagDetalj: View {
    let forslag: Moteforslag
    @EnvironmentObject var calendar: CalendarStore
    @ObservedObject var store = MoteforslagStore.shared
    @ObservedObject var ui = MacUI.shared
    @Environment(\.openURL) private var openURL
    @State private var velger: Moteforslag.Tid?
    @State private var bekreftAvlys = false
    @State private var bekreftSlett = false
    @State private var jobber = false
    @State private var feil: String?
    @State private var kopiert = false

    var body: some View {
        let tider = forslag.sorterteTider
        let beste = forslag.beste
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // Topp
                VStack(alignment: .leading, spacing: 4) {
                    Text(forslag.statusTekst.uppercased()).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Text(forslag.tittel).font(.largeTitle.bold())
                    HStack(spacing: 6) {
                        Text("\(forslag.varighetMin) min")
                        if let sted = forslag.sted, !sted.isEmpty { Text("·"); Text(sted) }
                        if let frist = forslag.frist { Text("·"); Text("Svarfrist " + dagTekst(frist)) }
                    }
                    .foregroundStyle(.secondary)
                    if let b = forslag.beskrivelse, !b.isEmpty { Text(b).padding(.top, 4).textSelection(.enabled) }
                }

                // Lenken
                if forslag.åpen {
                    GroupBox {
                        HStack {
                            Text(forslag.lenke.absoluteString)
                                .font(.callout.monospaced())
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .textSelection(.enabled)
                            Spacer()
                            Button(kopiert ? "Kopiert" : "Kopier lenke") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(forslag.lenke.absoluteString, forType: .string)
                                kopiert = true
                            }
                            Button("E-post …") { openURL(MacForslagEpost.mailto(forslag)) }
                                .help("Åpner et utkast i e-postprogrammet ditt – du sender selv")
                            ShareLink(item: forslag.lenke) { Image(systemName: "square.and.arrow.up") }
                            Button { openURL(forslag.lenke) } label: { Image(systemName: "safari") }
                                .help("Åpne svarsiden")
                        }
                    } label: {
                        Text("Send lenken til dem som skal svare. De trenger ingen innlogging.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }

                if let v = forslag.valgt {
                    GroupBox {
                        HStack {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).font(.title2)
                            VStack(alignment: .leading) {
                                Text("Møtet er satt opp").font(.headline)
                                Text(dagTekst(v.start) + " kl. " + klTekst(v.start, v.slutt))
                            }
                            Spacer()
                            Button("Vis i kalenderen") {
                                ui.valgtForslag = nil
                                ui.dato = CalendarMath.cal.startOfDay(for: v.start)
                                if let h = forslag.hendelse, let e = calendar.events(on: v.start).first(where: { $0.eventID == h }) { ui.velg(e) }
                            }
                        }
                    }
                }

                // Svarene, som i Doodle
                ScrollView(.horizontal) {
                    Grid(alignment: .center, horizontalSpacing: 0, verticalSpacing: 0) {
                        GridRow {
                            Text("").frame(width: 170)
                            ForEach(tider) { t in
                                VStack(spacing: 2) {
                                    Text(dagTekst(t.start)).font(.caption.weight(.semibold))
                                    Text(klTekst(t.start, t.slutt)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                }
                                .frame(width: 104).padding(.vertical, 8)
                                .background(t.id == beste?.id ? Color.green.opacity(0.12) : Color.clear)
                            }
                        }
                        Divider().gridCellUnsizedAxes(.horizontal)
                        ForEach(forslag.svar.sorted { $0.oppdatert < $1.oppdatert }) { s in
                            GridRow {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(s.navn).lineLimit(1)
                                    if let e = s.epost { Text(e).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
                                    if let k = s.kommentar { Text("«\(k)»").font(.caption2).foregroundStyle(.secondary).lineLimit(2) }
                                }
                                .frame(width: 170, alignment: .leading).padding(.vertical, 6)
                                ForEach(tider) { t in
                                    celle(forslag.svar(s, på: t))
                                        .frame(width: 104, height: 30)
                                        .background(t.id == beste?.id ? Color.green.opacity(0.06) : Color.clear)
                                }
                            }
                            Divider().gridCellUnsizedAxes(.horizontal)
                        }
                        GridRow {
                            Text(forslag.svar.isEmpty ? "Ingen har svart ennå" : "Sum").fontWeight(.semibold)
                                .frame(width: 170, alignment: .leading)
                            ForEach(tider) { t in
                                let c = forslag.telling(t)
                                VStack(spacing: 4) {
                                    Text("\(c.ja) ja" + (c.kanskje > 0 ? ", \(c.kanskje) kanskje" : "")).font(.caption.weight(.semibold))
                                    if forslag.åpen {
                                        Button("Velg") { velger = t }
                                            .buttonStyle(.borderedProminent)
                                            .controlSize(.small)
                                            .tint(t.id == beste?.id ? .green : Theme.accent)
                                    } else if forslag.valgtTid == t.id {
                                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                                    }
                                }
                                .frame(width: 104).padding(.vertical, 8)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))

                if !forslag.inviterte.isEmpty {
                    let svart = Set(forslag.svar.compactMap { $0.epost?.lowercased() })
                    let mangler = forslag.inviterte.filter { !svart.contains($0.epost.lowercased()) }
                    if !mangler.isEmpty && forslag.åpen {
                        Text("Har ikke svart: " + mangler.map { $0.navn ?? $0.epost }.joined(separator: ", "))
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }

                if let feil { Text(feil).foregroundStyle(.red) }

                HStack {
                    Button { Task { await store.hent() } } label: { Label("Oppdater", systemImage: "arrow.clockwise") }
                    Spacer()
                    if forslag.åpen { Button("Avlys …") { bekreftAvlys = true } }
                    Button("Slett …", role: .destructive) { bekreftSlett = true }
                }
                .disabled(jobber)
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .overlay { if jobber { ProgressView().controlSize(.large) } }
        .navigationTitle(forslag.tittel)
        .task(id: forslag.id) {
            // Henter nye svar hvert minutt mens forslaget er åpent her
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                await store.hent()
            }
        }
        .confirmationDialog(velger.map { "Sette opp møtet " + dagTekst($0.start) + " kl. " + klTekst($0.start, $0.slutt) + "?" } ?? "",
                            isPresented: Binding(get: { velger != nil }, set: { if !$0 { velger = nil } }),
                            titleVisibility: .visible, presenting: velger) { t in
            let antall = gjester(t)
            if antall > 0 {
                Button("Lag møtet og send invitasjon til \(antall)") { avgjør(t, send: true) }
            }
            Button(antall > 0 ? "Lag møtet uten å sende" : "Lag møtet") { avgjør(t, send: false) }
            Button("Avbryt", role: .cancel) {}
        } message: { _ in
            Text("Møtet legges i kalenderen, «Holdt av»-tidene fjernes, og svarsiden viser tiden med «Legg til i kalender».")
        }
        .confirmationDialog("Avlyse «\(forslag.tittel)»?", isPresented: $bekreftAvlys, titleVisibility: .visible) {
            Button("Avlys", role: .destructive) { kjør { try await store.avlys(forslag, calendar: calendar) } }
        } message: { Text("«Holdt av»-tidene fjernes, og svarsiden sier at forslaget er avlyst.") }
        .confirmationDialog("Slette «\(forslag.tittel)»?", isPresented: $bekreftSlett, titleVisibility: .visible) {
            Button("Slett", role: .destructive) {
                kjør { try await store.slett(forslag, calendar: calendar); ui.valgtForslag = nil }
            }
        } message: { Text("Svarene slettes og lenken slutter å virke.") }
    }

    @ViewBuilder
    private func celle(_ svar: String?) -> some View {
        switch svar {
        case "ja": Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case "kanskje": Image(systemName: "questionmark.circle.fill").foregroundStyle(.orange)
        case "nei": Image(systemName: "xmark.circle").foregroundStyle(.red.opacity(0.7))
        default: Text("–").foregroundStyle(.tertiary)
        }
    }

    private func gjester(_ t: Moteforslag.Tid) -> Int {
        let mine = Set(calendar.googleAccounts.map { $0.email.lowercased() })
        var sett = Set(forslag.inviterte.map { $0.epost.lowercased() })
        for s in forslag.svar where forslag.svar(s, på: t) != "nei" { if let e = s.epost?.lowercased(), !e.isEmpty { sett.insert(e) } }
        return sett.subtracting(mine).count
    }

    private func avgjør(_ t: Moteforslag.Tid, send: Bool) {
        kjør {
            if let id = try await store.avgjør(forslag, tid: t, calendar: calendar, send: send), let e = calendar.event(id) {
                ui.valgtForslag = nil
                ui.dato = CalendarMath.cal.startOfDay(for: e.start)
                ui.velg(e)
            }
        }
    }

    private func kjør(_ jobb: @escaping () async throws -> Void) {
        Task {
            jobber = true
            defer { jobber = false }
            do { try await jobb(); feil = nil } catch { feil = ErrorText.describe(error) }
        }
    }
}

enum MacForslagEpost {
    /// Utkast i e-postprogrammet (Tor sender selv)
    static func mailto(_ f: Moteforslag) -> URL {
        var c = URLComponents()
        c.scheme = "mailto"
        c.path = f.inviterte.map(\.epost).joined(separator: ",")
        let tekst = "Hei!\n\nJeg prøver å finne en tid for «\(f.tittel)». Kryss av for tidene som passer deg her:\n\(f.lenke.absoluteString)\n\nDet tar under ett minutt og krever ingen innlogging.\n\nHilsen Tor"
        c.queryItems = [URLQueryItem(name: "subject", value: "Når passer det? " + f.tittel),
                        URLQueryItem(name: "body", value: tekst)]
        return c.url ?? f.lenke
    }
}

/// Nytt møteforslag: tittel, varighet, deltakere og tider (med forslag til ledige tider)
/// Nytt møteforslag i tre steg, som i Doodle (Tor 3.12.2026):
/// 1 Hva – tittel, sted og varighet. 2 Når – klikk tider inn i en ukekalender der du ser det du allerede har.
/// 3 Hvem – deltakere, kalender og frist.
struct MacNyttForslag: View {
    @EnvironmentObject var calendar: CalendarStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @ObservedObject var ui = MacUI.shared
    @State private var ny = NyttMoteforslag()
    @State private var steg = 0
    @State private var uke = CalendarMath.monday(of: CalendarMath.add(.day, 1, to: Date()))
    @State private var nyGjest = ""
    @State private var fraKl = 8
    @State private var tilKl = 17
    @State private var helg = false
    @State private var harFrist = false
    @State private var frist = CalendarMath.add(.day, 3, to: Date())
    @State private var lagrer = false
    @State private var feil: String?
    @State private var laget: Moteforslag?
    @FocusState private var tittelFokus: Bool

    /// Farger for stegene og tidene – litt liv i arket
    static let stegFarger: [Color] = [.indigo, .pink, .orange]
    static let tidFarger: [Color] = [.indigo, .pink, .orange, .teal, .purple, .green, .blue]

    var body: some View {
        if let laget {
            ferdig(laget)
        } else {
            VStack(spacing: 0) {
                stegLinje
                    .padding(.horizontal, 28)
                    .padding(.top, 22)
                    .padding(.bottom, 14)
                Divider()
                Group {
                    switch steg {
                    case 0: hva
                    case 1: når
                    default: hvem
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                        removal: .move(edge: .leading).combined(with: .opacity)))
                Divider()
                bunn
            }
            .frame(width: 820, height: 680)
            .onAppear {
                tittelFokus = true
                if ny.kalenderKey.isEmpty { ny.kalenderKey = calendar.defaultCalendar?.id ?? "" }
            }
            .task(id: uke) { await calendar.ensureLoaded(around: uke) }
        }
    }

    // MARK: Steglinja øverst

    private var stegLinje: some View {
        let navn = [("Hva", "text.bubble.fill"), ("Når", "calendar.badge.clock"), ("Hvem", "person.2.fill")]
        return HStack(spacing: 10) {
            ForEach(0..<3, id: \.self) { i in
                let farge = Self.stegFarger[i]
                let aktiv = i == steg
                let ferdig = i < steg
                Button {
                    if i <= steg || kanGåVidere(til: i) { withAnimation(.snappy) { steg = i } }
                } label: {
                    HStack(spacing: 8) {
                        ZStack {
                            Circle().fill(aktiv || ferdig ? farge : farge.opacity(0.15))
                            Image(systemName: ferdig ? "checkmark" : navn[i].1)
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(aktiv || ferdig ? Color.white : farge)
                        }
                        .frame(width: 30, height: 30)
                        VStack(alignment: .leading, spacing: 0) {
                            Text("Steg \(i + 1)").font(.caption2).foregroundStyle(.secondary)
                            Text(navn[i].0).font(.headline).foregroundStyle(aktiv ? farge : .primary)
                        }
                    }
                    .padding(.vertical, 6)
                    .padding(.horizontal, 10)
                    .background(aktiv ? farge.opacity(0.12) : Color.clear, in: Capsule())
                }
                .buttonStyle(.plain)
                if i < 2 {
                    Capsule().fill(i < steg ? farge : Color.secondary.opacity(0.2)).frame(height: 3)
                }
            }
        }
    }

    // MARK: Steg 1 – Hva

    private var hva: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                TextField("Hva skal dere møtes om?", text: $ny.tittel)
                    .textFieldStyle(.plain)
                    .font(.system(size: 30, weight: .bold))
                    .focused($tittelFokus)
                    .onSubmit { if kanGåVidere(til: 1) { withAnimation(.snappy) { steg = 1 } } }

                VStack(spacing: 0) {
                    ikonRad("mappin.and.ellipse", .orange) {
                        TextField("Sted eller videolenke", text: $ny.sted).textFieldStyle(.plain)
                    }
                    Divider().padding(.leading, 48)
                    ikonRad("text.alignleft", .teal) {
                        TextField("Beskrivelse – vises på svarsiden", text: $ny.beskrivelse, axis: .vertical)
                            .textFieldStyle(.plain)
                            .lineLimit(2...5)
                    }
                }
                .padding(.vertical, 4)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))

                VStack(alignment: .leading, spacing: 10) {
                    Label("Hvor lenge?", systemImage: "timer").font(.headline).foregroundStyle(.pink)
                    HStack(spacing: 8) {
                        ForEach([15, 30, 45, 60, 90, 120, 180], id: \.self) { m in
                            let valgt = ny.varighetMin == m
                            Button {
                                withAnimation(.snappy) { ny.varighetMin = m }
                                ny.tider = ny.tider.map { DateInterval(start: $0.start, duration: TimeInterval(m * 60)) }
                            } label: {
                                Text(Self.varighet(m))
                                    .font(.callout.weight(.semibold))
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 8)
                                    .foregroundStyle(valgt ? Color.white : Color.primary)
                                    .background(valgt ? Color.pink : Color.pink.opacity(0.1), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                tips("Neste steg: klikk inn tidene du kan i en ukekalender. Mottakerne svarer «ja», «kanskje» eller «nei» på hver tid – fra Google, Outlook eller hva som helst, uten å logge inn.",
                     "lightbulb.fill", .yellow)
            }
            .padding(28)
        }
    }

    // MARK: Steg 2 – Når

    private var dager: [Date] {
        (0..<(helg ? 7 : 5)).map { CalendarMath.add(.day, $0, to: uke) }
    }

    private var når: some View {
        HStack(spacing: 0) {
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    Button { withAnimation(.snappy) { uke = CalendarMath.add(.day, -7, to: uke) } } label: {
                        Image(systemName: "chevron.left").font(.headline).frame(width: 30, height: 30)
                    }
                    .buttonStyle(.bordered).buttonBorderShape(.circle)
                    .accessibilityLabel("Forrige uke")
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Uke \(CalendarMath.weekNumber(uke))").font(.headline)
                        Text(ukeTekst).font(.caption).foregroundStyle(.secondary)
                    }
                    Button { withAnimation(.snappy) { uke = CalendarMath.add(.day, 7, to: uke) } } label: {
                        Image(systemName: "chevron.right").font(.headline).frame(width: 30, height: 30)
                    }
                    .buttonStyle(.bordered).buttonBorderShape(.circle)
                    .accessibilityLabel("Neste uke")
                    Spacer()
                    Toggle("Helg", isOn: $helg).toggleStyle(.switch).controlSize(.small)
                    Button {
                        let fra = max(Date(), CalendarMath.add(.day, -1, to: uke))
                        let forslag = MoteforslagStore.ledigeTider(varighetMin: ny.varighetMin, fra: fra, dager: 7,
                                                                    fraKl: fraKl, tilKl: tilKl, hverdager: !helg, antall: 6, calendar: calendar)
                        withAnimation(.snappy) {
                            for f in forslag where !ny.tider.contains(f) { ny.tider.append(f) }
                            ny.tider.sort { $0.start < $1.start }
                        }
                    } label: {
                        Label("Finn ledige tider", systemImage: "sparkles")
                            .font(.callout.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.purple)
                }
                ukeRutenett
                HStack(spacing: 14) {
                    Label("Klikk i et ledig felt for å legge til en tid, klikk på en tid for å fjerne den", systemImage: "hand.tap.fill")
                    Spacer()
                    Stepper("Fra kl. \(fraKl)", value: $fraKl, in: 6...(tilKl - 2)).fixedSize()
                    Stepper("til \(tilKl)", value: $tilKl, in: (fraKl + 2)...23).fixedSize()
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .padding(18)

            Divider()
            valgteTider
                .frame(width: 210)
        }
    }

    private var ukeTekst: String {
        let slutt = CalendarMath.add(.day, helg ? 6 : 4, to: uke)
        return dagTekst(uke) + " – " + dagTekst(slutt)
    }

    private var ukeRutenett: some View {
        let timer = tilKl - fraKl
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                Color.clear.frame(width: 38)
                ForEach(dager, id: \.self) { d in
                    let iDag = CalendarMath.cal.isDateInToday(d)
                    VStack(spacing: 0) {
                        Text(d.formatted(.dateTime.weekday(.abbreviated).locale(nb)).capitalizedFirst)
                            .font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                        Text("\(CalendarMath.day(d))")
                            .font(.title3.weight(.bold))
                            .foregroundStyle(iDag ? Color.white : .primary)
                            .frame(width: 30, height: 30)
                            .background { if iDag { Circle().fill(Color.red) } }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(.bottom, 6)
            GeometryReader { geo in
                let timeHøyde = geo.size.height / CGFloat(max(timer, 1))
                HStack(spacing: 0) {
                    VStack(spacing: 0) {
                        ForEach(fraKl..<tilKl, id: \.self) { h in
                            Text(String(format: "%02d", h))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.tertiary)
                                .frame(width: 38, height: timeHøyde, alignment: .topTrailing)
                                .padding(.trailing, 6)
                                .offset(y: -6)
                        }
                    }
                    .frame(width: 38)
                    ForEach(Array(dager.enumerated()), id: \.element) { i, d in
                        dagKolonne(d, indeks: i, timeHøyde: timeHøyde)
                    }
                }
            }
            .background(Color(nsColor: .textBackgroundColor).opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
            .clipShape(RoundedRectangle(cornerRadius: 10))
        }
    }

    private func y(_ t: Date, _ dag: Date, _ timeHøyde: CGFloat) -> CGFloat {
        let start = CalendarMath.cal.date(bySettingHour: fraKl, minute: 0, second: 0, of: dag) ?? dag
        return CGFloat(t.timeIntervalSince(start) / 3600) * timeHøyde
    }

    private func dagKolonne(_ dag: Date, indeks: Int, timeHøyde: CGFloat) -> some View {
        let total = CGFloat(tilKl - fraKl) * timeHøyde
        let opptatt = calendar.events(on: dag).filter { !$0.allDay }
        let mine = ny.tider.filter { CalendarMath.cal.isDate($0.start, inSameDayAs: dag) }
        let farge = Self.tidFarger[indeks % Self.tidFarger.count]
        let fortid = dag < CalendarMath.cal.startOfDay(for: Date())
        return ZStack(alignment: .topLeading) {
            // Timelinjer
            VStack(spacing: 0) {
                ForEach(fraKl..<tilKl, id: \.self) { _ in
                    Rectangle().fill(Color.clear).frame(height: timeHøyde)
                        .overlay(alignment: .top) { Rectangle().fill(Color.secondary.opacity(0.15)).frame(height: 0.5) }
                }
            }
            .contentShape(Rectangle())
            .onTapGesture(coordinateSpace: .local) { p in
                guard !fortid else { return }
                // Avrund til nærmeste halvtime
                let halvtimer = Int((p.y / timeHøyde * 2).rounded(.down))
                guard let start = CalendarMath.cal.date(bySettingHour: fraKl, minute: 0, second: 0, of: dag)?
                        .addingTimeInterval(TimeInterval(halvtimer) * 1800) else { return }
                let t = DateInterval(start: start, duration: TimeInterval(ny.varighetMin * 60))
                withAnimation(.snappy) {
                    if !ny.tider.contains(where: { $0.start == t.start }) { ny.tider.append(t); ny.tider.sort { $0.start < $1.start } }
                }
            }
            // Det du allerede har i kalenderen
            ForEach(opptatt) { e in
                let topp = max(0, y(e.start, dag, timeHøyde))
                let bunn = min(total, y(e.end, dag, timeHøyde))
                if bunn > topp {
                    let c = calendar.calendar(e.calendarKey)?.color ?? .gray
                    HStack(spacing: 4) {
                        Rectangle().fill(c).frame(width: 3)
                        Text(e.title).font(.caption2).lineLimit(1).foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                    }
                    .frame(height: bunn - topp, alignment: .top)
                    .background(c.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                    .padding(.horizontal, 2)
                    .offset(y: topp)
                    .allowsHitTesting(false)
                }
            }
            // Tidene du foreslår
            ForEach(mine, id: \.self) { t in
                let topp = max(0, y(t.start, dag, timeHøyde))
                let bunn = min(total, y(t.end, dag, timeHøyde))
                if bunn > topp {
                    Button {
                        withAnimation(.snappy) { ny.tider.removeAll { $0 == t } }
                    } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(klTekst(t.start, t.end)).font(.caption.weight(.bold)).monospacedDigit()
                            if bunn - topp > 34 { Text("Klikk for å fjerne").font(.caption2).opacity(0.8) }
                        }
                        .foregroundStyle(.white)
                        .padding(5)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .background(farge, in: RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                    .frame(height: bunn - topp)
                    .padding(.horizontal, 3)
                    .offset(y: topp)
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
                    .help("Fjern " + klTekst(t.start, t.end))
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(fortid ? Color.secondary.opacity(0.06) : Color.clear)
        .overlay(alignment: .leading) { Rectangle().fill(Color.secondary.opacity(0.15)).frame(width: 0.5) }
        .clipped()
    }

    private var valgteTider: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Forslag").font(.headline)
                Spacer()
                Text("\(ny.tider.count)")
                    .font(.callout.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(minWidth: 26, minHeight: 26)
                    .background(ny.tider.isEmpty ? Color.secondary : Color.pink, in: Circle())
                    .contentTransition(.numericText())
            }
            if ny.tider.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "calendar.badge.plus")
                        .font(.system(size: 36))
                        .foregroundStyle(.pink.gradient)
                    Text("Klikk i kalenderen, eller la Almanakk finne ledige tider for deg.")
                        .font(.callout)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(ny.tider, id: \.self) { t in
                            let i = (CalendarMath.cal.component(.weekday, from: t.start) + 5) % 7
                            let farge = Self.tidFarger[i % Self.tidFarger.count]
                            HStack(spacing: 8) {
                                RoundedRectangle(cornerRadius: 2).fill(farge).frame(width: 4, height: 30)
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(dagTekst(t.start)).font(.callout.weight(.semibold))
                                    Text(klTekst(t.start, t.end)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button { withAnimation(.snappy) { ny.tider.removeAll { $0 == t } } } label: {
                                    Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Fjern")
                            }
                            .padding(8)
                            .background(farge.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                            .onTapGesture { withAnimation(.snappy) { uke = CalendarMath.monday(of: t.start) } }
                        }
                    }
                }
            }
        }
        .padding(16)
    }

    // MARK: Steg 3 – Hvem

    private var hvem: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 12) {
                    Label("Hvem skal svare?", systemImage: "person.2.fill").font(.title3.bold()).foregroundStyle(.orange)
                    Text("Legg til e-postadresser, eller hopp over – alle med lenken kan svare.")
                        .font(.callout).foregroundStyle(.secondary)
                    if !ny.inviterte.isEmpty {
                        FlytLayout(spacing: 8) {
                            ForEach(ny.inviterte) { a in
                                HStack(spacing: 6) {
                                    Avatar(name: a.displayName, key: a.email, size: 24)
                                    Text(a.displayName).font(.callout.weight(.medium))
                                    Button { withAnimation(.snappy) { ny.inviterte.removeAll { $0.id == a.id } } } label: {
                                        Image(systemName: "xmark").font(.caption2.weight(.bold))
                                    }
                                    .buttonStyle(.plain)
                                    .foregroundStyle(.secondary)
                                    .accessibilityLabel("Fjern \(a.displayName)")
                                }
                                .padding(.leading, 4).padding(.trailing, 10).padding(.vertical, 4)
                                .background(Theme.avatarColor(for: a.email).opacity(0.15), in: Capsule())
                            }
                        }
                    }
                    HStack(spacing: 8) {
                        Image(systemName: "at").foregroundStyle(.orange)
                        TextField("Navn eller e-post", text: $nyGjest)
                            .textFieldStyle(.plain)
                            .onSubmit { leggTilGjest(forslag.first?.address ?? nyGjest, navn: forslag.first?.name) }
                    }
                    .padding(10)
                    .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
                    ForEach(forslag, id: \.self) { p in
                        Button { leggTilGjest(p.address, navn: p.name) } label: {
                            HStack(spacing: 8) {
                                Avatar(name: p.name.isEmpty ? p.address : p.name, key: p.address, size: 24)
                                Text(p.name.isEmpty ? p.address : p.name).font(.callout)
                                if !p.name.isEmpty { Text(p.address).font(.caption).foregroundStyle(.secondary) }
                                Spacer()
                                Image(systemName: "plus.circle.fill").foregroundStyle(.orange)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .padding(.horizontal, 10)
                    }
                }

                VStack(spacing: 0) {
                    ikonRad("calendar", .blue) {
                        Picker("Kalender", selection: $ny.kalenderKey) {
                            ForEach(calendar.writableCalendars) { c in Text(c.name).tag(c.id) }
                        }
                    }
                    Divider().padding(.leading, 48)
                    ikonRad("lock.fill", .purple) {
                        Toggle(isOn: $ny.holdAv) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Hold av tidene")
                                Text("«Holdt av: …» i kalenderen til du har valgt tid").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .toggleStyle(.switch)
                    }
                    Divider().padding(.leading, 48)
                    ikonRad("hourglass", .red) {
                        HStack {
                            Toggle("Svarfrist", isOn: $harFrist.animation(.snappy)).toggleStyle(.switch)
                            if harFrist {
                                DatePicker("", selection: $frist, displayedComponents: [.date, .hourAndMinute])
                                    .labelsHidden()
                                    .environment(\.locale, nb)
                            }
                        }
                    }
                }
                .padding(.vertical, 4)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))

                oppsummering

                if let feil { Label(feil, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red) }
            }
            .padding(28)
        }
    }

    private var oppsummering: some View {
        HStack(spacing: 14) {
            Image(systemName: "paperplane.fill")
                .font(.title2)
                .foregroundStyle(.white)
                .frame(width: 48, height: 48)
                .background(Color.indigo.gradient, in: RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 2) {
                Text(ny.tittel.isEmpty ? "Uten tittel" : ny.tittel).font(.headline)
                Text("\(ny.tider.count) \(ny.tider.count == 1 ? "tid" : "tider") · \(Self.varighet(ny.varighetMin))"
                     + (ny.inviterte.isEmpty ? " · alle med lenken" : " · \(ny.inviterte.count) inviterte"))
                    .font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(14)
        .background(Color.indigo.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
    }

    // MARK: Bunnen

    private var bunn: some View {
        HStack {
            Button("Avbryt") { dismiss() }
                .keyboardShortcut(.cancelAction)
            Spacer()
            if steg > 0 {
                Button { withAnimation(.snappy) { steg -= 1 } } label: { Label("Tilbake", systemImage: "chevron.left") }
            }
            if steg < 2 {
                Button { withAnimation(.snappy) { steg += 1 } } label: {
                    Label(steg == 0 ? "Velg tider" : "Hvem skal svare", systemImage: "chevron.right")
                        .labelStyle(TittelFørstStil())
                }
                .buttonStyle(.borderedProminent)
                .tint(Self.stegFarger[steg + 1])
                .keyboardShortcut(.defaultAction)
                .disabled(!kanGåVidere(til: steg + 1))
            } else if lagrer {
                ProgressView().controlSize(.small).padding(.horizontal, 20)
            } else {
                Button { Task { await lag() } } label: { Label("Lag forslag", systemImage: "paperplane.fill") }
                    .buttonStyle(.borderedProminent)
                    .tint(.indigo)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!kanGåVidere(til: 3))
            }
        }
        .controlSize(.large)
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private func kanGåVidere(til mål: Int) -> Bool {
        let harTittel = !ny.tittel.trimmingCharacters(in: .whitespaces).isEmpty
        switch mål {
        case 0: return true
        case 1: return harTittel
        case 2: return harTittel && !ny.tider.isEmpty
        default: return harTittel && !ny.tider.isEmpty && !ny.kalenderKey.isEmpty
        }
    }

    // MARK: Små byggeklosser

    private func ikonRad<C: View>(_ symbol: String, _ farge: Color, @ViewBuilder _ innhold: () -> C) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 26, height: 26)
                .background(farge.gradient, in: RoundedRectangle(cornerRadius: 7))
            innhold()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    private func tips(_ tekst: String, _ symbol: String, _ farge: Color) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol).foregroundStyle(farge).font(.title3)
            Text(tekst).font(.callout).foregroundStyle(.secondary)
        }
        .padding(14)
        .background(farge.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
    }

    static func varighet(_ m: Int) -> String {
        m < 60 ? "\(m) min" : m % 60 == 0 ? "\(m / 60) t" : "\(m / 60),5 t"
    }

    private func ferdig(_ f: Moteforslag) -> some View {
        VStack(spacing: 18) {
            ZStack {
                Circle().fill(Color.green.gradient).frame(width: 84, height: 84)
                Image(systemName: "checkmark").font(.system(size: 40, weight: .bold)).foregroundStyle(.white)
            }
            .symbolEffect(.bounce, value: f.id)
            Text("Forslaget er klart!").font(.largeTitle.bold())
            Text("Send lenken til dem som skal svare. Du følger svarene under Møteforslag i sidemenyen.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            HStack {
                Image(systemName: "link").foregroundStyle(.indigo)
                Text(f.lenke.absoluteString).font(.callout.monospaced()).textSelection(.enabled).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("Kopier") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(f.lenke.absoluteString, forType: .string)
                }
                .buttonStyle(.borderedProminent).tint(.indigo)
            }
            .padding(12)
            .background(Color.indigo.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
            HStack(spacing: 10) {
                Button { openURL(MacForslagEpost.mailto(f)) } label: { Label("Lag e-post", systemImage: "envelope.fill") }
                    .tint(.orange)
                ShareLink(item: f.lenke) { Label("Del", systemImage: "square.and.arrow.up") }
                Spacer()
                Button("Ferdig") {
                    ui.valgtForslag = f.id
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
            .controlSize(.large)
        }
        .padding(32)
        .frame(width: 560)
    }

    private var forslag: [CalendarStore.Person] {
        let t = nyGjest.trimmingCharacters(in: .whitespaces).lowercased()
        guard t.count >= 2 else { return [] }
        let tatt = Set(ny.inviterte.map { $0.email.lowercased() })
        return Array(calendar.knownPeople.filter {
            !tatt.contains($0.address.lowercased()) && ($0.address.lowercased().contains(t) || $0.name.lowercased().contains(t))
        }.prefix(4))
    }

    private func leggTilGjest(_ tekst: String, navn: String?) {
        let e = tekst.trimmingCharacters(in: CharacterSet(charactersIn: " <>,;"))
        guard e.contains("@"), !ny.inviterte.contains(where: { $0.email.lowercased() == e.lowercased() }) else { return }
        ny.inviterte.append(Attendee(email: e, name: (navn?.isEmpty == false) ? navn : nil))
        nyGjest = ""
    }

    private func lag() async {
        lagrer = true
        defer { lagrer = false }
        var n = ny
        n.frist = harFrist ? frist : nil
        do {
            laget = try await MoteforslagStore.shared.opprett(n, calendar: calendar)
        } catch {
            feil = ErrorText.describe(error)
        }
    }
}


/// «Neste ›» – tittelen før symbolet
private struct TittelFørstStil: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) { configuration.title; configuration.icon }
    }
}

/// Legger brikker i rader som brytes, som deltakerne i Mail
private struct FlytLayout: Layout {
    var spacing: CGFloat = 8
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let bredde = proposal.width ?? 600
        var x: CGFloat = 0, y: CGFloat = 0, rad: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x + s.width > bredde, x > 0 { x = 0; y += rad + spacing; rad = 0 }
            x += s.width + spacing
            rad = max(rad, s.height)
        }
        return CGSize(width: bredde, height: y + rad)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rad: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x + s.width > bounds.maxX, x > bounds.minX { x = bounds.minX; y += rad + spacing; rad = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing
            rad = max(rad, s.height)
        }
    }
}
