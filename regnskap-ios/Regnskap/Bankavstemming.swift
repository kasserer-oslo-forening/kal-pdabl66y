import SwiftUI
import MessageUI

// MARK: Kontroll mot banksaldo (designskissen, Tor 5.12.2026: «Lag de to også»)
// Saldoen i Fiken ved slutten av måneden (Fikens API, edge «saldo») + linjer som ikke er ført ennå
// = det banken skal vise. Tor skriver inn saldoen fra nettbanken, og appen sier om det stemmer.

/// Siste dag i en måned («yyyy-MM» → «yyyy-MM-dd»)
func sisteDag(_ ym: String) -> String {
    guard let d = dag(ym + "-01"),
          let neste = Calendar.current.date(byAdding: .month, value: 1, to: d),
          let siste = Calendar.current.date(byAdding: .day, value: -1, to: neste) else { return ym + "-28" }
    let k = Calendar.current.dateComponents([.year, .month, .day], from: siste)
    return String(format: "%04d-%02d-%02d", k.year ?? 0, k.month ?? 0, k.day ?? 0)
}

struct BankavstemmingRad: View {
    let ym: String
    @EnvironmentObject var m: SuperforingModell
    @State private var fiken: Double?
    @State private var feil: String?
    @State private var bankTekst = ""
    @FocusState private var fokus: Bool

    private var dato: String { sisteDag(ym) }
    private var nokkel: String { "regnskap.banksaldo.\(m.valgt?.kontokode ?? "").\(ym)" }
    /// Banklinjer til og med datoen som ikke er i regnskapet ennå (også ignorerte)
    private var ufort: [Banklinje] { m.linjer.filter { $0.dato <= dato } }
    private var forventet: Double? { fiken.map { $0 + ufort.reduce(0) { $0 + $1.belop } } }
    private var bank: Double? {
        Double(bankTekst.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "\u{00a0}", with: "")
            .replacingOccurrences(of: ",", with: "."))
    }

    var body: some View {
        Group {
            if let fiken {
                LabeledContent("Saldo i Fiken \(datoTekst(dato))") { Text(kr(fiken)).monospacedDigit() }
                if !ufort.isEmpty {
                    LabeledContent("Ikke ført ennå (\(ufort.count))") {
                        Text(kr(ufort.reduce(0) { $0 + $1.belop })).monospacedDigit()
                    }
                    LabeledContent("Skal stå i banken") { Text(kr(forventet)).monospacedDigit().bold() }
                }
                HStack {
                    Text("Saldo i nettbanken")
                    TextField("0,00", text: $bankTekst)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .monospacedDigit()
                        .focused($fokus)
                        .onChange(of: bankTekst) { _, ny in UserDefaults.standard.set(ny, forKey: nokkel) }
                }
                if let bank, let forventet {
                    let avvik = bank - forventet
                    if abs(avvik) < 0.005 {
                        Label("Stemmer med banken", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    } else {
                        Label("Avvik \(kr(avvik)) – noe er ført feil eller mangler", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                }
            } else if let feil {
                Text(feil).foregroundStyle(.red)
            } else {
                HStack { ProgressView(); Text("Henter saldoen i Fiken …").foregroundStyle(.secondary) }
            }
        }
        .task(id: "\(ym)\(m.valgt?.kontokode ?? "")") { await hent() }
        .toolbar {
            if fokus {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Ferdig") { fokus = false }
                }
            }
        }
    }

    private func hent() async {
        bankTekst = UserDefaults.standard.string(forKey: nokkel) ?? ""
        guard let konto = m.valgt?.kontokode, !konto.isEmpty else { feil = "Velg bankkonto"; return }
        do {
            let (data, _) = try await API.funksjon("saldo", ["kontokode": konto, "dato": dato], timeout: 30)
            struct Svar: Decodable { let saldo: Double?; let feil: String? }
            let s = try JSONDecoder().decode(Svar.self, from: data)
            if let v = s.saldo { fiken = v } else { feil = s.feil ?? "Fikk ingen saldo fra Fiken" }
        } catch {
            feil = error.localizedDescription
        }
    }
}

/// Alle månedene i året til og med den siste som er ført
struct BankavstemmingView: View {
    @EnvironmentObject var m: SuperforingModell

    private var maaneder: [String] {
        let iDag = String(idagTekst().prefix(7))
        let grense = m.eldsteMaaned ?? iDag
        let aar = String(grense.prefix(4))
        return (1...12).map { "\(aar)-" + String(format: "%02d", $0) }.filter { $0 < grense }.reversed()
    }

    var body: some View {
        List {
            if maaneder.isEmpty {
                ContentUnavailableView("Ingen ferdige måneder i år ennå", systemImage: "building.columns")
            }
            ForEach(maaneder, id: \.self) { ym in
                Section(maanedTekst(ym).capitalized) { BankavstemmingRad(ym: ym) }
            }
        }
        .navigationTitle("Kontroll mot banksaldo")
        .navigationSubtitle(m.valgt?.navn ?? "")
        .scrollDismissesKeyboard(.interactively)
    }
}

// MARK: Be om kvittering (designskissen). Appen skriver e-posten, Tor ser den og trykker Send selv.

struct KvitteringForesporsel: Identifiable {
    let id = UUID()
    let til: String?
    let emne: String
    let tekst: String

    static func lag(_ l: Banklinje, mottaker: String?, epost: String?) -> KvitteringForesporsel {
        let belop = kr(abs(l.belop))
        let hvem = mottaker.map { " til \($0)" } ?? ""
        return KvitteringForesporsel(
            til: epost,
            emne: "Kvittering for \(belop) \(datoTekst(l.dato))",
            tekst: """
            Hei!

            Jeg mangler kvittering for en betaling på \(belop)\(hvem) \(datoTekst(l.dato)) («\(l.tekst)»). \
            Kan du sende den til meg som svar på denne e-posten? Et bilde med mobilen holder.

            Hilsen
            Tor Sparhell
            Kasserer, Lokomotivpersonalets Forening Oslo
            """)
    }
}

/// E-postvinduet fra systemet (som i Mail). Ingenting sendes før Tor trykker Send.
struct EpostSkriver: UIViewControllerRepresentable {
    let f: KvitteringForesporsel
    var ferdig: () -> Void

    func makeUIViewController(context: Context) -> MFMailComposeViewController {
        let c = MFMailComposeViewController()
        c.mailComposeDelegate = context.coordinator
        if let til = f.til { c.setToRecipients([til]) }
        c.setSubject(f.emne)
        c.setMessageBody(f.tekst, isHTML: false)
        return c
    }
    func updateUIViewController(_ c: MFMailComposeViewController, context: Context) {}
    func makeCoordinator() -> Koordinator { Koordinator(ferdig: ferdig) }

    final class Koordinator: NSObject, MFMailComposeViewControllerDelegate {
        let ferdig: () -> Void
        init(ferdig: @escaping () -> Void) { self.ferdig = ferdig }
        func mailComposeController(_ controller: MFMailComposeViewController, didFinishWith result: MFMailComposeResult, error: Error?) {
            ferdig()
        }
    }
}

/// Arket: e-postvinduet hvis Mail er satt opp, ellers teksten med Del (Meldinger, Gmail …)
struct KvitteringArk: View {
    let f: KvitteringForesporsel
    @Environment(\.dismiss) var lukk

    var body: some View {
        if MFMailComposeViewController.canSendMail() {
            EpostSkriver(f: f) { lukk() }.ignoresSafeArea()
        } else {
            NavigationStack {
                List {
                    if let til = f.til { LabeledContent("Til", value: til) }
                    LabeledContent("Emne", value: f.emne)
                    Text(f.tekst).font(.callout)
                }
                .navigationTitle("Be om kvittering")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Lukk") { lukk() } }
                    ToolbarItem(placement: .confirmationAction) {
                        ShareLink(item: f.tekst, subject: Text(f.emne)) { Label("Del", systemImage: "square.and.arrow.up") }
                    }
                }
            }
        }
    }
}

extension SuperforingModell {
    func epost(for navn: String?) async -> String? {
        guard let navn, navn.count >= 4,
              let data = try? await API.rpc("regnskap_kontakt_epost", ["p_navn": navn]) else { return nil }
        return try? JSONDecoder().decode(String?.self, from: data) ?? nil
    }
}
