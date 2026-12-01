import Foundation

/// «Send til Fiken» (Tor 1.12.2026): fakturaer videresendes med vedleggene til NLF Oslo sin
/// Fiken-adresse (settes i Innstillinger → Fiken). Brev husker hva som er sendt og hva du har sagt
/// ikke er en faktura.
enum Fiken {
    private static let sentKey = "brev.fiken.sendt"
    private static let dismissedKey = "brev.fiken.ikkeFaktura"

    /// Fast nøkkel for e-posten (Message-ID om den finnes, ellers Brevs egen id)
    static func key(_ item: MailItem) -> String { item.info.messageId?.description ?? item.id }

    /// Har PDF-vedlegg og ord som tyder på en faktura i emnet eller starten av teksten
    static func looksLikeInvoice(_ item: MailItem) -> Bool {
        guard !isDismissed(item) else { return false }
        let hasPDF = item.info.parts.contains { part in
            (part.filename?.lowercased().hasSuffix(".pdf") ?? false)
                || part.contentType.lowercased().hasPrefix("application/pdf")
        }
        guard hasPDF else { return false }
        let text = (item.subject + " " + (item.preview ?? "")).lowercased()
        return ["faktura", "invoice", "regning", "kid", "forfall", "betalingsfrist", "kreditnota"]
            .contains { text.contains($0) }
    }

    static func sentDate(_ item: MailItem) -> Date? {
        let all = UserDefaults.standard.dictionary(forKey: sentKey) as? [String: Double] ?? [:]
        return all[key(item)].map(Date.init(timeIntervalSince1970:))
    }

    static func markSent(_ item: MailItem) {
        var all = UserDefaults.standard.dictionary(forKey: sentKey) as? [String: Double] ?? [:]
        all[key(item)] = Date().timeIntervalSince1970
        if all.count > 3000 {
            for k in all.sorted(by: { $0.value < $1.value }).prefix(all.count - 3000).map(\.key) { all[k] = nil }
        }
        UserDefaults.standard.set(all, forKey: sentKey)
    }

    static func isDismissed(_ item: MailItem) -> Bool {
        (UserDefaults.standard.stringArray(forKey: dismissedKey) ?? []).contains(key(item))
    }

    static func dismiss(_ item: MailItem) {
        var list = UserDefaults.standard.stringArray(forKey: dismissedKey) ?? []
        list.append(key(item))
        UserDefaults.standard.set(Array(list.suffix(2000)), forKey: dismissedKey)
    }
}
