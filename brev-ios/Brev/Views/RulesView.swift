import SwiftUI

// MARK: Lister

struct RulesListView: View {
    @EnvironmentObject var settings: SettingsStore
    @State private var editing: MailRule?

    var body: some View {
        List {
            Section {
                ForEach($settings.rules) { $rule in
                    NavigationLink {
                        RuleEditView(rule: rule, isNew: false)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(rule.name.isEmpty ? "Uten navn" : rule.name)
                                Text(rule.summary).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            }
                            Spacer()
                            Toggle("", isOn: $rule.enabled).labelsHidden()
                        }
                    }
                }
                .onDelete { settings.rules.remove(atOffsets: $0) }
                .onMove { settings.rules.move(fromOffsets: $0, toOffset: $1) }
            } footer: {
                Text("Reglene kjøres hver gang innboksen oppdateres, ovenfra og ned. Den første regelen som passer, gjelder.")
            }
        }
        .overlay {
            if settings.rules.isEmpty {
                ContentUnavailableView("Ingen regler", systemImage: "wand.and.stars",
                                       description: Text("F.eks. «Fra inneholder nyhetsbrev → Arkiver»."))
            }
        }
        .navigationTitle("Regler")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { editing = MailRule() } label: { Image(systemName: "plus") }
            }
        }
        .sheet(item: $editing) { rule in
            NavigationStack { RuleEditView(rule: rule, isNew: true) }
        }
    }
}

struct FiltersListView: View {
    @EnvironmentObject var settings: SettingsStore
    @State private var editing: SmartFilter?

    var body: some View {
        List {
            Section {
                ForEach(settings.filters) { filter in
                    NavigationLink {
                        FilterEditView(filter: filter, isNew: false)
                    } label: {
                        Label(filter.name.isEmpty ? "Uten navn" : filter.name, systemImage: filter.icon)
                    }
                }
                .onDelete { settings.filters.remove(atOffsets: $0) }
                .onMove { settings.filters.move(fromOffsets: $0, toOffset: $1) }
            } footer: {
                Text("Filtre er egne postkasser som henter fra alle innboksene. Du finner dem i menyen øverst til venstre i innboksen.")
            }
        }
        .overlay {
            if settings.filters.isEmpty {
                ContentUnavailableView("Ingen filtre", systemImage: "line.3.horizontal.decrease.circle",
                                       description: Text("F.eks. «Foreningen»: alt fra foreningens adresser."))
            }
        }
        .navigationTitle("Filtre")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { editing = SmartFilter() } label: { Image(systemName: "plus") }
            }
        }
        .sheet(item: $editing) { filter in
            NavigationStack { FilterEditView(filter: filter, isNew: true) }
        }
    }
}

// MARK: Redigering

struct RuleEditView: View {
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var accounts: AccountStore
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
        Form {
            Section {
                TextField("Navn på regelen", text: $rule.name)
                Toggle("På", isOn: $rule.enabled)
                AccountPicker(accountID: $rule.accountID)
            }

            ConditionsSection(match: $rule.match, conditions: $rule.conditions)

            Section("Gjør dette") {
                Picker("Handling", selection: $rule.action) {
                    ForEach(RuleAction.allCases) { Label($0.title, systemImage: $0.icon).tag($0) }
                }
                if rule.action == .move {
                    TextField("Mappe", text: $rule.folder)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if let accountID = rule.accountID {
                        if folders.isEmpty {
                            Button("Hent mappene fra serveren") {
                                Task { folders = await mail.folders(for: accountID) }
                            }
                        } else {
                            Picker("Velg mappe", selection: $rule.folder) {
                                Text("–").tag("")
                                ForEach(folders, id: \.self) { Text($0).tag($0) }
                            }
                        }
                    } else {
                        Text("Velg én konto over for å flytte – mappene er forskjellige på hver konto.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }

            Section {
                let hits = mail.items.filter { rule.applies(to: $0) }.count
                Text(hits == 1 ? "1 e-post i innboksen passer nå" : "\(hits) e-poster i innboksen passer nå")
                    .foregroundStyle(.secondary)
                Button("Kjør regelen nå") {
                    Task { ranCount = await mail.runNow(rule) }
                }
                .disabled(hits == 0)
                if let ranCount { Text("Ferdig – \(ranCount) e-post(er) behandlet.").font(.footnote) }
            }
        }
        .navigationTitle(isNew ? "Ny regel" : (rule.name.isEmpty ? "Regel" : rule.name))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if isNew {
                ToolbarItem(placement: .cancellationAction) { Button("Avbryt") { dismiss() } }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Lagre") {
                    if rule.name.isEmpty { rule.name = rule.summary }
                    settings.upsert(rule)
                    dismiss()
                }
            }
        }
    }
}

struct FilterEditView: View {
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var mail: MailStore
    @Environment(\.dismiss) private var dismiss
    @State private var filter: SmartFilter
    let isNew: Bool

    init(filter: SmartFilter, isNew: Bool) {
        _filter = State(initialValue: filter)
        self.isNew = isNew
    }

    var body: some View {
        Form {
            Section {
                TextField("Navn (f.eks. Foreningen)", text: $filter.name)
                Picker("Ikon", selection: $filter.icon) {
                    ForEach(SmartFilter.icons, id: \.self) { Image(systemName: $0).tag($0) }
                }
                AccountPicker(accountID: $filter.accountID)
                Toggle("Bare uleste", isOn: $filter.onlyUnread)
                Toggle("Bare flaggede", isOn: $filter.onlyFlagged)
            }

            ConditionsSection(match: $filter.match, conditions: $filter.conditions)

            Section {
                let hits = mail.items.filter { filter.includes($0) }.count
                Text(hits == 1 ? "1 e-post passer nå" : "\(hits) e-poster passer nå")
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle(isNew ? "Nytt filter" : (filter.name.isEmpty ? "Filter" : filter.name))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if isNew {
                ToolbarItem(placement: .cancellationAction) { Button("Avbryt") { dismiss() } }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Lagre") {
                    if filter.name.isEmpty { filter.name = "Filter" }
                    settings.upsert(filter)
                    if isNew { mail.scope = .filter(filter.id) }
                    dismiss()
                }
            }
        }
    }
}

// MARK: Byggeklosser

struct AccountPicker: View {
    @Binding var accountID: UUID?
    @EnvironmentObject var accounts: AccountStore

    var body: some View {
        Picker("Konto", selection: $accountID) {
            Text("Alle kontoer").tag(UUID?.none)
            ForEach(accounts.accounts) { Text($0.label).tag(UUID?.some($0.id)) }
        }
    }
}

struct ConditionsSection: View {
    @Binding var match: RuleMatch
    @Binding var conditions: [RuleCondition]

    var body: some View {
        Section {
            if conditions.count > 1 {
                Picker("Må stemme", selection: $match) {
                    ForEach(RuleMatch.allCases) { Text($0.title).tag($0) }
                }
            }
            ForEach($conditions) { $condition in
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Picker("Felt", selection: $condition.field) {
                            ForEach(RuleField.allCases) { Text($0.title).tag($0) }
                        }
                        .labelsHidden()
                        Picker("Hvordan", selection: $condition.op) {
                            ForEach(RuleOperator.allCases) { Text($0.title).tag($0) }
                        }
                        .labelsHidden()
                    }
                    TextField("Tekst eller adresse", text: $condition.value)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .textFieldStyle(.roundedBorder)
                }
                .padding(.vertical, 4)
            }
            .onDelete { conditions.remove(atOffsets: $0) }
            Button {
                conditions.append(RuleCondition())
            } label: {
                Label("Legg til betingelse", systemImage: "plus.circle")
            }
        } header: {
            Text("Når")
        } footer: {
            Text("Sveip en betingelse mot venstre for å fjerne den.")
        }
    }
}
