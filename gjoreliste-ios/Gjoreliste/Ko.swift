import Foundation

// MARK: - Kø for endringer uten nett (30.11.2026)
//
// Alt du gjør i appen (krysse av, utsette, legge til, hurtigknapper, slette) vises med en gang og legges i en kø
// på telefonen. Køen sendes i rekkefølge når det er nett: når appen åpnes, ved hver oppdatering og med en gang
// etter endringen. Den overlever at appen lukkes.
//
// Konflikt med Claude-kjøringene: en endring sender bare feltene du faktisk endret. Har Claude endret andre felt
// (viktighet, hast, tekst, dato) i mellomtiden, blir de stående. Endrer dere samme felt, vinner den som kom sist.

struct VentendeOp: Codable, Identifiable {
    enum Art: String, Codable { case settInn, oppdater, slett }
    var id = UUID()
    var art: Art
    var tabell: String
    var radId: String
    var felter: Data?
    var stempel: Bool?

    static func settInn(_ tabell: String, _ id: String, _ f: [String: Any]) -> VentendeOp {
        VentendeOp(art: .settInn, tabell: tabell, radId: id, felter: try? JSONSerialization.data(withJSONObject: f))
    }
    static func oppdater(_ tabell: String, _ id: String, _ f: [String: Any], stempel: Bool = true) -> VentendeOp {
        VentendeOp(art: .oppdater, tabell: tabell, radId: id, felter: try? JSONSerialization.data(withJSONObject: f), stempel: stempel)
    }
    static func slett(_ tabell: String, _ id: String) -> VentendeOp {
        VentendeOp(art: .slett, tabell: tabell, radId: id)
    }

    var dict: [String: Any] {
        felter.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
    }
}

extension Store {
    /// Sammenligner to JSON-verdier (for å finne feltene som er endret)
    static func lik(_ a: Any?, _ b: Any?) -> Bool {
        let wrap: (Any?) -> Data? = { v in try? JSONSerialization.data(withJSONObject: ["v": v ?? NSNull()], options: [.sortedKeys]) }
        return wrap(a) == wrap(b)
    }

    /// Legger en endring i køen (slår sammen med en ventende oppdatering av samme rad) og sender den i bakgrunnen.
    func iKo(_ op: VentendeOp) async {
        if op.art == .oppdater,
           let i = ko.lastIndex(where: { $0.art != .slett && $0.tabell == op.tabell && $0.radId == op.radId }),
           !(i == 0 && sender) {
            var samlet = ko[i].dict
            op.dict.forEach { samlet[$0.key] = $0.value }
            ko[i].felter = try? JSONSerialization.data(withJSONObject: samlet)
        } else if op.art == .slett, ko.contains(where: { $0.art == .settInn && $0.tabell == op.tabell && $0.radId == op.radId }),
                  !(sender && ko.first?.radId == op.radId) {
            // Laget og slettet uten nett: databasen trenger aldri vite om den
            ko.removeAll { $0.tabell == op.tabell && $0.radId == op.radId }
        } else {
            ko.append(op)
        }
        saveCache()
        // Sendes i bakgrunnen, så appen aldri venter på nettet (Tor 3.12.2026: avkryssing skal lukke med en gang)
        if koTask == nil {
            koTask = Task { [weak self] in
                await self?.sendKo()
                self?.koTask = nil
            }
        }
    }

    /// Venter til en sending som allerede pågår i bakgrunnen er ferdig (før vi henter nytt fra databasen).
    func ventPaKo() async {
        await koTask?.value
    }

    /// Sender køen i rekkefølge. Stopper ved første nettfeil; andre feil hoppes over så køen ikke låser seg.
    func sendKo() async {
        guard !sender else { return }
        sender = true
        defer { sender = false }
        while let op = ko.first {
            do {
                switch op.art {
                case .settInn:
                    do { try await API.shared.insert(op.tabell, op.dict) }
                    catch APIError.http(let code, _) where code == 409 { /* finnes allerede (sendt før nettet falt) */ }
                case .oppdater:
                    try await API.shared.update(op.tabell, id: op.radId, op.dict, stamp: op.stempel ?? true)
                case .slett:
                    try await API.shared.delete(op.tabell, id: op.radId)
                }
                ko.removeAll { $0.id == op.id }
                saveCache()
            } catch APIError.notLoggedIn {
                loggedIn = false; return
            } catch is URLError {
                return   // uten nett: prøves igjen ved neste oppdatering
            } catch {
                ko.removeAll { $0.id == op.id }
                saveCache()
                self.error = "En endring kunne ikke lagres: \(error.localizedDescription)"
            }
        }
    }

    /// Legger endringene som venter, oppå det som er hentet fra databasen, så de ikke forsvinner fra skjermen.
    func medKo(_ fraDb: [TaskRow]) -> [TaskRow] {
        guard ko.contains(where: { $0.tabell == "tasks" }) else { return fraDb }
        var liste = fraDb
        for op in ko where op.tabell == "tasks" {
            switch op.art {
            case .settInn:
                if !liste.contains(where: { $0.id == op.radId }), let lokal = tasks.first(where: { $0.id == op.radId }) { liste.append(lokal) }
            case .slett:
                liste.removeAll { $0.id == op.radId }
            case .oppdater:
                guard let i = liste.firstIndex(where: { $0.id == op.radId }),
                      let data = try? JSONEncoder().encode(liste[i]),
                      var obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                op.dict.forEach { obj[$0.key] = $0.value is NSNull ? nil : $0.value }
                if let ny = try? JSONSerialization.data(withJSONObject: obj), let rad = try? JSONDecoder().decode(TaskRow.self, from: ny) {
                    liste[i] = rad
                }
            }
        }
        return liste
    }

    func medKoChores(_ fraDb: [ChoreEntry]) -> [ChoreEntry] {
        var liste = fraDb
        for op in ko where op.tabell == "chore_log" {
            switch op.art {
            case .settInn: if !liste.contains(where: { $0.id == op.radId }), let lokal = chores.first(where: { $0.id == op.radId }) { liste.insert(lokal, at: 0) }
            case .slett: liste.removeAll { $0.id == op.radId }
            case .oppdater: break
            }
        }
        return liste
    }
}
