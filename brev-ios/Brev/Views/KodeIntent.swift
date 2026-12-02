import AppIntents

/// «Send koden til Brev» i Snarveier: tar imot SMS-teksten fra Aritma og legger koden i Fiken-skallet.
/// Brukes i en automatisering (Melding fra «Aritma AS» → Kjør umiddelbart), så koden kommer inn
/// av seg selv, også med «Ikke forstyrr» på (Tor 2.12.2026).
struct SendKodeTilBrev: AppIntent {
    static let title: LocalizedStringResource = "Send koden til Brev"
    static let description = IntentDescription("Legger engangskoden fra en SMS (for eksempel fra Aritma) i Fiken-vinduet i Brev.")
    static let openAppWhenRun = false

    @Parameter(title: "Melding", description: "Hele SMS-teksten eller bare koden")
    var melding: String

    static var parameterSummary: some ParameterSummary {
        Summary("Send koden i \(\.$melding) til Brev")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        if let r = melding.range(of: #"\d{4,8}"#, options: .regularExpression) {
            FikenKode.shared.kode = String(melding[r])
        }
        return .result()
    }
}

struct BrevSnarveier: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: SendKodeTilBrev(),
                    phrases: ["Send koden til \(.applicationName)"],
                    shortTitle: "Send koden til Brev",
                    systemImageName: "number.circle")
    }
}
