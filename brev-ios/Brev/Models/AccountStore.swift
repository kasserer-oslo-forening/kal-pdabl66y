import Foundation

@MainActor
final class AccountStore: ObservableObject {
    @Published private(set) var accounts: [Account] = []
    private let key = "brev.accounts"

    init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let saved = try? JSONDecoder().decode([Account].self, from: data) {
            accounts = saved
        }
    }

    /// Kontoene som ikke er pauset (de som hentes og vises)
    var active: [Account] { accounts.filter { !$0.isPaused } }
    /// Aktive kontoer med innboks som vises
    var inboxAccounts: [Account] { active.filter { !$0.inboxHidden } }

    /// Kontoen det faktisk skal sendes fra når man skriver «fra» denne kontoen
    func sendingAccount(for id: UUID?) -> Account? {
        guard let id, let acc = account(id) else { return active.first }
        if let via = acc.sendFromID, let target = account(via), !target.isPaused { return target }
        return acc
    }

    func setPaused(_ id: UUID, _ paused: Bool) {
        guard var acc = account(id) else { return }
        acc.paused = paused ? true : nil
        upsert(acc)
    }

    func account(_ id: UUID) -> Account? {
        accounts.first { $0.id == id }
    }

    func upsert(_ account: Account) {
        if let i = accounts.firstIndex(where: { $0.id == account.id }) {
            accounts[i] = account
        } else {
            accounts.append(account)
        }
        save()
    }

    func delete(_ account: Account) {
        accounts.removeAll { $0.id == account.id }
        Keychain.deletePassword(for: account.id)
        save()
    }

    func move(from source: IndexSet, to destination: Int) {
        accounts.move(fromOffsets: source, toOffset: destination)
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(accounts) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}
