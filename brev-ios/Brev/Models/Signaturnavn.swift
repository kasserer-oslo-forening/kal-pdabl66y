import SwiftUI
import SwiftMail

/// Varsel når navnet på avsenderen ikke stemmer med navnet i signaturen (Tor 5.12.2026).
/// Eksempel: «Nestleder Foreningen» <nestleder@…> som signerer «Janne L. Håkonsen».
/// Alt skjer på enheten, uten KI: signaturen finnes ut fra hilsenen («Mvh», «Hilsen», «Best regards» …)
/// eller skillelinja «-- », og navnet er linja etter.
enum Signaturnavn {
    private static let hilsener = [
        "med vennlig hilsen", "vennlig hilsen", "vennleg helsing", "med vennleg helsing", "beste hilsen",
        "med beste hilsen", "mvh", "hilsen", "hilsner", "helsing", "med hilsen", "venlig hilsen",
        "med venlig hilsen", "hälsningar", "med vänlig hälsning", "vänliga hälsningar",
        "best regards", "kind regards", "regards", "best wishes", "cheers", "takk", "tusen takk",
    ]

    /// Navnet i signaturen, eller nil hvis det ikke finnes et tydelig navn
    static func navn(i tekst: String) -> String? {
        var linjer: [String] = []
        for rå in tekst.components(separatedBy: .newlines) {
            let l = rå.trimmingCharacters(in: .whitespaces)
            let lower = l.lowercased()
            // Stopp ved sitert historikk
            if l.hasPrefix(">") || lower.hasPrefix("-----original") || lower.hasPrefix("-----opprinnelig")
                || lower.hasPrefix("________________________________")
                || (lower.hasPrefix("on ") && lower.hasSuffix("wrote:"))
                || (lower.hasPrefix("den ") && lower.hasSuffix("skrev:"))
                || lower.hasPrefix("fra: ") || lower.hasPrefix("from: ") { break }
            linjer.append(l)
        }
        // Siste hilsen eller «-- » i teksten
        guard let i = linjer.lastIndex(where: { erHilsen($0) || $0 == "--" || $0 == "-- " }) else { return nil }
        let hilsen = linjer[i]
        // «Mvh Janne» / «Hilsen, Janne» på samme linje
        if let rest = navnEtterHilsen(hilsen), let n = somNavn(rest) { return n }
        for l in linjer.dropFirst(i + 1).prefix(3) where !l.isEmpty {
            return somNavn(l)
        }
        return nil
    }

    private static func erHilsen(_ linje: String) -> Bool {
        let l = linje.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " ,.!:-"))
        guard l.count <= 40 else { return false }
        return hilsener.contains { l == $0 || l.hasPrefix($0 + " ") || l.hasPrefix($0 + ",") }
    }

    private static func navnEtterHilsen(_ linje: String) -> String? {
        let lower = linje.lowercased()
        guard let h = hilsener.sorted(by: { $0.count > $1.count }).first(where: { lower.hasPrefix($0) }) else { return nil }
        let rest = linje.dropFirst(h.count).trimmingCharacters(in: CharacterSet(charactersIn: " ,.!:-"))
        return rest.isEmpty ? nil : rest
    }

    /// Ser linja ut som et navn? 1–5 ord med stor forbokstav, ingen tall, adresser eller lenker.
    private static func somNavn(_ linje: String) -> String? {
        let l = linje.trimmingCharacters(in: CharacterSet(charactersIn: " ,.*_"))
        guard (2...50).contains(l.count), !l.contains("@"), !l.lowercased().contains("http"),
              l.rangeOfCharacter(from: .decimalDigits) == nil else { return nil }
        let lower = l.lowercased()
        if ["sendt fra", "sent from", "hent outlook", "get outlook"].contains(where: lower.hasPrefix) { return nil }
        let ord = l.split(separator: " ")
        guard (1...5).contains(ord.count),
              ord.allSatisfy({ $0.first?.isUppercase == true || $0.count <= 3 }),
              ord.first?.first?.isUppercase == true else { return nil }
        return l
    }

    /// Ord i navnet, uten aksenter og tegn («Håkonsen» = «hakonsen»)
    private static func ord(_ s: String) -> Set<String> {
        let renset = s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "nb"))
        return Set(renset.components(separatedBy: CharacterSet.letters.inverted).filter { $0.count >= 2 })
    }

    /// Stemmer navnet med signaturen? Ett felles ord holder («Janne» = «Janne L. Håkonsen»).
    /// Ordene i adressen teller også (janne.hakonsen@… signert «Janne»).
    static func stemmer(navn: String, adresse: String, signatur: String) -> Bool {
        let sig = ord(signatur)
        guard !sig.isEmpty else { return true }
        let lokal = adresse.split(separator: "@").first.map(String.init) ?? ""
        return !sig.isDisjoint(with: ord(navn)) || !sig.isDisjoint(with: ord(lokal))
    }

    /// Signaturen finnes én gang per e-post (teksten fra HTML er dyr å lage på nytt hver gang)
    @MainActor private static var funnet: [String: String] = [:]
    @MainActor private static var ingen: Set<String> = []

    @MainActor static func navn(id: String, tekst: () -> String) -> String? {
        if let n = funnet[id] { return n }
        if ingen.contains(id) { return nil }
        let n = navn(i: tekst())
        if let n { funnet[id] = n } else { ingen.insert(id) }
        return n
    }

    // MARK: «Ikke vis igjen»

    private static let ignorerKey = "brev.signaturIgnorer"

    /// Varselet for denne adressen og dette signaturnavnet er skjult
    static func ignorert(_ adresse: String, _ signatur: String) -> Bool {
        let alle = UserDefaults.standard.dictionary(forKey: ignorerKey) as? [String: String]
        return alle?[adresse.lowercased()] == signatur
    }

    static func ignorer(_ adresse: String, _ signatur: String) {
        var alle = (UserDefaults.standard.dictionary(forKey: ignorerKey) as? [String: String]) ?? [:]
        alle[adresse.lowercased()] = signatur
        UserDefaults.standard.set(alle, forKey: ignorerKey)
    }

    /// Varsel for e-posten: (navnet som vises, navnet i signaturen) – eller nil
    @MainActor static func avvik(_ item: MailItem, tekst: () -> String) -> (vist: String, signatur: String)? {
        guard let fra = item.sender, !MailItem.egneAdresser.contains(fra.address.lowercased()),
              let sig = navn(id: item.id, tekst: tekst) else { return nil }
        let vist = NameBook.display(fra)
        guard !stemmer(navn: vist == fra.address ? "" : vist, adresse: fra.address, signatur: sig),
              !ignorert(fra.address, sig) else { return nil }
        return (vist, sig)
    }
}

/// Raden over teksten i leseren: «Signert Janne L. Håkonsen – navnet er Nestleder Foreningen». Endre navn / Ikke vis igjen.
struct SignaturVarsel: View {
    let item: MailItem
    let tekst: () -> String
    @State private var endrer = false
    @State private var skjult = false
    @State private var versjon = 0

    var body: some View {
        let _ = versjon
        if !skjult, let fra = item.sender, let avvik = Signaturnavn.avvik(item, tekst: tekst) {
            HStack(spacing: 10) {
                Image(systemName: "person.crop.circle.badge.exclamationmark")
                    .foregroundStyle(.orange)
                    .font(.title3)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Signert «\(avvik.signatur)»").fontWeight(.semibold)
                    Text(avvik.vist == fra.address ? "Avsenderen har ikke noe navn." : "Navnet er «\(avvik.vist)».")
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Button("Endre navn") { endrer = true }
                    .buttonStyle(.borderless)
                Menu {
                    Button { endrer = true } label: { Label("Endre navn …", systemImage: "pencil") }
                    Button {
                        Signaturnavn.ignorer(fra.address, avvik.signatur)
                        withAnimation(.snappy) { skjult = true }
                    } label: { Label("Ikke vis igjen for \(fra.address)", systemImage: "eye.slash") }
                } label: {
                    Image(systemName: "ellipsis.circle").frame(minWidth: 30, minHeight: 30)
                }
                .menuIndicator(.hidden)
                .buttonStyle(.borderless)
                .accessibilityLabel("Mer")
            }
            .font(.subheadline)
            .padding(.vertical, 8)
            .padding(.horizontal, 12)
            .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .accessibilityElement(children: .contain)
            .sheet(isPresented: $endrer) {
                EndreNavnArk(adresse: fra.address,
                             navnNå: avvik.vist == fra.address ? nil : avvik.vist,
                             signaturNavn: avvik.signatur,
                             forslag: avvik.signatur)
                    #if os(iOS)
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
                    #endif
            }
            .onReceive(NotificationCenter.default.publisher(for: .brevNavnEndret)) { _ in versjon += 1 }
        }
    }
}
