import SwiftUI

/// Lag et gjøremål i Gjøreliste fra en e-post. Fylles ut av Apple-modellen på telefonen, du retter og lagrer.
struct TaskComposerView: View {
    let item: MailItem
    /// Forslag som allerede finnes (fra Brev eller morgenkjøringen)
    var suggestion: GjorelisteAPI.Suggestion?

    @EnvironmentObject var tasks: TaskStore
    @EnvironmentObject var mail: MailStore
    @EnvironmentObject var accounts: AccountStore
    @Environment(\.dismiss) private var dismiss

    @State private var draft = TaskDraft()
    @State private var drafting = false
    @State private var saving = false
    @State private var error: String?
    @State private var filled = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Hva skal gjøres?", text: $draft.title, axis: .vertical)
                        .font(.headline)
                        .lineLimit(1...3)
                    TextField("Beskrivelse", text: $draft.description, axis: .vertical)
                        .lineLimit(2...6)
                } footer: {
                    if drafting {
                        Label("Fyller ut med Apple Intelligence …", systemImage: "sparkles")
                    } else if filled {
                        Label("Foreslått ut fra e-posten – rett det du vil", systemImage: "sparkles")
                    }
                }

                Section {
                    Picker("Prosjekt", selection: $draft.project) {
                        ForEach(tasks.projects) { Text($0.n).tag($0.k) }
                        if !tasks.projects.contains(where: { $0.k == draft.project }) {
                            Text(draft.project).tag(draft.project)
                        }
                    }
                    Picker("Hvor", selection: $draft.context) {
                        Text("Ikke valgt").tag("")
                        ForEach(tasks.contexts, id: \.self) { Text($0).tag($0) }
                    }
                }

                Section {
                    Toggle("Frist", isOn: Binding(
                        get: { draft.due != nil },
                        set: { draft.due = $0 ? (draft.due ?? CalendarMath.add(.day, 7, to: Date())) : nil }))
                    if let due = draft.due {
                        DatePicker("Frist", selection: Binding(get: { due }, set: { draft.due = $0 }),
                                   displayedComponents: .date)
                    }
                    Toggle("Start senere", isOn: Binding(
                        get: { draft.start != nil },
                        set: { draft.start = $0 ? (draft.start ?? CalendarMath.add(.day, 1, to: Date())) : nil }))
                    if let start = draft.start {
                        DatePicker("Start", selection: Binding(get: { start }, set: { draft.start = $0 }),
                                   displayedComponents: .date)
                    }
                    Toggle("La morgenkjøringen sortere den", isOn: $draft.letMorningSort)
                }
                .environment(\.locale, Locale(identifier: "nb_NO"))

                Section("Fra e-posten") {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.subject).font(.subheadline.weight(.medium))
                        Text("\(item.senderName) · \(DateText.list(item.date))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }

                if let error {
                    Text(error).font(.footnote).foregroundStyle(.red)
                }
            }
            .navigationTitle("Nytt gjøremål")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Avbryt") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if saving {
                        ProgressView()
                    } else {
                        Button("Lagre") { Task { await save() } }
                            .disabled(draft.title.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
            .task { await prepare() }
        }
    }

    private func prepare() async {
        await tasks.loadSetupIfNeeded()
        if let s = suggestion {
            draft = TaskDraft(title: s.forslag.t ?? item.subject, description: s.forslag.w ?? "",
                              project: s.forslag.p ?? "inn", context: s.forslag.c ?? "",
                              due: TaskStore.parseDay(s.forslag.d), suggestionID: s.id)
            filled = true
            return
        }
        drafting = true
        defer { drafting = false }
        let text = await mail.plainText(for: item) ?? item.preview ?? ""
        if let drafted = await TaskDrafter.draft(subject: item.subject, body: text, sender: item.senderName,
                                                 received: item.date, projects: tasks.projects),
           draft.title.isEmpty {
            draft = drafted
            filled = true
        }
    }

    private func save() async {
        saving = true
        defer { saving = false }
        do {
            try await tasks.create(draft, from: item, account: accounts.account(item.accountID))
            dismiss()
        } catch {
            self.error = MailStore.describe(error)
        }
    }
}

/// Viser gjøremålet som er knyttet til e-posten, eller et forslag som venter
struct TaskBanner: View {
    let item: MailItem
    @Binding var composing: TaskComposeRequest?
    @EnvironmentObject var tasks: TaskStore

    var body: some View {
        if let task = tasks.task(for: item) {
            HStack(spacing: 10) {
                Image(systemName: task.done == true ? "checkmark.circle.fill" : "checklist")
                    .foregroundStyle(task.done == true ? Theme.archive : Theme.accent)
                VStack(alignment: .leading, spacing: 1) {
                    Text(task.t).font(.subheadline.weight(.medium)).lineLimit(2)
                    Text(statusText(task)).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(10)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
            .padding(.horizontal)
            .padding(.bottom, 8)
        } else if let s = tasks.suggestion(for: item) {
            HStack(spacing: 10) {
                Image(systemName: "checklist").font(.title3).foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Forslag til gjøremål").font(.caption).foregroundStyle(.secondary)
                    Text(s.forslag.t ?? item.subject).font(.subheadline.weight(.semibold)).lineLimit(2)
                }
                Spacer(minLength: 4)
                VStack(spacing: 6) {
                    Button("Legg til") { composing = TaskComposeRequest(item: item, suggestion: s) }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    Button("Avvis") { Task { await tasks.reject(s) } }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(12)
            .background(Theme.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
            .padding(.horizontal)
            .padding(.bottom, 8)
        }
    }

    private func statusText(_ t: GjorelisteAPI.LinkedTask) -> String {
        if t.done == true { return "Gjøremål – fullført" }
        if t.dropped == true { return "Gjøremål – droppet" }
        if let d = TaskStore.parseDay(t.d) {
            let f = DateFormatter()
            f.locale = Locale(identifier: "nb_NO")
            f.dateFormat = "d. MMM"
            return "I Gjøreliste – frist \(f.string(from: d))"
        }
        return "I Gjøreliste"
    }
}

struct TaskComposeRequest: Identifiable {
    let id = UUID()
    let item: MailItem
    var suggestion: GjorelisteAPI.Suggestion?
}

/// Gjøremålet til e-posten, fra knappen i søylen (Tor 3.12.2026): tittel, frist, poeng og «Huk av og arkiver».
/// Er det bare et forslag fra Claude, vises forslaget med «Legg til» og «Avvis».
struct GjoremalArk: View {
    let item: MailItem
    @Binding var composing: TaskComposeRequest?
    let arkiver: () -> Void
    @EnvironmentObject var tasks: TaskStore
    @Environment(\.dismiss) private var dismiss
    /// Tittelen redigeres rett i feltet, som i Påminnelser (Tor 4.12.2026)
    @State private var tittel = ""
    @FocusState private var redigerer: Bool

    var body: some View {
        NavigationStack {
            List {
                if let t = tasks.task(for: item) {
                    Section {
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: t.done == true ? "checkmark.circle.fill" : "circle")
                                .font(.title2)
                                .foregroundStyle(t.isOpen ? Color.orange : Theme.archive)
                            VStack(alignment: .leading, spacing: 4) {
                                TextField("Tittel", text: $tittel, axis: .vertical)
                                    .font(.headline)
                                    .focused($redigerer)
                                    .submitLabel(.done)
                                    .onSubmit { lagre(t) }
                                    .onChange(of: redigerer) { _, fokus in if !fokus { lagre(t) } }
                                    // Linjeskift = ferdig (feltet har flere linjer bare for å vise lange titler)
                                    .onChange(of: tittel) { _, ny in
                                        if ny.contains("\n") { tittel = ny.replacingOccurrences(of: "\n", with: ""); redigerer = false }
                                    }
                                    .onAppear { if tittel.isEmpty { tittel = t.t } }
                                    .accessibilityHint("Trykk for å endre gjøremålet")
                                Text(status(t)).font(.subheadline).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 4)
                            if let p = t.pts {
                                Text(t.isOpen ? "+\(p)" : "✓ \(p)")
                                    .font(.title2.weight(.heavy))
                                    .monospacedDigit()
                                    .foregroundStyle(t.isOpen ? Color.orange : Theme.archive)
                            }
                        }
                        .padding(.vertical, 4)
                    } footer: {
                        if let feil = tasks.error {
                            Text(feil).foregroundStyle(.red)
                        } else if t.isOpen {
                            Text("Arkiverer du e-posten, er gjøremålet gjort og du får poengene.")
                        }
                    }
                    if t.isOpen, t.gjentar != true, item.folder == "INBOX" {
                        Section {
                            Button {
                                arkiver()
                            } label: {
                                Label("Huk av og arkiver", systemImage: "checkmark.circle")
                            }
                            .tint(.orange)
                        }
                    }
                } else if let s = tasks.suggestion(for: item) {
                    Section("Forslag til gjøremål") {
                        Text(s.forslag.t ?? item.subject).font(.headline)
                        Button {
                            dismiss()
                            composing = TaskComposeRequest(item: item, suggestion: s)
                        } label: { Label("Legg til i Gjøreliste", systemImage: "plus.circle") }
                        Button(role: .destructive) {
                            Task { await tasks.reject(s); dismiss() }
                        } label: { Label("Avvis", systemImage: "xmark.circle") }
                    }
                }
            }
            .navigationTitle("Gjøremål")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Ferdig") {
                        if let t = tasks.task(for: item) { lagre(t) }
                        dismiss()
                    }
                }
            }
        }
    }

    private func lagre(_ t: GjorelisteAPI.LinkedTask) {
        let ny = tittel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !ny.isEmpty else { tittel = t.t; return }
        guard ny != t.t else { return }
        tasks.error = nil
        Task { await tasks.rename(t, to: ny) }
    }

    private func status(_ t: GjorelisteAPI.LinkedTask) -> String {
        if t.done == true { return "Gjort" }
        if t.dropped == true { return "Strøket" }
        if let d = TaskStore.parseDay(t.d) {
            let f = DateFormatter()
            f.locale = Locale(identifier: "nb_NO")
            f.dateFormat = "d. MMM"
            return "I Gjøreliste – frist \(f.string(from: d))"
        }
        return "I Gjøreliste"
    }
}
