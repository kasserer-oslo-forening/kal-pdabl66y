import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Endre navnet på en kontakt og velg hvor det nye navnet skal synkes (Tor 5.12.2026).
/// Åpnes fra adresseforslagene og boblene i skrivevinduet, fra navnene i leseren og fra
/// signaturvarselet. Samme ark på iPhone og Mac.
struct EndreNavnArk: View {
    let adresse: String
    /// Navnet som står i e-posten / forslaget nå
    var navnNå: String?
    /// Navnet i signaturen, hvis det er funnet (foreslås)
    var signaturNavn: String?
    /// Fylles inn i feltet når arket åpnes (f.eks. navnet i signaturen)
    var forslag: String?

    @EnvironmentObject private var accounts: AccountStore
    @Environment(\.dismiss) private var dismiss

    @State private var navn = ""
    @State private var hadde = false
    @State private var tilBrev = true
    @State private var tilKontakter = NavnSynk.tilKontakter
    @State private var tilGoogle: Set<String> = []
    @State private var lagrer = false
    /// Hvordan det gikk per mål (nøkkel: «brev», «kontakter» eller konto-ID)
    @State private var resultat: [String: Utfall] = [:]

    private enum Utfall: Equatable { case ok, feil(String), tillatelse }

    private var googleKontoer: [Account] { accounts.active.filter(\.usesGoogleLogin) }
    private var renset: String { navn.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var ingenMål: Bool { !tilBrev && !tilKontakter && tilGoogle.isEmpty }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(navnNå ?? "Navn", text: $navn)
                        #if os(iOS)
                        .textContentType(.name)
                        #endif
                        .submitLabel(.done)
                        .onSubmit { Task { await lagre() } }
                } header: {
                    Text("Navn")
                } footer: {
                    Text(adresse)
                }

                if navnNå != nil || signaturNavn != nil {
                    Section {
                        if let navnNå {
                            LabeledContent("Navn nå", value: navnNå)
                        }
                        if let signaturNavn {
                            HStack {
                                LabeledContent("I signaturen", value: signaturNavn)
                                if renset != signaturNavn {
                                    Button("Bruk") { navn = signaturNavn }
                                        .buttonStyle(.borderless)
                                }
                            }
                        }
                    } footer: {
                        Text("Navnet i e-posten er det avsenderen (eller adresseboka deres) har skrevet, så det kan være feil.")
                    }
                }

                Section {
                    mål("Brev på iPhone og Mac", ikon: "envelope", nøkkel: "brev", på: $tilBrev)
                    mål("Kontakter (iCloud)", ikon: "person.crop.circle", nøkkel: "kontakter", på: $tilKontakter)
                    ForEach(googleKontoer) { konto in
                        let id = konto.id.uuidString
                        mål("Google-kontakter · \(konto.label)", ikon: "g.circle", nøkkel: id,
                            på: Binding(get: { tilGoogle.contains(id) },
                                        set: { if $0 { tilGoogle.insert(id) } else { tilGoogle.remove(id) } }))
                        if resultat[id] == .tillatelse {
                            Button {
                                Task { await giTillatelse(konto) }
                            } label: {
                                Label("Gi tillatelse til å endre kontakter", systemImage: "key")
                            }
                        }
                    }
                } header: {
                    Text("Synk navnet til")
                } footer: {
                    Text("Valgene huskes til neste gang. Finnes ikke kontakten, lages den.")
                }

                if hadde {
                    Section {
                        Button("Bruk navnet i e-posten igjen i Brev", role: .destructive) {
                            NameBook.set(nil, for: adresse)
                            dismiss()
                        }
                    }
                }
            }
            #if os(macOS)
            .formStyle(.grouped)
            .frame(minWidth: 440, minHeight: 420)
            #endif
            .navigationTitle("Endre navn")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Avbryt") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if lagrer {
                        ProgressView()
                    } else {
                        Button("Lagre") { Task { await lagre() } }
                            .disabled(renset.isEmpty || ingenMål)
                    }
                }
            }
            .onAppear {
                let eget = NameBook.name(for: adresse)
                hadde = eget != nil
                navn = forslag ?? eget ?? navnNå ?? ""
                let lagret = NavnSynk.tilGoogle
                tilGoogle = lagret.map { $0.intersection(googleKontoer.map(\.id.uuidString)) }
                    ?? Set(googleKontoer.map(\.id.uuidString))
            }
        }
    }

    private func mål(_ tittel: String, ikon: String, nøkkel: String, på: Binding<Bool>) -> some View {
        Toggle(isOn: på) {
            VStack(alignment: .leading, spacing: 2) {
                Label(tittel, systemImage: ikon)
                switch resultat[nøkkel] {
                case .ok?:
                    Text("Lagret").font(.caption).foregroundStyle(.green)
                case .feil(let tekst)?:
                    Text(tekst).font(.caption).foregroundStyle(.red)
                case .tillatelse?:
                    Text("Google må gi Brev lov til å endre kontakter").font(.caption).foregroundStyle(.orange)
                case nil:
                    EmptyView()
                }
            }
        }
    }

    // MARK: Lagre

    private func lagre() async {
        let nytt = renset
        guard !nytt.isEmpty, !ingenMål, !lagrer else { return }
        lagrer = true
        defer { lagrer = false }
        NavnSynk.tilKontakter = tilKontakter
        NavnSynk.tilGoogle = tilGoogle
        resultat = [:]

        if tilBrev {
            NameBook.set(nytt, for: adresse)
            resultat["brev"] = .ok
        }
        if tilKontakter {
            do { try await NavnSynk.kontakter(navn: nytt, adresse: adresse); resultat["kontakter"] = .ok }
            catch { resultat["kontakter"] = .feil(error.localizedDescription) }
        }
        for konto in googleKontoer where tilGoogle.contains(konto.id.uuidString) {
            await google(konto, nytt)
        }
        if tilKontakter || !tilGoogle.isEmpty {
            ContactDirectory.shared.oppdaterNavn(nytt, for: adresse)
        }

        let altOK = resultat.values.allSatisfy { $0 == .ok }
        #if os(iOS)
        UINotificationFeedbackGenerator().notificationOccurred(altOK ? .success : .warning)
        #endif
        if altOK { dismiss() }
    }

    private func google(_ konto: Account, _ nytt: String) async {
        let id = konto.id.uuidString
        do {
            try await NavnSynk.google(konto.id, navn: nytt, adresse: adresse)
            resultat[id] = .ok
        } catch NavnSynk.Feil.tillatelse {
            resultat[id] = .tillatelse
        } catch {
            resultat[id] = .feil(MailStore.describe(error))
        }
    }

    /// Ny Google-innlogging med lov til å endre kontakter, så prøves det igjen
    private func giTillatelse(_ konto: Account) async {
        do {
            let r = try await GoogleAuth.signIn(hint: konto.email)
            Keychain.setPassword(r.refreshToken, for: konto.id)
            await GoogleAuth.shared.remember(r, for: konto.id)
            let nytt = renset
            guard !nytt.isEmpty else { return }
            await google(konto, nytt)
            if resultat.values.allSatisfy({ $0 == .ok }) { dismiss() }
        } catch GoogleAuthError.cancelled {
        } catch {
            resultat[konto.id.uuidString] = .feil(MailStore.describe(error))
        }
    }
}
