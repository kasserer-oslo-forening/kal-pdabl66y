import Foundation
import SwiftMail

/// Hvor det søkes: bare i mappen du står i (som Spark), eller i alle mapper
enum SearchScope: String, Hashable, Sendable {
    case current, all
}

/// Et søk tolket fra fritekst.
///
/// - `ord ord` – alle ordene må finnes (i emne, avsender, mottaker eller tekst)
/// - `"eksakt frase"` – nøyaktig denne teksten
/// - `fra:ola@eksempel.no` eller `fra:Ola` – fra en bestemt person
/// - `til:kari@eksempel.no` – til en bestemt person
/// - `emne:faktura` – bare i emnefeltet
struct MailSearchQuery: Equatable, Sendable {
    var words: [String] = []
    var phrases: [String] = []
    var from: [String] = []
    var to: [String] = []
    var subject: [String] = []

    init(_ text: String) {
        var rest = Substring(text)
        while let start = rest.firstIndex(where: { !$0.isWhitespace }) {
            rest = rest[start...]
            var token: String
            var quoted = false
            // Operator, f.eks. fra:"Ola Nordmann"
            var op: String?
            let space = rest.firstIndex(where: \.isWhitespace) ?? rest.endIndex
            if let colon = rest.firstIndex(of: ":"), colon < space {
                let key = rest[..<colon].lowercased()
                if ["fra", "from", "til", "to", "emne", "subject"].contains(key) {
                    op = key
                    rest = rest[rest.index(after: colon)...]
                }
            }
            if rest.first == "\"" || rest.first == "“" || rest.first == "«" {
                let close: Character = rest.first == "«" ? "»" : (rest.first == "“" ? "”" : "\"")
                let inner = rest.dropFirst()
                if let end = inner.firstIndex(where: { $0 == close || $0 == "\"" }) {
                    token = String(inner[..<end])
                    rest = inner[inner.index(after: end)...]
                } else {
                    token = String(inner)
                    rest = inner[inner.endIndex...]
                }
                quoted = true
            } else {
                let end = rest.firstIndex(where: \.isWhitespace) ?? rest.endIndex
                token = String(rest[..<end])
                rest = rest[end...]
            }
            token = token.trimmingCharacters(in: .whitespaces)
            guard !token.isEmpty else { continue }
            switch op {
            case "fra", "from": from.append(token)
            case "til", "to": to.append(token)
            case "emne", "subject": subject.append(token)
            default: if quoted { phrases.append(token) } else { words.append(token) }
            }
        }
    }

    var isEmpty: Bool { words.isEmpty && phrases.isEmpty && from.isEmpty && to.isEmpty && subject.isEmpty }

    /// Treff i det som allerede er hentet (vises med en gang, før serveren svarer)
    func matches(_ item: MailItem) -> Bool {
        let sender = (item.senderName + " " + item.senderAddress).lowercased()
        let recipients = MailItem.all(item.info.toAddresses).map { ($0.name ?? "") + " " + $0.address }
            .joined(separator: " ").lowercased()
        let everything = [item.subject, sender, recipients, item.preview ?? ""].joined(separator: " ").lowercased()
        for f in from where !sender.contains(f.lowercased()) { return false }
        for t in to where !recipients.contains(t.lowercased()) { return false }
        for s in subject where !item.subject.lowercased().contains(s.lowercased()) { return false }
        for w in words + phrases where !everything.contains(w.lowercased()) { return false }
        return true
    }

    /// Søket slik IMAP-serveren forstår det (TEXT søker i både overskrifter og innhold)
    var criteria: [SearchCriteria] {
        var list: [SearchCriteria] = []
        list += from.map { .from($0) }
        list += to.map { .to($0) }
        list += subject.map { .subject($0) }
        list += (words + phrases).map { .text($0) }
        return list.isEmpty ? [.all] : list
    }
}
