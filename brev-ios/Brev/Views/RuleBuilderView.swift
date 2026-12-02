import SwiftUI
import SwiftMail

/// «Lag regel» fra en åpen e-post, som «Filtrer meldinger som dette» i Gmail.
/// Forhåndsutfylt med avsenderen, og Claude ser på e-posten og lignende e-poster samtidig og
/// foreslår et mer presist mønster («Claude undersøker …» → «Claude har et forslag»).
struct RuleBuilderView: View {
    let item: MailItem
    /// Kalles når regelen er lagret. true = e-posten du leser er tatt ut av innboksen (gå tilbake)
    var onSaved: (Bool) -> Void = { _ in }
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var accounts: AccountStore
    @EnvironmentObject var mail: MailStore
    @Environment(\.dismiss) private var dismiss

    @State private var rule: MailRule
    @State private var folders: [String] = []
    @State private var applyToExisting = true
    @State private var ai: AIState = .working
    @State private var suggestion: RuleAI.Forslag?
    @State private var usedSuggestion = false
    /// Regelen Claude vil utvide (i stedet for å lage en ny), slik den var før
    @State private var extending: MailRule?
    /// Utkastet til ny regel, så du kan gå tilbake til det
    @State private var draft: MailRule?

    enum AIState: Equatable { case working, ready, failed(String) }

    init(item: MailItem, onSaved: @escaping (Bool) -> Void = { _ in }) {
        self.item = item
        self.onSaved = onSaved
        var r = MailRule()
        r.accountID = item.accountID
        r.conditions = [RuleCondition(field: .from, op: .contains, value: item.senderAddress.lowercased())]
        r.actions = [.archive, .markRead, .silence]
        r.action = .archive
        _rule = State(initialValue: r)
    }

    /// All e-post som er lastet (innboks, mapper og søk), uten dubletter
    private var loaded: [MailItem] {
        var seen = Set<String>()
        return (mail.items + mail.folderItems.values.flatMap { $0 } + mail.searchResults)
            .filter { seen.insert($0.id).inserted }
    }

    /// E-post som passer regelen nå – bare i innboksen. Regler gjelder innboksen; Sendt, Arkiv og søketreff
    /// skal aldri røres (2.12.2026: gamle sendte e-poster fra 2012 havnet i innboks-lista)
    private var hits: [MailItem] {
        loaded.filter { $0.folder == "INBOX" && rule.applies(to: $0) }.sorted { $0.date > $1.date }
    }

    /// Regelen Claude vil utvide, hvis den finnes
    private func existingRule(for f: RuleAI.Forslag) -> MailRule? {
        guard let id = f.utvid_regel_id?.trimmingCharacters(in: .whitespaces), !id.isEmpty else { return nil }
        return settings.rules.first { $0.id.uuidString.caseInsensitiveCompare(id) == .orderedSame }
    }

    var body: some View {
        NavigationStack {
            Form {
                claudeSection

                ConditionsSection(match: $rule.match, conditions: $rule.conditions)
                quickConditions

                RuleActionsSection(rule: $rule, folders: folders) {
                    folders = await mail.folders(for: item.accountID)
                }

                Section {
                    let list = hits
                    NavigationLink {
                        List(list) { hit in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(hit.senderName).font(.subheadline.weight(.semibold))
                                Text(hit.subject).font(.subheadline).lineLimit(1)
                                Text(DateText.list(hit.date)).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .navigationTitle("Treffer \(list.count)")
                    } label: {
                        LabeledContent("Treffer nå", value: "\(list.count) e-post\(list.count == 1 ? "" : "er")")
                    }
                    Toggle("Bruk også på disse nå", isOn: $applyToExisting)
                        .disabled(list.isEmpty)
                } footer: {
                    Text("Regelen gjelder all ny e-post som passer. Den kjører i appen, og med ekte push slipper du varsel for det den stilner.")
                }

                Section {
                    TextField("Navn på regelen", text: $rule.name)
                    AccountPicker(accountID: $rule.accountID)
                }
            }
            .navigationTitle(usedSuggestion && extending != nil ? "Utvid regel" : "Lag regel")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Avbryt") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Lagre") { save() }
                        .disabled(!rule.conditions.contains { !$0.value.trimmingCharacters(in: .whitespaces).isEmpty })
                }
            }
            .task { await askClaude() }
            .task { folders = await mail.folders(for: item.accountID) }
            .sensoryFeedback(.success, trigger: usedSuggestion)
        }
    }

    // MARK: Claude

    @ViewBuilder
    private var claudeSection: some View {
        Section {
            switch ai {
            case .working:
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Claude undersøker e-posten …").foregroundStyle(.secondary)
                }
            case .ready:
                if let suggestion {
                    let target = existingRule(for: suggestion)
                    Button {
                        withAnimation(.snappy) {
                            draft = rule
                            if let target {
                                // Utvid regelen du har: samme id, konto og handlinger, nye betingelser
                                extending = target
                                rule = target
                                rule.apply(suggestion)
                                rule.actions = target.actions
                                rule.action = target.action
                                rule.folder = target.folder
                                rule.hasAttachment = target.hasAttachment
                                rule.forwardTo = target.forwardTo
                            } else {
                                let account = rule.accountID
                                rule.apply(suggestion)
                                rule.accountID = account
                            }
                            usedSuggestion = true
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Label(usedSuggestion ? (target != nil ? "Regelen «\(target!.name)» utvides" : "Forslaget fra Claude er fylt inn")
                                  : (target != nil ? "Claude vil utvide «\(target!.name)»" : "Claude har et forslag"),
                                  systemImage: usedSuggestion ? "checkmark.circle.fill" : (target != nil ? "arrow.triangle.merge" : "sparkles"))
                                .font(.body.weight(.semibold))
                            Text(suggestion.forklaring)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.leading)
                            if !usedSuggestion {
                                Text("Trykk for å fylle ut regelen")
                                    .font(.caption)
                                    .foregroundStyle(Theme.accent)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .buttonStyle(.plain)
                    .disabled(usedSuggestion)

                    if usedSuggestion, let old = extending {
                        // Sikkerhetssjekk: tar den utvidede regelen fortsatt det den tok før?
                        let lost = loaded.filter { old.applies(to: $0) && !rule.applies(to: $0) }
                        if !lost.isEmpty {
                            Label("Fanger ikke lenger \(lost.count) e-post\(lost.count == 1 ? "" : "er") som regelen tok før. Sjekk betingelsene.",
                                  systemImage: "exclamationmark.triangle.fill")
                                .font(.footnote)
                                .foregroundStyle(.orange)
                        }
                    }
                    if usedSuggestion, extending != nil, let draft {
                        Button {
                            withAnimation(.snappy) {
                                rule = draft
                                extending = nil
                                usedSuggestion = false
                                self.suggestion = nil
                                ai = .failed("Lager en ny regel i stedet.")
                            }
                        } label: {
                            Label("Lag heller en ny regel", systemImage: "plus.circle")
                        }
                    }
                }
            case .failed(let message):
                Label(message, systemImage: "sparkles")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func askClaude() async {
        // Teksten (lagret på telefonen om mulig) og lignende e-poster fra samme avsender eller domene
        let text: String = await {
            guard let m = try? await mail.message(for: item) else { return item.preview ?? "" }
            return m.textBody ?? m.htmlBody.map(HTMLText.plain) ?? ""
        }()
        let domain = item.senderAddress.split(separator: "@").last.map { "@" + $0.lowercased() } ?? ""
        var seen = Set<String>()
        let similar = (mail.items + mail.folderItems.values.flatMap { $0 } + mail.searchResults)
            .filter { $0.id != item.id && !domain.isEmpty && $0.senderAddress.lowercased().hasSuffix(domain) }
            .filter { seen.insert($0.id).inserted }
            .sorted { $0.date > $1.date }
        // Reglene du har, med noen e-poster hver fanger, så Claude kan utvide en av dem
        let existing = settings.rules.filter { $0.accountID == nil || $0.accountID == item.accountID }.map { r in
            (rule: r, examples: Array(loaded.filter { r.applies(to: $0) }.prefix(5).map { "\($0.senderName): \($0.subject)" }))
        }
        do {
            suggestion = try await RuleAI.suggest(for: item, text: text, similar: Array(similar.prefix(40)),
                                                  folders: folders, rules: existing)
            withAnimation(.snappy) { ai = .ready }
        } catch {
            withAnimation(.snappy) { ai = .failed(error.localizedDescription) }
        }
    }

    // MARK: Raske betingelser fra e-posten

    private var quickConditions: some View {
        Section("Legg til fra e-posten") {
            let domain = item.senderAddress.split(separator: "@").last.map { "@" + $0.lowercased() } ?? ""
            if !domain.isEmpty {
                Button {
                    replaceFrom(with: domain)
                } label: {
                    Label("Hele domenet \(domain)", systemImage: "globe")
                }
            }
            if !item.subject.isEmpty {
                Button {
                    rule.conditions.append(RuleCondition(field: .subject, op: .contains, value: item.subject))
                    rule.match = .all
                } label: {
                    Label("Emnet «\(item.subject)»", systemImage: "textformat")
                        .lineLimit(1)
                }
            }
            if let me = MailItem.all(item.info.toAddresses).first?.address {
                Button {
                    rule.conditions.append(RuleCondition(field: .to, op: .contains, value: me.lowercased()))
                    rule.match = .all
                } label: {
                    Label("Sendt til \(me)", systemImage: "person")
                        .lineLimit(1)
                }
            }
            Toggle(isOn: Binding(get: { rule.hasAttachment == true }, set: { rule.hasAttachment = $0 ? true : nil })) {
                Label("Bare med vedlegg", systemImage: "paperclip")
            }
        }
    }

    private func replaceFrom(with value: String) {
        if let i = rule.conditions.firstIndex(where: { $0.field == .from }) {
            rule.conditions[i].value = value
            rule.conditions[i].op = .contains
        } else {
            rule.conditions.insert(RuleCondition(field: .from, op: .contains, value: value), at: 0)
        }
    }

    // MARK: Lagre

    private func save() {
        if rule.name.isEmpty { rule.name = rule.summary }
        let toRun = applyToExisting ? hits : []
        let saved = rule
        settings.upsert(saved)
        // Treffene skjules med en gang og tas i bakgrunnen; du er tilbake i innboksen før serveren er ferdig
        mail.applyNewRule(saved, to: toRun)
        let leaves = saved.effectiveActions.contains { $0.removesFromInbox } && toRun.contains { $0.id == item.id }
        onSaved(leaves)
        Task {
            if EktePush.shared.aktiv {
                await EktePush.shared.oppstart(accounts: accounts, settings: settings, tving: true)
            }
        }
        dismiss()
    }
}

/// Hva regelen gjør – flere valg på én gang, som Gmails filtre.
struct RuleActionsSection: View {
    @Binding var rule: MailRule
    let folders: [String]
    var loadFolders: () async -> Void

    private func binding(_ action: RuleAction) -> Binding<Bool> {
        Binding(
            get: { rule.effectiveActions.contains(action) },
            set: { on in
                var list = rule.effectiveActions.filter { $0 != action }
                if on {
                    // Bare én av arkiver/slett/flytt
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
                .tint(action == .trash ? .red : Theme.accent)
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
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
            }
        }
    }
}
