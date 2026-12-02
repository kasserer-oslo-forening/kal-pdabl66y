import SwiftUI
import SwiftMail

/// «Lag regel» fra en e-post på Macen, som på iPhone (Tor 2.12.2026): forhåndsutfylt med avsenderen,
/// og Claude ser på e-posten og lignende e-poster og foreslår et mer presist mønster – eller å utvide en regel du har.
struct MacRuleBuilderView: View {
    let item: MailItem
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
    @State private var extending: MailRule?
    @State private var draft: MailRule?
    @State private var visTreff = false

    enum AIState: Equatable { case working, ready, failed(String) }

    init(item: MailItem) {
        self.item = item
        var r = MailRule()
        r.accountID = item.accountID
        r.conditions = [RuleCondition(field: .from, op: .contains, value: item.senderAddress.lowercased())]
        r.actions = [.archive, .markRead, .silence]
        r.action = .archive
        _rule = State(initialValue: r)
    }

    private var loaded: [MailItem] {
        var seen = Set<String>()
        return (mail.items + mail.folderItems.values.flatMap { $0 } + mail.searchResults)
            .filter { seen.insert($0.id).inserted }
    }

    /// Bare innboksen: regler rører aldri Sendt, Arkiv eller søketreff
    private var hits: [MailItem] {
        loaded.filter { $0.folder == "INBOX" && rule.applies(to: $0) }.sorted { $0.date > $1.date }
    }

    private func existingRule(for f: RuleAI.Forslag) -> MailRule? {
        guard let id = f.utvid_regel_id?.trimmingCharacters(in: .whitespaces), !id.isEmpty else { return nil }
        return settings.rules.first { $0.id.uuidString.caseInsensitiveCompare(id) == .orderedSame }
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                claudeSection
                MacConditionsSection(match: $rule.match, conditions: $rule.conditions)
                quickConditions
                MacRuleActionsSection(rule: $rule, folders: folders) {
                    folders = await mail.folders(for: item.accountID)
                }
                Section {
                    let list = hits
                    LabeledContent("Treffer nå") {
                        Button("\(list.count) e-post\(list.count == 1 ? "" : "er")") { visTreff.toggle() }
                            .buttonStyle(.link)
                            .disabled(list.isEmpty)
                    }
                    if visTreff {
                        ForEach(list.prefix(30)) { hit in
                            HStack {
                                Text(hit.senderName).fontWeight(.semibold)
                                Text(hit.subject).lineLimit(1).foregroundStyle(.secondary)
                                Spacer()
                                Text(DateText.list(hit.date)).foregroundStyle(.secondary)
                            }
                            .font(.callout)
                        }
                    }
                    Toggle("Bruk også på disse nå", isOn: $applyToExisting)
                        .disabled(list.isEmpty)
                } footer: {
                    Text("Regelen gjelder all ny e-post som passer, også på iPhone.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section {
                    TextField("Navn på regelen", text: $rule.name)
                    MacAccountPicker(accountID: $rule.accountID)
                }
            }
            .formStyle(.grouped)
            HStack {
                Text(usedSuggestion && extending != nil ? "Utvid regel" : "Lag regel").font(.headline)
                Spacer()
                Button("Avbryt", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Lagre") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!rule.conditions.contains { !$0.value.trimmingCharacters(in: .whitespaces).isEmpty })
            }
            .padding()
        }
        .frame(minWidth: 560, minHeight: 640)
        .task { await askClaude() }
        .task { folders = await mail.folders(for: item.accountID) }
    }

    // MARK: Claude

    @ViewBuilder
    private var claudeSection: some View {
        Section {
            switch ai {
            case .working:
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("Claude undersøker e-posten …").foregroundStyle(.secondary)
                }
            case .ready:
                if let suggestion {
                    let target = existingRule(for: suggestion)
                    VStack(alignment: .leading, spacing: 6) {
                        Label(usedSuggestion ? (target != nil ? "Regelen «\(target!.name)» utvides" : "Forslaget fra Claude er fylt inn")
                              : (target != nil ? "Claude vil utvide «\(target!.name)»" : "Claude har et forslag"),
                              systemImage: usedSuggestion ? "checkmark.circle.fill" : (target != nil ? "arrow.triangle.merge" : "sparkles"))
                            .fontWeight(.semibold)
                        Text(suggestion.forklaring).foregroundStyle(.secondary)
                        if !usedSuggestion {
                            Button("Bruk forslaget") { bruk(suggestion, target: target) }
                                .buttonStyle(.borderedProminent)
                        }
                        if usedSuggestion, let old = extending {
                            let lost = loaded.filter { old.applies(to: $0) && !rule.applies(to: $0) }
                            if !lost.isEmpty {
                                Label("Fanger ikke lenger \(lost.count) e-post\(lost.count == 1 ? "" : "er") som regelen tok før. Sjekk betingelsene.",
                                      systemImage: "exclamationmark.triangle.fill")
                                    .font(.footnote).foregroundStyle(.orange)
                            }
                        }
                        if usedSuggestion, extending != nil, let draft {
                            Button("Lag heller en ny regel") {
                                rule = draft
                                extending = nil
                                usedSuggestion = false
                                self.suggestion = nil
                                ai = .failed("Lager en ny regel i stedet.")
                            }
                        }
                    }
                }
            case .failed(let message):
                Label(message, systemImage: "sparkles").font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private func bruk(_ suggestion: RuleAI.Forslag, target: MailRule?) {
        draft = rule
        if let target {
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

    private func askClaude() async {
        let text: String = await {
            guard let m = try? await mail.message(for: item) else { return item.preview ?? "" }
            return m.textBody ?? m.htmlBody.map(HTMLText.plain) ?? ""
        }()
        let domain = item.senderAddress.split(separator: "@").last.map { "@" + $0.lowercased() } ?? ""
        var seen = Set<String>()
        let similar = loaded
            .filter { $0.id != item.id && !domain.isEmpty && $0.senderAddress.lowercased().hasSuffix(domain) }
            .filter { seen.insert($0.id).inserted }
            .sorted { $0.date > $1.date }
        let existing = settings.rules.filter { $0.accountID == nil || $0.accountID == item.accountID }.map { r in
            (rule: r, examples: Array(loaded.filter { r.applies(to: $0) }.prefix(5).map { "\($0.senderName): \($0.subject)" }))
        }
        do {
            suggestion = try await RuleAI.suggest(for: item, text: text, similar: Array(similar.prefix(40)),
                                                  folders: folders, rules: existing)
            ai = .ready
        } catch {
            ai = .failed(error.localizedDescription)
        }
    }

    // MARK: Raske betingelser

    private var quickConditions: some View {
        Section("Legg til fra e-posten") {
            let domain = item.senderAddress.split(separator: "@").last.map { "@" + $0.lowercased() } ?? ""
            if !domain.isEmpty {
                Button { replaceFrom(with: domain) } label: { Label("Hele domenet \(domain)", systemImage: "globe") }
                    .buttonStyle(.link)
            }
            if !item.subject.isEmpty {
                Button {
                    rule.conditions.append(RuleCondition(field: .subject, op: .contains, value: item.subject))
                    rule.match = .all
                } label: { Label("Emnet «\(item.subject)»", systemImage: "textformat").lineLimit(1) }
                    .buttonStyle(.link)
            }
            if let me = MailItem.all(item.info.toAddresses).first?.address {
                Button {
                    rule.conditions.append(RuleCondition(field: .to, op: .contains, value: me.lowercased()))
                    rule.match = .all
                } label: { Label("Sendt til \(me)", systemImage: "person").lineLimit(1) }
                    .buttonStyle(.link)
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

    private func save() {
        if rule.name.isEmpty { rule.name = rule.summary }
        let toRun = applyToExisting ? hits : []
        let saved = rule
        settings.upsert(saved)
        mail.applyNewRule(saved, to: toRun)
        Task { await RegelSynk.synk(settings) }
        dismiss()
    }
}
