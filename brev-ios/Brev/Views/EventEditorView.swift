import SwiftUI

/// Feltene i skjemaet – brukes for å hoppe rett til feltet man trykket på i hendelseskortet.
enum EditorField: Hashable {
    case title, time, repeatRule, location, calendar, attendees, notes
}

/// Skjema for ny eller endret kalenderhendelse.
struct EventEditorView: View {
    @EnvironmentObject var calendar: CalendarStore
    @EnvironmentObject var mail: MailStore
    @Environment(\.dismiss) private var dismiss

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
    @FocusState private var focused: EditorField?

    private let initialFocus: EditorField?
    /// Kalles etter lagring med hendelsens id (nil hvis serien ble hentet på nytt)
    var onSaved: ((String?) -> Void)?

    init(draft: EventDraft, focus: EditorField? = nil, onSaved: ((String?) -> Void)? = nil) {
        _draft = State(initialValue: draft)
        _calendarKey = State(initialValue: draft.existing?.calendarKey ?? "")
        _originalRecurrence = State(initialValue: draft.recurrence)
        _recurrenceLoaded = State(initialValue: draft.recurrence != nil || draft.existing?.recurring != true)
        initialFocus = focus
        self.onSaved = onSaved
    }

    private var isEditing: Bool { draft.existing != nil }
    private var isSeries: Bool { draft.existing?.recurring == true }
    private var guests: [Attendee] { draft.attendees.filter { !$0.isSelf } }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                Form {
                    Section {
                        TextField("Tittel", text: $draft.title)
                            .focused($focused, equals: .title)
                        TextField("Sted", text: $draft.location)
                            .focused($focused, equals: .location)
                    }
                    .id(EditorField.title)

                    Section {
                        Toggle("Hele dagen", isOn: $draft.allDay)
                        DatePicker("Starter", selection: $draft.start,
                                   displayedComponents: draft.allDay ? [.date] : [.date, .hourAndMinute])
                        DatePicker("Slutter", selection: $draft.end, in: draft.start...,
                                   displayedComponents: draft.allDay ? [.date] : [.date, .hourAndMinute])
                    }
                    .environment(\.locale, Locale(identifier: "nb_NO"))
                    .id(EditorField.time)

                    Section("Gjentakelse") {
                        if recurrenceLoaded {
                            RecurrenceEditor(rule: $draft.recurrence)
                        } else {
                            HStack { Text("Henter gjentakelse …").foregroundStyle(.secondary); Spacer(); ProgressView() }
                        }
                    }
                    .id(EditorField.repeatRule)

                    Section("Kalender") {
                        calendarPicker
                    }
                    .id(EditorField.calendar)

                    attendeeSection
                        .id(EditorField.attendees)

                    Section("Notater") {
                        TextField("Notater", text: $draft.notes, axis: .vertical)
                            .lineLimit(2...6)
                            .focused($focused, equals: .notes)
                    }
                    .id(EditorField.notes)

                    if let error {
                        Text(error).font(.footnote).foregroundStyle(.red)
                    }
                }
                .onAppear {
                    guard let field = initialFocus else { return }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                        withAnimation { proxy.scrollTo(field, anchor: .top) }
                        if [.title, .location, .notes, .attendees].contains(field) { focused = field }
                    }
                }
            }
            .navigationTitle(isEditing ? "Rediger hendelse" : "Ny hendelse")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Avbryt") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if saving {
                        ProgressView()
                    } else {
                        Button(isEditing ? "Lagre" : "Legg til") { startSave() }
                            .disabled(calendar.calendar(calendarKey) == nil)
                    }
                }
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
                // Flytt slutten like mye, så varigheten beholdes
                draft.end = draft.end.addingTimeInterval(new.timeIntervalSince(old))
            }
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
    }

    // MARK: Kalender

    @ViewBuilder
    private var calendarPicker: some View {
        if calendar.writableCalendars.isEmpty {
            let missing = calendar.googleAccounts.filter { calendar.needsAccess.contains($0.id) }
            if missing.isEmpty {
                Text(calendar.googleAccounts.isEmpty
                     ? "Legg til Gmail-kontoen med «Logg inn med Google» først."
                     : "Henter kalendere …")
                    .foregroundStyle(.secondary)
            }
            ForEach(missing) { account in
                Button("Gi Brev tilgang til kalenderen for \(account.email)") {
                    Task {
                        await calendar.grantAccess(account)
                        if calendarKey.isEmpty { calendarKey = calendar.defaultCalendar?.id ?? "" }
                    }
                }
            }
        } else {
            Picker("Kalender", selection: $calendarKey) {
                ForEach(calendar.writableCalendars) { c in
                    Label {
                        Text(c.name)
                    } icon: {
                        Image(systemName: "circle.fill").foregroundStyle(c.color)
                    }
                    .tag(c.id)
                }
            }
            .pickerStyle(.navigationLink)
        }
    }

    // MARK: Deltakere

    private struct Contact: Hashable {
        let name: String
        let address: String
    }

    private var suggestions: [Contact] {
        let text = newAttendee.trimmingCharacters(in: .whitespaces).lowercased()
        guard text.count >= 2 else { return [] }
        let taken = Set(draft.attendees.map { $0.email.lowercased() })
        var seen = Set<String>()
        var result: [Contact] = []
        for item in mail.items {
            let address = item.senderAddress.lowercased()
            guard !address.isEmpty, !taken.contains(address), !seen.contains(address) else { continue }
            guard address.contains(text) || item.senderName.lowercased().contains(text) else { continue }
            seen.insert(address)
            result.append(Contact(name: item.senderName, address: item.senderAddress))
            if result.count == 4 { break }
        }
        return result
    }

    private var attendeeSection: some View {
        Section {
            ForEach(draft.attendees) { a in
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(a.displayName)
                        if a.name?.isEmpty == false {
                            Text(a.email).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    if a.organizer {
                        Text("Arrangør").font(.caption).foregroundStyle(.secondary)
                    } else if !a.isSelf {
                        Text(a.statusText).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .onDelete { draft.attendees.remove(atOffsets: $0) }

            HStack {
                TextField("Legg til e-postadresse", text: $newAttendee)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($focused, equals: .attendees)
                    .onSubmit { addAttendee(newAttendee, name: nil) }
                Button {
                    addAttendee(newAttendee, name: nil)
                } label: {
                    Image(systemName: "plus.circle.fill")
                }
                .disabled(!newAttendee.contains("@"))
            }

            ForEach(suggestions, id: \.self) { contact in
                Button {
                    addAttendee(contact.address, name: contact.name)
                } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(contact.name).foregroundStyle(.primary)
                        Text(contact.address).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        } header: {
            Text("Deltakere")
        } footer: {
            Text("Invitasjonen sendes fra Google-kontoen kalenderen ligger på. Du blir spurt før noe sendes.")
        }
    }

    private func addAttendee(_ text: String, name: String?) {
        let email = text.trimmingCharacters(in: CharacterSet(charactersIn: " <>,;"))
        guard email.contains("@"),
              !draft.attendees.contains(where: { $0.email.lowercased() == email.lowercased() }) else { return }
        draft.attendees.append(Attendee(email: email, name: name == email ? nil : name))
        newAttendee = ""
    }

    // MARK: Lagre

    private func startSave() {
        if isSeries {
            askScope = true
        } else {
            afterScope(.all)
        }
    }

    private func afterScope(_ scope: EditScope) {
        chosenScope = scope
        if guests.isEmpty {
            Task { await save(send: false) }
        } else {
            // Vent til forrige spørsmål er lukket
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { askSend = true }
        }
    }

    private func save(send: Bool) async {
        guard let target = calendar.calendar(calendarKey) else { return }
        saving = true
        defer { saving = false }
        do {
            let id = try await calendar.save(draft, in: target, scope: chosenScope, send: send)
            if let source = draft.sourceItemID { mail.dismissSuggestion(source) }
            onSaved?(id)
            dismiss()
        } catch {
            self.error = MailStore.describe(error)
        }
    }
}

/// Velge gjentakelse: aldri, hver dag/uke/måned/år, annenhver uke eller egendefinert.
struct RecurrenceEditor: View {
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
            }
            Picker("Slutter", selection: Binding(get: { endMode }, set: setEndMode)) {
                Text("Aldri").tag(0)
                Text("På dato").tag(1)
                Text("Etter antall ganger").tag(2)
            }
            if let until = r.until {
                DatePicker("Siste dag", selection: Binding(get: { until }, set: { rule?.until = $0 }),
                           displayedComponents: .date)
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
        case 1:
            rule?.count = nil
            rule?.until = CalendarMath.add(.month, 3, to: Date())
        case 2:
            rule?.until = nil
            rule?.count = 10
        default:
            rule?.until = nil
            rule?.count = nil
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

/// Forslag om kalenderhendelse øverst i en e-post.
struct SuggestionBanner: View {
    let suggestion: EventSuggestion
    /// Står alt i kalenderen under dette navnet: da vises det i stedet for «Legg til» (Tor 3.12.2026)
    var altIKalenderen: String? = nil
    /// Det som ellers står i kalenderen den dagen, på én linje (Tor 3.12.2026)
    var sammeDag: String? = nil
    /// Uka i kalenderen: lukket som standard, åpnes med «Vis uka» inni boblen (Tor 3.12.2026)
    var uke: AnyView? = nil
    let onAdd: () -> Void
    let onDismiss: () -> Void
    @State private var visUka = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "calendar.badge.plus")
                    .font(.title2)
                    .foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(suggestion.title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(2)
                    Text(suggestion.whenText + (suggestion.location.isEmpty ? "" : " · \(suggestion.location)"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    if let altIKalenderen {
                        Label("Står alt i kalenderen: «\(altIKalenderen)»", systemImage: "checkmark.circle.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.green)
                    } else if let sammeDag, !sammeDag.isEmpty {
                        Text("Samme dag: \(sammeDag)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 8) {
                if altIKalenderen != nil {
                    Button("OK", action: onDismiss)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                } else {
                    Button("Legg til", action: onAdd)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    Button("Nei takk", action: onDismiss)
                        .buttonStyle(.borderless)
                        .controlSize(.small)
                }
                Spacer(minLength: 0)
                if uke != nil {
                    Button {
                        withAnimation(.snappy) { visUka.toggle() }
                    } label: {
                        Label(visUka ? "Skjul uka" : "Vis uka", systemImage: visUka ? "chevron.up" : "chevron.down")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .sensoryFeedback(.selection, trigger: visUka)
                }
            }
            if visUka, let uke {
                uke.transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(12)
        .background(Theme.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal)
        .padding(.bottom, 10)
    }
}
