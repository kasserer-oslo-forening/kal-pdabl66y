import SwiftUI

/// Skjema for ny eller endret hendelse (samme felt og regler som på iPhone)
struct MacEventEditor: View {
    @EnvironmentObject var calendar: CalendarStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.kalenderTillegg) private var tillegg

    @State private var draft: EventDraft
    @State private var calendarKey: String
    @State private var originalRecurrence: RecurrenceRule?
    @State private var recurrenceLoaded: Bool
    @State private var newAttendee = ""
    @State private var saving = false
    @State private var error: String?
    @State private var askScope = false
    @State private var askSend = false
    @State private var chosenScope: EditScope = .all
    @FocusState private var tittelFokus: Bool

    var onSaved: ((String?) -> Void)?

    init(draft: EventDraft, calendarKey: String? = nil, onSaved: ((String?) -> Void)? = nil) {
        _draft = State(initialValue: draft)
        _calendarKey = State(initialValue: calendarKey ?? draft.existing?.calendarKey ?? "")
        _originalRecurrence = State(initialValue: draft.recurrence)
        _recurrenceLoaded = State(initialValue: draft.recurrence != nil || draft.existing?.recurring != true)
        self.onSaved = onSaved
    }

    private var isEditing: Bool { draft.existing != nil }
    private var isSeries: Bool { draft.existing?.recurring == true }
    private var guests: [Attendee] { draft.attendees.filter { !$0.isSelf } }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    TextField("Tittel", text: $draft.title)
                        .focused($tittelFokus)
                        .font(.title3)
                    TextField("Sted eller videolenke", text: $draft.location)
                }

                Section {
                    Toggle("Hele dagen", isOn: $draft.allDay)
                        .onChange(of: draft.allDay) { _, allDay in
                            guard !allDay else { return }
                            let day = CalendarMath.cal.startOfDay(for: draft.start)
                            if draft.start == day {
                                let start = CalendarMath.cal.date(bySettingHour: 9, minute: 0, second: 0, of: day) ?? day
                                draft.start = start
                                draft.end = start.addingTimeInterval(3600)
                            }
                        }
                    DatePicker("Starter", selection: $draft.start,
                               displayedComponents: draft.allDay ? [.date] : [.date, .hourAndMinute])
                    DatePicker("Slutter", selection: $draft.end, in: draft.start...,
                               displayedComponents: draft.allDay ? [.date] : [.date, .hourAndMinute])
                    if !draft.allDay {
                        LabeledContent("Varighet", value: varighet)
                            .foregroundStyle(.secondary)
                    }
                }
                .environment(\.locale, Locale(identifier: "nb_NO"))

                Section("Gjentakelse") {
                    if recurrenceLoaded {
                        MacRecurrenceEditor(rule: $draft.recurrence)
                    } else {
                        HStack { Text("Henter gjentakelse …").foregroundStyle(.secondary); Spacer(); ProgressView().controlSize(.small) }
                    }
                }

                Section("Kalender og varsel") {
                    kalenderVelger
                    Picker("Varsel", selection: $draft.alertMinutes) {
                        ForEach([nil, -1, 0, 5, 10, 15, 30, 60, 120, 1440] as [Int?], id: \.self) { m in
                            Text(CalEvent.varselTekst(m)).tag(m)
                        }
                    }
                }

                deltakere

                Section("Vedlegg") {
                    MacVedleggListe(vedlegg: draft.vedlegg ?? []) { v in
                        draft.vedlegg = (draft.vedlegg ?? []).filter { $0 != v }
                    }
                    MacVedleggKnapper(konto: calendar.calendar(calendarKey).flatMap { c in calendar.googleAccounts.first { $0.id == c.accountID } },
                                      tittel: draft.title, start: draft.start, end: draft.end, allDay: draft.allDay,
                                      sted: draft.location, deltakere: draft.attendees) { v in
                        draft.vedlegg = (draft.vedlegg ?? []) + [v]
                    }
                }

                Section("Notater") {
                    TextEditor(text: $draft.notes)
                        .font(.body)
                        .frame(minHeight: 70)
                }
            }
            .formStyle(.grouped)
        }
        .frame(width: 520, height: 640)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Avbryt") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                if saving {
                    ProgressView().controlSize(.small)
                } else {
                    Button(isEditing ? "Lagre" : "Legg til") { startSave() }
                        .disabled(calendar.calendar(calendarKey) == nil || draft.title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .alert("Kunne ikke lagre", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
        .confirmationDialog("Dette er en gjentakende hendelse", isPresented: $askScope, titleVisibility: .visible) {
            if draft.recurrence == originalRecurrence {
                Button("Bare denne hendelsen") { afterScope(.this) }
            }
            Button("Denne og fremtidige") { afterScope(.following) }
            Button("Alle i serien") { afterScope(.all) }
            Button("Avbryt", role: .cancel) {}
        } message: {
            Text("Hvilke hendelser skal endringen gjelde?")
        }
        .confirmationDialog("Sende til deltakerne?", isPresented: $askSend, titleVisibility: .visible) {
            Button(isEditing ? "Send oppdatering" : "Send invitasjon") { Task { await save(send: true) } }
            Button("Lagre uten å sende") { Task { await save(send: false) } }
            Button("Avbryt", role: .cancel) {}
        } message: {
            Text(guests.map(\.displayName).joined(separator: ", ")
                 + "\nSendes fra " + (calendar.calendar(calendarKey).flatMap { cal in
                     calendar.googleAccounts.first { $0.id == cal.accountID }?.email } ?? "Google-kontoen"))
        }
        .onChange(of: draft.start) { old, new in
            draft.end = draft.end.addingTimeInterval(new.timeIntervalSince(old))
        }
        .onAppear { if !isEditing { tittelFokus = true } }
        .task {
            await calendar.loadCalendarsIfNeeded()
            if calendarKey.isEmpty { calendarKey = calendar.defaultCalendar?.id ?? "" }
            if !recurrenceLoaded, let existing = draft.existing {
                let rule = await calendar.recurrence(for: existing)
                draft.recurrence = rule
                originalRecurrence = rule
                recurrenceLoaded = true
            }
        }
    }

    private var varighet: String {
        let min = Int(draft.end.timeIntervalSince(draft.start) / 60)
        let t = min / 60, m = min % 60
        if t == 0 { return "\(m) min" }
        return m == 0 ? "\(t) t" : "\(t) t \(m) min"
    }

    @ViewBuilder
    private var kalenderVelger: some View {
        if calendar.writableCalendars.isEmpty {
            Text(calendar.googleAccounts.isEmpty ? "Legg til en Google-konto i Innstillinger først." : "Henter kalendere …")
                .foregroundStyle(.secondary)
        } else {
            Picker("Kalender", selection: $calendarKey) {
                ForEach(calendar.googleAccounts) { konto in
                    Section(konto.email) {
                        ForEach(calendar.writableCalendars.filter { $0.accountID == konto.id }) { c in
                            Label { Text(c.name) } icon: { Image(systemName: "circle.fill").foregroundStyle(c.color) }
                                .tag(c.id)
                        }
                    }
                }
            }
        }
    }

    // MARK: Deltakere

    private var forslag: [CalendarStore.Person] {
        let t = newAttendee.trimmingCharacters(in: .whitespaces).lowercased()
        guard t.count >= 2 else { return [] }
        let tatt = Set(draft.attendees.map { $0.email.lowercased() })
        var liste = calendar.knownPeople.filter {
            !tatt.contains($0.address.lowercased()) && ($0.address.lowercased().contains(t) || $0.name.lowercased().contains(t))
        }
        // Appens egne forslag (Brev: avsendere fra e-posten)
        var sett = Set(liste.map { $0.address.lowercased() })
        for k in tillegg.kontakter(t) where !tatt.contains(k.adresse.lowercased()) && sett.insert(k.adresse.lowercased()).inserted {
            liste.append(CalendarStore.Person(name: k.navn, address: k.adresse))
        }
        return Array(liste.prefix(5))
    }

    private var deltakere: some View {
        Section {
            ForEach(draft.attendees) { a in
                HStack {
                    Image(systemName: MacEventDetail.svarIkon(a)).foregroundStyle(MacEventDetail.svarFarge(a))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(a.displayName)
                        if a.name?.isEmpty == false { Text(a.email).font(.caption).foregroundStyle(.secondary) }
                    }
                    Spacer()
                    if !a.organizer && !a.isSelf {
                        Button { draft.attendees.removeAll { $0.id == a.id } } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless)
                            .help("Fjern")
                    }
                }
            }
            HStack {
                TextField("Legg til e-postadresse", text: $newAttendee)
                    .autocorrectionDisabled()
                    .onSubmit { leggTil(forslag.first?.address ?? newAttendee, navn: forslag.first?.name) }
                Button { leggTil(newAttendee, navn: nil) } label: { Image(systemName: "plus.circle.fill") }
                    .buttonStyle(.borderless)
                    .disabled(!newAttendee.contains("@"))
            }
            ForEach(forslag, id: \.self) { p in
                Button { leggTil(p.address, navn: p.name) } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(p.name.isEmpty ? p.address : p.name)
                        if !p.name.isEmpty { Text(p.address).font(.caption).foregroundStyle(.secondary) }
                    }
                }
                .buttonStyle(.plain)
            }
        } header: {
            Text("Deltakere")
        } footer: {
            Text("Invitasjonen sendes fra Google-kontoen kalenderen ligger på. Du blir spurt før noe sendes.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func leggTil(_ tekst: String, navn: String?) {
        let epost = tekst.trimmingCharacters(in: CharacterSet(charactersIn: " <>,;"))
        guard epost.contains("@"), !draft.attendees.contains(where: { $0.email.lowercased() == epost.lowercased() }) else { return }
        draft.attendees.append(Attendee(email: epost, name: (navn?.isEmpty == false && navn != epost) ? navn : nil))
        newAttendee = ""
    }

    // MARK: Lagre

    private func startSave() {
        if isSeries { askScope = true } else { afterScope(.all) }
    }

    private func afterScope(_ scope: EditScope) {
        chosenScope = scope
        if guests.isEmpty {
            Task { await save(send: false) }
        } else {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(300))   // vent til forrige spørsmål er lukket
                askSend = true
            }
        }
    }

    /// Lukker med en gang; Google oppdateres i bakgrunnen (Tor 2.12.2026). Feil vises som varsel i hovedvinduet.
    private func save(send: Bool) async {
        guard let target = calendar.calendar(calendarKey) else { return }
        var d = draft
        d.title = d.title.trimmingCharacters(in: .whitespaces)
        let id = calendar.lagreIBakgrunnen(d, in: target, scope: chosenScope, send: send)
        tillegg.lagret(d)
        onSaved?(id)
        dismiss()
    }
}

/// Gjentakelse: aldri, hver dag/uke/måned/år, annenhver uke eller egendefinert (som på iPhone)
struct MacRecurrenceEditor: View {
    @Binding var rule: RecurrenceRule?
    @State private var custom = false

    enum Preset: String, CaseIterable, Identifiable {
        case none, daily, weekly, biweekly, monthly, yearly, custom
        var id: String { rawValue }
        var title: String {
            switch self {
            case .none: return "Aldri"
            case .daily: return "Hver dag"
            case .weekly: return "Hver uke"
            case .biweekly: return "Annenhver uke"
            case .monthly: return "Hver måned"
            case .yearly: return "Hvert år"
            case .custom: return "Egendefinert"
            }
        }
    }

    private var preset: Preset {
        guard let r = rule else { return .none }
        if custom { return .custom }
        let simpleWeek = r.byDay.count <= 1 && r.extra.isEmpty
        switch (r.frequency, r.interval) {
        case (.daily, 1) where r.extra.isEmpty: return .daily
        case (.weekly, 1) where simpleWeek: return .weekly
        case (.weekly, 2) where simpleWeek: return .biweekly
        case (.monthly, 1) where r.extra.isEmpty && r.byDay.isEmpty: return .monthly
        case (.yearly, 1) where r.extra.isEmpty: return .yearly
        default: return .custom
        }
    }

    private static let dager: [(String, String)] = [("MO", "M"), ("TU", "T"), ("WE", "O"), ("TH", "T"), ("FR", "F"), ("SA", "L"), ("SU", "S")]

    var body: some View {
        Picker("Gjentas", selection: Binding(get: { preset }, set: apply)) {
            ForEach(Preset.allCases) { Text($0.title).tag($0) }
        }
        if let r = rule {
            if preset == .custom {
                Stepper(value: Binding(get: { r.interval }, set: { rule?.interval = max(1, $0) }), in: 1...99) {
                    Text(r.interval == 1 ? "Hver \(r.frequency.unit)" : "Hver \(r.interval). \(r.frequency.unit)")
                }
                Picker("Enhet", selection: Binding(get: { r.frequency }, set: { rule?.frequency = $0; rule?.byDay = [] })) {
                    ForEach(RecurrenceFrequency.allCases) { Text($0.title).tag($0) }
                }
                if r.frequency == .weekly {
                    LabeledContent("Dager") {
                        HStack(spacing: 4) {
                            ForEach(Self.dager, id: \.0) { kode, bokstav in
                                Toggle(bokstav, isOn: Binding(
                                    get: { r.byDay.contains(kode) },
                                    set: { på in
                                        var d = rule?.byDay ?? []
                                        if på { d.append(kode) } else { d.removeAll { $0 == kode } }
                                        rule?.byDay = Self.dager.map(\.0).filter { d.contains($0) }
                                    }))
                                .toggleStyle(.button)
                            }
                        }
                    }
                }
            }
            Picker("Slutter", selection: Binding(get: { endMode }, set: setEndMode)) {
                Text("Aldri").tag(0)
                Text("På dato").tag(1)
                Text("Etter antall ganger").tag(2)
            }
            if let until = r.until {
                DatePicker("Siste dag", selection: Binding(get: { until }, set: { rule?.until = $0 }), displayedComponents: .date)
                    .environment(\.locale, Locale(identifier: "nb_NO"))
            } else if let count = r.count {
                Stepper(value: Binding(get: { count }, set: { rule?.count = max(1, $0) }), in: 1...500) {
                    Text("\(count) ganger")
                }
            }
        }
    }

    private var endMode: Int {
        if rule?.until != nil { return 1 }
        if rule?.count != nil { return 2 }
        return 0
    }

    private func setEndMode(_ mode: Int) {
        switch mode {
        case 1: rule?.count = nil; rule?.until = CalendarMath.add(.month, 3, to: Date())
        case 2: rule?.until = nil; rule?.count = 10
        default: rule?.until = nil; rule?.count = nil
        }
    }

    private func apply(_ p: Preset) {
        custom = (p == .custom)
        let until = rule?.until
        let count = rule?.count
        var next: RecurrenceRule?
        switch p {
        case .none: next = nil
        case .daily: next = RecurrenceRule(frequency: .daily)
        case .weekly: next = RecurrenceRule(frequency: .weekly)
        case .biweekly: next = RecurrenceRule(frequency: .weekly, interval: 2)
        case .monthly: next = RecurrenceRule(frequency: .monthly)
        case .yearly: next = RecurrenceRule(frequency: .yearly)
        case .custom: next = rule ?? RecurrenceRule(frequency: .weekly, interval: 2)
        }
        next?.until = until
        next?.count = until == nil ? count : nil
        rule = next
    }
}

/// Hurtigvinduet (⌘N): skriv hendelsen som vanlig tekst, som i Fantastical.
/// «Styremøte fredag kl 18–20 på Folkets hus /jobb» – Retur legger den rett i kalenderen.
struct MacHurtigView: View {
    @EnvironmentObject var calendar: CalendarStore
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var ui = MacUI.shared
    @State private var tekst = ""
    @State private var lagrer = false
    @State private var feil: String?
    @FocusState private var fokus: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HurtigFelt(tekst: $tekst, lagrer: lagrer, feil: feil, onLagre: { Task { await lagre() } })
                .focused($fokus)
            HStack {
                Button("Avbryt") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Flere valg …") {
                    let r = Hurtigtolk.tolk(tekst)
                    let key = Hurtigtolk.kalender(for: r.calendarHint, blant: calendar.writableCalendars)?.id
                    dismiss()
                    ui.skjemaKalender = key
                    ui.skjema = r.draft
                }
                Button("Legg til") { Task { await lagre() } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(Hurtigtolk.tolk(tekst).title.isEmpty || lagrer)
            }
        }
        .padding(20)
        .frame(width: 520)
        .onAppear { fokus = true }
    }

    private func lagre() async {
        let r = Hurtigtolk.tolk(tekst)
        guard !r.title.isEmpty else { return }
        await calendar.loadCalendarsIfNeeded()
        guard let mål = Hurtigtolk.kalender(for: r.calendarHint, blant: calendar.writableCalendars) ?? calendar.defaultCalendar else {
            feil = "Fant ingen kalender å legge den i."
            return
        }
        lagrer = true
        defer { lagrer = false }
        do {
            if let id = try await calendar.save(r.draft, in: mål, scope: .all, send: false) {
                ui.valgtHendelse = id
            }
            ui.dato = CalendarMath.cal.startOfDay(for: r.start)
            dismiss()
        } catch {
            feil = KalenderApp.beskriv(error)
        }
    }
}

/// Tekstfeltet med forhåndsvisning (brukes i hurtigvinduet og i menylinja)
struct HurtigFelt: View {
    @Binding var tekst: String
    var lagrer = false
    var feil: String?
    let onLagre: () -> Void
    @EnvironmentObject var calendar: CalendarStore

    var body: some View {
        let r = Hurtigtolk.tolk(tekst)
        let mål = Hurtigtolk.kalender(for: r.calendarHint, blant: calendar.writableCalendars) ?? calendar.defaultCalendar
        VStack(alignment: .leading, spacing: 10) {
            TextField("F.eks. «Styremøte fredag kl 18–20 på Folkets hus /jobb»", text: $tekst)
                .textFieldStyle(.roundedBorder)
                .font(.title3)
                .onSubmit { if !r.title.isEmpty { onLagre() } }
            if !tekst.isEmpty {
                HStack(alignment: .top, spacing: 10) {
                    RoundedRectangle(cornerRadius: 2).fill(mål?.color ?? Theme.accent).frame(width: 4)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(r.title.isEmpty ? "Uten tittel" : r.title).fontWeight(.semibold)
                        Text(Self.når(r)).font(.callout).foregroundStyle(.secondary)
                        if !r.location.isEmpty { Label(r.location, systemImage: "mappin.and.ellipse").font(.callout).foregroundStyle(.secondary) }
                        Text(mål?.name ?? "Ingen kalender").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if lagrer { ProgressView().controlSize(.small) }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            if let feil { Text(feil).font(.callout).foregroundStyle(.red) }
        }
    }

    static func når(_ r: Hurtigtolk.Resultat) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "nb_NO")
        if r.allDay {
            f.dateFormat = "EEEE d. MMMM"
            let a = f.string(from: r.start).capitalizedFirst
            return CalendarMath.cal.isDate(r.start, inSameDayAs: r.end) ? "Hele dagen, " + a : "Hele dagen, " + a + " – " + f.string(from: r.end)
        }
        f.dateFormat = "EEEE d. MMMM 'kl.' HH:mm"
        let t = DateFormatter(); t.locale = f.locale; t.dateFormat = "HH:mm"
        return f.string(from: r.start).capitalizedFirst + "–" + t.string(from: r.end)
            + (CalendarMath.cal.isDate(r.start, inSameDayAs: r.end) ? "" : " (neste dag)")
    }
}
