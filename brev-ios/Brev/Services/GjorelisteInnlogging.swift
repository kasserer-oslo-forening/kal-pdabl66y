import Foundation
import SwiftUI

/// Innlogging i gjørelista (Supabase) med Tors vanlige e-post og passord, som de andre appene (01.12.2026).
/// Erstatter den felles nøkkelen BREV_TOKEN som var bakt inn i appen. Hver enhet (iPhone, Mac) logger inn én gang;
/// innloggingen lagres bare i nøkkelringen på denne enheten (ikke synket, fordi Supabase bytter nøkkel ved hver fornying).
enum GjorelisteInnlogging {
    /// Selve innloggingen ligger i felles/Sources/Felles/Supabase.swift (3.12.2026); oppføringen i nøkkelringen er den samme som før
    private static let lagret = LagretInnlogging(tjeneste: "no.sparhell.brev.gjoreliste", konto: "gjoreliste-okt")

    static var innloggetSom: String? { lagret.innloggetSom }

    static func loggInn(epost: String, passord: String) async throws {
        try await lagret.loggInn(epost: epost, passord: passord)
    }

    static func loggUt() { lagret.loggUt() }

    /// Gyldig tilgangsnøkkel, fornyet ved behov. nil = ikke logget inn.
    static func tilgang() async -> String? { await lagret.tilgang() }
}

/// Skjema for innlogging i gjørelista (Innstillinger → Gjøremål på iPhone, Innstillinger → Generelt på Mac)
struct GjorelisteInnloggingView: View {
    @State private var epost = ""
    @State private var passord = ""
    @State private var feil: String?
    @State private var jobber = false
    @State private var som = GjorelisteInnlogging.innloggetSom

    var body: some View {
        Form {
            if let som {
                Section {
                    LabeledContent("Logget inn som", value: som)
                    Button("Logg ut", role: .destructive) { GjorelisteInnlogging.loggUt(); self.som = nil }
                } footer: {
                    Text("Brev lager gjøremål og henter forslag med innloggingen din. Den ligger bare i nøkkelringen på denne enheten.")
                }
            } else {
                Section {
                    TextField("E-post", text: $epost)
                        .textContentType(.username)
                        #if os(iOS)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        #endif
                        .autocorrectionDisabled()
                    SecureField("Passord", text: $passord)
                        .textContentType(.password)
                    Button {
                        Task {
                            jobber = true; feil = nil
                            do { try await GjorelisteInnlogging.loggInn(epost: epost, passord: passord); som = GjorelisteInnlogging.innloggetSom ?? epost; passord = "" }
                            catch { feil = error.localizedDescription }
                            jobber = false
                        }
                    } label: {
                        if jobber { ProgressView() } else { Text("Logg inn") }
                    }
                    .disabled(jobber || epost.isEmpty || passord.isEmpty)
                    if let feil { Text(feil).foregroundStyle(.red) }
                } footer: {
                    Text("Samme e-post og passord som i Gjøreliste. Gjøres én gang på hver enhet.")
                }
            }
        }
        .navigationTitle("Gjøreliste")
    }
}
