@_exported import Felles
import Foundation

/// Kobler Almanakk til den felles koden i felles/ (3.12.2026).
/// Ligger i Services, så både iPhone- og Mac-appen får den.
enum AlmanakkFelles {
    /// Kalles først når appen starter
    static func start() {
        Krasjrapport.start(app: "almanakk")
        GoogleAuth.oppsett = GoogleOppsett(
            // drive.file (2.12.2026): bare filer Almanakk selv lager eller laster opp (møtenotater, vedlegg) – ikke resten av Disk
            scopes: "https://www.googleapis.com/auth/calendar https://www.googleapis.com/auth/drive.file openid email",
            utgattTekst: "Google-innloggingen har gått ut. Gå til Innstillinger → Google-kontoer og logg inn på nytt.",
            refreshToken: { Keychain.password(for: $0) })
    }
}
