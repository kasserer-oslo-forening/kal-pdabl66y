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
struct MacNyttForslag: View {
    @EnvironmentObject var calendar: CalendarStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @ObservedObject var ui = MacUI.shared
    @State private var ny = NyttMoteforslag()
    @State private var nyTid = CalendarMath.cal.date(bySettingHour: 10, minute: 0, second: 0, of: CalendarMath.add(.day, 1, to: Date())) ?? Date()
    @State private var nyGjest = ""
    @State private var fraKl = 8
    @State private var tilKl = 16
    @State private var bareHverdager = true
    @State private var harFrist = false
    @State private var frist = CalendarMath.add(.day, 3, to: Date())
    @State private var lagrer = false
    @State private var feil: String?
    @State private var laget: Moteforslag?
    @FocusState private var tittelFokus: Bool

    var body: some View {
        if let laget {
            ferdig(laget)
        } else {
            skjema
        }
    }

    private var skjema: some View {
        Form {
            Section {
                TextField("Tittel", text: $ny.tittel).font(.title3).focused($tittelFokus)
                TextField("Sted eller videolenke", text: $ny.sted)
                Picker("Varighet", selection: $ny.varighetMin) {
                    ForEach([15, 30, 45, 60, 90, 120, 180, 240], id: \.self) { m in
                        Text(m < 60 ? "\(m) min" : m % 60 == 0 ? "\(m / 60) t" : "\(m / 60) t \(m % 60) min").tag(m)
                    }
                }
                .onChange(of: ny.varighetMin) { _, m in
                    ny.tider = ny.tider.map { DateInterval(start: $0.start, duration: TimeInterval(m * 60)) }
                }
                TextField("Beskrivelse (vises på svarsiden)", text: $ny.beskrivelse, axis: .vertical).lineLimit(2...5)
            }

            Section {
                ForEach(ny.tider, id: \.self) { t in
                    HStack {
                        Text(dagTekst(t.start)).frame(width: 130, alignment: .leading)
                        Text(klTekst(t.start, t.end)).monospacedDigit()
                        Spacer()
                        Button { ny.tider.removeAll { $0 == t } } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless)
                    }
                }
                HStack {
                    DatePicker("Tid", selection: $nyTid, displayedComponents: [.date, .hourAndMinute])
                        .labelsHidden()
                        .environment(\.locale, nb)
                    Button("Legg til") {
                        let t = DateInterval(start: nyTid, duration: TimeInterval(ny.varighetMin * 60))
                        if !ny.tider.contains(t) { ny.tider.append(t); ny.tider.sort { $0.start < $1.start } }
                        nyTid = nyTid.addingTimeInterval(86400)
                    }
                    Spacer()
                }
                HStack {
                    Button {
                        let forslag = MoteforslagStore.ledigeTider(varighetMin: ny.varighetMin, fraKl: fraKl, tilKl: tilKl,
                                                                    hverdager: bareHverdager, antall: 6, calendar: calendar)
                        for f in forslag where !ny.tider.contains(f) { ny.tider.append(f) }
                        ny.tider.sort { $0.start < $1.start }
                    } label: { Label("Foreslå ledige tider", systemImage: "sparkles") }
                    Stepper("kl. \(fraKl)–\(tilKl)", value: $fraKl, in: 6...(tilKl - 1)).fixedSize()
                    Stepper("", value: $tilKl, in: (fraKl + 1)...23).labelsHidden()
                    Toggle("Bare hverdager", isOn: $bareHverdager)
                }
            } header: {
                Text("Tider (\(ny.tider.count))")
            } footer: {
                Text("Ledige tider finnes ut fra kalenderne i settet som vises. Heldagshendelser teller ikke som opptatt.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Hvem skal svare?") {
                ForEach(ny.inviterte) { a in
                    HStack {
                        Text(a.displayName)
                        if a.name != nil { Text(a.email).font(.caption).foregroundStyle(.secondary) }
                        Spacer()
                        Button { ny.inviterte.removeAll { $0.id == a.id } } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless)
                    }
                }
                TextField("E-postadresse (valgfritt – alle med lenken kan svare)", text: $nyGjest)
                    .onSubmit { leggTilGjest(forslag.first?.address ?? nyGjest, navn: forslag.first?.name) }
                ForEach(forslag, id: \.self) { p in
                    Button { leggTilGjest(p.address, navn: p.name) } label: {
                        Text((p.name.isEmpty ? p.address : p.name + " · " + p.address))
                    }
                    .buttonStyle(.plain)
                }
            }

            Section {
                Picker("Kalender", selection: $ny.kalenderKey) {
                    ForEach(calendar.writableCalendars) { c in Text(c.name).tag(c.id) }
                }
                Toggle("Hold av tidene i kalenderen", isOn: $ny.holdAv)
                Toggle("Svarfrist", isOn: $harFrist)
                if harFrist {
                    DatePicker("Frist", selection: $frist, displayedComponents: [.date, .hourAndMinute])
                        .environment(\.locale, nb)
                }
            } footer: {
                Text("«Hold av» legger «Holdt av: …» i kalenderen på hver tid, så du ikke booker dem bort. De fjernes når du velger tid.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            if let feil { Text(feil).foregroundStyle(.red) }
        }
        .formStyle(.grouped)
        .frame(width: 600, height: 680)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Avbryt") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                if lagrer { ProgressView().controlSize(.small) } else {
                    Button("Lag forslag") { Task { await lag() } }
                        .disabled(ny.tittel.trimmingCharacters(in: .whitespaces).isEmpty || ny.tider.isEmpty || ny.kalenderKey.isEmpty)
                }
            }
        }
        .onAppear {
            tittelFokus = true
            if ny.kalenderKey.isEmpty { ny.kalenderKey = calendar.defaultCalendar?.id ?? "" }
        }
    }

    private func ferdig(_ f: Moteforslag) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Møteforslaget er klart", systemImage: "checkmark.circle.fill")
                .font(.title2.bold()).foregroundStyle(.green)
            Text("Send lenken til dem som skal svare. Du ser svarene under Møteforslag i sidemenyen.")
                .foregroundStyle(.secondary)
            HStack {
                Text(f.lenke.absoluteString).font(.callout.monospaced()).textSelection(.enabled).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("Kopier") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(f.lenke.absoluteString, forType: .string)
                }
            }
            .padding(10)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
            HStack {
                Button("Lag e-post …") { openURL(MacForslagEpost.mailto(f)) }
                ShareLink(item: f.lenke) { Label("Del", systemImage: "square.and.arrow.up") }
                Spacer()
                Button("Ferdig") {
                    ui.valgtForslag = f.id
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 520)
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
