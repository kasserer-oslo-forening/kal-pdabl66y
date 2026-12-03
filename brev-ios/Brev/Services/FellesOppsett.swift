@_exported import Felles
import Foundation

/// Kobler Brev til den felles koden i felles/ (3.12.2026).
/// Ligger i Services, så både iPhone- og Mac-appen får den.
enum BrevFelles {
    /// Kalles først når appen starter
    static func start() {
        Krasjrapport.start(app: "brev")
        GoogleAuth.oppsett = GoogleOppsett(
            scopes: "https://mail.google.com/ https://www.googleapis.com/auth/calendar https://www.googleapis.com/auth/contacts.readonly https://www.googleapis.com/auth/contacts.other.readonly openid email",
            utgattTekst: "Google-innloggingen har gått ut. Gå til Innstillinger → Gmail og trykk «Logg inn med Google».",
            refreshToken: { Keychain.password(for: $0) })
    }
}
