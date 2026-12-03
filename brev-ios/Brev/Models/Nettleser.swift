import Foundation

/// Lenker i e-post åpnes i Brev, så du kan gjøre ting (f.eks. godkjenne en faktura i Fiken)
/// uten å forlate appen (Tor 3.12.2026). Mac: eget vindu med WKWebView; iPhone: Safari-arket (SFSafariViewController).
/// Innloggingen huskes i Brev. «Åpne i Safari» finnes alltid.
enum Nettleser {
    static let nokkel = "brev.lenkerIBrev"

    /// På som standard
    static var iBrev: Bool { UserDefaults.standard.object(forKey: nokkel) as? Bool ?? true }

    /// Nettsider (http/https) åpnes i Brev; mailto:, tel: og annet går til systemet
    static func skalApnesIBrev(_ url: URL) -> Bool {
        guard iBrev, let s = url.scheme?.lowercased() else { return false }
        return s == "http" || s == "https"
    }
}
