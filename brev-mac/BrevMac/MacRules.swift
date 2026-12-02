import SwiftUI

// Regler på Macen (Tor 2.12.2026): samme regler som på iPhone, delt via push-serveren.
// Innstillinger → Regler, og «Lag regel for avsenderen …» når du høyreklikker en e-post.

/// Brev → Innstillinger → Regler
struct MacRulesPane: View {
    @EnvironmentObject var settings: SettingsStore
    @State private var editing: MailRule?
    @State private var selection: MailRule.ID?
    @State private var innlogget = true

    var body: some View {
        VStack(spacing: 0) {
            List(selection: $selection) {
                ForEach($settings.rules) { $rule in
                    HStack {
                        Toggle("", isOn: $rule.enabled).labelsHidden()
                        VStack(alignment: .leading, spacing: 2) {
                            Text(rule.name.isEmpty ? "Uten navn" : rule.name)
                            Text(rule.summary).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }
                    }
                    .tag(rule.id)
                    .contextMenu {
                        Button("Rediger …") { editing = rule }
                        Button("Slett", role: .destructive) { slett(rule.id) }
                    }
                }
                .onMove { settings.rules.move(fromOffsets: $0, toOffset: $1) }
            }
            .overlay {
                if settings.rules.isEmpty {
                    ContentUnavailableView("Ingen regler", systemImage: "wand.and.stars",
                                           description: Text("F.eks. «Fra inneholder nyhetsbrev → Arkiver». Høyreklikk en e-post for å lage en regel for avsenderen."))
                }
            }
            .onDeleteCommand { if let selection { slett(selection) } }
            if !innlogget {
                Label("Reglene fra iPhone hentes via gjørelista. Logg inn under fanen Gjøreliste, så kommer de hit.",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .padding(8)
            }
            Divider()
            HStack(spacing: 8) {
                Button { editing = MailRule() } label: { Image(systemName: "plus") }
                    .help("Ny regel")
                Button { if let selection { slett(selection) } } label: { Image(systemName: "minus") }
                    .disabled(selection == nil)
                    .help("Slett regelen")
                Button("Rediger …") {
                    editing = settings.rules.first { $0.id == selection }
                }
                .disabled(selection == nil)
                Spacer()
                Text("Reglene kjøres ovenfra og ned når innboksen oppdateres. Dra for å endre rekkefølgen.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .padding(8)
        }
        .sheet(item: $editing) { rule in
            MacRuleEditView(rule: rule, isNew: !settings.rules.contains { $0.id == rule.id })
        }
        .task {
            innlogget = await GjorelisteInnlogging.tilgang() != nil
            await RegelSynk.synk(settings)
        }
        .onChange(of: settings.rules) { _, _ in
            Task { await RegelSynk.synk(settings) }
        }
    }

    private func slett(_ id: MailRule.ID) {
        settings.rules.removeAll { $0.id == id }
        selection = nil
    }
}

/// Ny regel eller endring, som et ark
struct MacRuleEditView: View {
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var mail: MailStore
    @Environment(\.dismiss) private var dismiss
    @State private var rule: MailRule
    @State private var folders: [String] = []
    @State private var ranCount: Int?
    let isNew: Bool

    init(rule: MailRule, isNew: Bool) {
        _rule = State(initialValue: rule)
        self.isNew = isNew
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    TextField("Navn på regelen", text: $rule.name)
                    Toggle("På", isOn: $rule.enabled)
                    MacAccountPicker(accountID: $rule.accountID)
                }
                MacConditionsSection(match: $rule.match, conditions: $rule.conditions)
                MacRuleActionsSection(rule: $rule, folders: folders) {
                    if let accountID = rule.accountID { folders = await mail.folders(for: accountID) }
                }
                if let note = rule.note, !note.isEmpty {
                    Section("Hvorfor") { Text(note).foregroundStyle(.secondary) }
                }
                Section {
                    let hits = mail.items.filter { rule.applies(to: $0) }.count
                    LabeledContent(hits == 1 ? "1 e-post i innboksen passer nå" : "\(hits) e-poster i innboksen passer nå") {
                        Button("Kjør regelen nå") { Task { ranCount = await mail.runNow(rule) } }
                            .disabled(hits == 0)
                    }
                    if let ranCount { Text("Ferdig – \(ranCount) e-post(er) behandlet.").font(.footnote) }
                }
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("Avbryt", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(isNew ? "Lag regel" : "Lagre") {
                    if rule.name.isEmpty { rule.name = rule.summary }
                    settings.upsert(rule)
                    Task { await RegelSynk.synk(settings) }
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!rule.conditions.contains { !$0.value.trimmingCharacters(in: .whitespaces).isEmpty })
            }
            .padding()
        }
        .frame(minWidth: 520, minHeight: 560)
    }
}

extension MailRule {
    /// Ny regel for avsenderen av en e-post: «Fra inneholder adressen → Arkiver»
    static func forSender(of item: MailItem) -> MailRule {
        var rule = MailRule()
        rule.accountID = item.accountID
        rule.conditions = [RuleCondition(field: .from, op: .contains, value: item.senderAddress.lowercased())]
        rule.name = "Fra \(item.senderName)"
        return rule
    }
}

// MARK: Byggeklosser (som på iPhone, tilpasset Mac)

struct MacAccountPicker: View {
    @Binding var accountID: UUID?
    @EnvironmentObject var accounts: AccountStore

    var body: some View {
        Picker("Konto", selection: $accountID) {
            Text("Alle kontoer").tag(UUID?.none)
            ForEach(accounts.accounts) { Text($0.label).tag(UUID?.some($0.id)) }
        }
    }
}

struct MacConditionsSection: View {
    @Binding var match: RuleMatch
    @Binding var conditions: [RuleCondition]

    var body: some View {
        Section("Når") {
            if conditions.count > 1 {
                Picker("Må stemme", selection: $match) {
                    ForEach(RuleMatch.allCases) { Text($0.title).tag($0) }
                }
            }
            ForEach($conditions) { $condition in
                HStack {
                    Picker("Felt", selection: $condition.field) {
                        ForEach(RuleField.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    Picker("Hvordan", selection: $condition.op) {
                        ForEach(RuleOperator.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    TextField("Tekst eller adresse", text: $condition.value)
                        .autocorrectionDisabled()
                        .textFieldStyle(.roundedBorder)
                    if conditions.count > 1 {
                        Button {
                            conditions.removeAll { $0.id == condition.id }
                        } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless)
                        .help("Fjern betingelsen")
                    }
                }
            }
            Button {
                conditions.append(RuleCondition())
            } label: {
                Label("Legg til betingelse", systemImage: "plus.circle")
            }
            .buttonStyle(.borderless)
        }
    }
}

struct MacRuleActionsSection: View {
    @Binding var rule: MailRule
    let folders: [String]
    var loadFolders: () async -> Void

    private func binding(_ action: RuleAction) -> Binding<Bool> {
        Binding(
            get: { rule.effectiveActions.contains(action) },
            set: { on in
                var list = rule.effectiveActions.filter { $0 != action }
                if on {
                    if action.removesFromInbox { list.removeAll { $0.removesFromInbox } }
                    list.append(action)
                }
                rule.actions = list
                rule.action = list.first { $0.removesFromInbox } ?? list.first ?? .markRead
            }
        )
    }

    var body: some View {
        Section("Gjør dette") {
            ForEach([RuleAction.archive, .markRead, .silence, .flag, .move, .forward, .trash]) { action in
                Toggle(isOn: binding(action)) {
                    Label(action.title, systemImage: action.icon)
                }
                if action == .move && rule.effectiveActions.contains(.move) {
                    if folders.isEmpty {
                        Button("Hent mappene fra serveren") { Task { await loadFolders() } }
                    } else {
                        Picker("Mappe", selection: $rule.folder) {
                            Text("Velg mappe").tag("")
                            ForEach(folders, id: \.self) { Text($0).tag($0) }
                        }
                    }
                }
                if action == .forward && rule.effectiveActions.contains(.forward) {
                    TextField("Videresend til (e-postadresse)", text: Binding(
                        get: { rule.forwardTo ?? "" }, set: { rule.forwardTo = $0 }))
                        .autocorrectionDisabled()
                }
            }
        }
    }
}
