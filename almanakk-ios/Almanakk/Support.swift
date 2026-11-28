import Foundation

/// Feilmeldinger i klartekst.
enum ErrorText {
    static func describe(_ error: Error) -> String {
        if let local = error as? LocalizedError, let text = local.errorDescription { return text }
        return String(describing: error)
    }
}

extension CalendarStore {
    struct Person: Hashable {
        let name: String
        let address: String
    }

    /// Folk fra deltakerlistene i hendelsene som er hentet – brukes som forslag når du inviterer.
    var knownPeople: [Person] {
        var seen = Set<String>()
        var result: [Person] = []
        for events in byDay.values {
            for event in events {
                for a in event.attendees where !a.isSelf {
                    let key = a.email.lowercased()
                    if seen.insert(key).inserted {
                        result.append(Person(name: a.name ?? "", address: a.email))
                    }
                }
            }
        }
        return result.sorted { $0.address < $1.address }
    }
}
