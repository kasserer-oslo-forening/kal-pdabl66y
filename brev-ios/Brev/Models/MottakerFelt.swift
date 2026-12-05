import SwiftUI
import SwiftMail

/// Til/Kopi/Bcc med adressene som bobler, som i Apple Mail og Gmail (Tor 4.12.2026).
///
/// - Hver ferdige adresse er en blå boble med navnet (fra kontaktene og folk du har hatt e-post med),
///   eller adressen hvis navnet er ukjent. Ugyldige adresser er røde.
/// - Du skriver alltid bakerst: trykk hvor som helst i linja, så havner markøren etter siste boble.
///   (Før havnet den midt i en adresse når feltet var vanlig tekst.)
/// - Slett (⌫) i tomt felt markerer siste boble, ett trykk til fjerner den.
/// - Trykk på en boble: meny med navn og adresse, Kopier adressen og Fjern.
/// - Komma, semikolon, mellomrom eller retur etter en adresse gjør den til en boble.
///
/// Feltet lagres fortsatt som tekst («a@x.no, b@y.no, det du skriver nå»), så forslag,
/// kladder, utboks og sending virker som før. Brukes både på iPhone og Mac.
struct MottakerFelt<Felt: View>: View {
    @Binding var tekst: String
    /// Feltet har fokus nå (styres av skrivevinduets FocusState)
    var aktiv: Bool
    /// Gir feltet fokus (markøren havner bakerst)
    var fokuser: () -> Void
    /// Selve tekstfeltet for det du skriver nå; skrivevinduet legger på fokus, tastatur og hurtigtaster
    @ViewBuilder var felt: (Binding<String>) -> Felt

    @ObservedObject private var kontakter = ContactDirectory.shared
    /// Boblen som er markert med ⌫ (fjernes ved neste ⌫)
    @State private var markert: Int?
    /// Boblen du endrer navn på (Tor 5.12.2026)
    @State private var endrerNavn: EmailAddress?

    /// Usynlig tegn foran det du skriver, så ⌫ i tomt felt merkes (tekstfeltet sier ellers ikke fra)
    private static var vakt: String { "\u{200B}" }

    var body: some View {
        let delt = Self.deler(tekst)
        let ferdige = delt.ferdige
        let utkast = delt.utkast
        // Uten fokus vises også det du skrev sist som boble
        let bobler = aktiv || utkast.isEmpty ? ferdige : ferdige + [utkast]
        MottakerLayout {
            ForEach(Array(bobler.enumerated()), id: \.offset) { i, bit in
                boble(bit, indeks: i)
            }
            felt(utkastBinding(ferdige: ferdige, utkast: aktiv || utkast.isEmpty ? utkast : ""))
                .frame(minWidth: 40, maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture { fokuser() }
        .sheet(item: $endrerNavn) { a in
            EndreNavnArk(adresse: a.address, navnNå: a.name)
                #if os(iOS)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                #endif
        }
        .onChange(of: aktiv) { _, nå in
            markert = nil
            // Forlater du feltet, blir det du skrev en boble
            if !nå { tekst = Self.normalisert(tekst, ferdigstill: true) }
        }
    }

    // MARK: Boblene

    private func boble(_ bit: String, indeks: Int) -> some View {
        let (navn, adresse) = Self.navnOgAdresse(bit)
        let visning = navn ?? kontakter.navn(for: adresse) ?? adresse
        let gyldig = AdresseSjekk.gyldig(adresse)
        let farge: Color = gyldig ? Theme.accent : .red
        let valgt = markert == indeks
        return Menu {
            Section(visning == adresse ? adresse : "\(visning)\n\(adresse)") {
                Button { endrerNavn = EmailAddress(name: visning == adresse ? nil : visning, address: adresse) } label: {
                    Label("Endre navn …", systemImage: "pencil")
                }
                .disabled(!gyldig)
                Button { Utklipp.kopier(adresse) } label: { Label("Kopier adressen", systemImage: "doc.on.doc") }
                Button(role: .destructive) { fjern(indeks) } label: { Label("Fjern", systemImage: "xmark.circle") }
            }
        } label: {
            Text(visning)
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(valgt ? Color.white : farge)
                .padding(.horizontal, 9)
                .padding(.vertical, 3)
                .background(valgt ? farge : farge.opacity(0.15), in: Capsule())
                .contentShape(Capsule())
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityLabel(gyldig ? visning : "\(visning), ugyldig adresse")
        .accessibilityHint("Vis adressen eller fjern mottakeren")
    }

    private func fjern(_ indeks: Int) {
        var (ferdige, utkast) = Self.deler(tekst)
        if !aktiv, !utkast.isEmpty { ferdige.append(utkast); utkast = "" }
        guard ferdige.indices.contains(indeks) else { return }
        ferdige.remove(at: indeks)
        markert = nil
        tekst = Self.sett(ferdige, utkast)
    }

    // MARK: Det du skriver nå

    private func utkastBinding(ferdige: [String], utkast: String) -> Binding<String> {
        Binding(
            get: { Self.vakt + utkast },
            set: { rå in
                let ny = rå.replacingOccurrences(of: Self.vakt, with: "")
                // ⌫ i tomt felt: vakttegnet er borte og det var ingenting skrevet
                if !rå.contains(Self.vakt), ny.isEmpty, utkast.isEmpty {
                    guard let siste = ferdige.indices.last else { return }
                    if markert == siste {
                        fjern(siste)
                    } else {
                        markert = siste
                        tekst = Self.sett(ferdige, "")   // tegner feltet på nytt med vakttegnet
                    }
                    return
                }
                markert = nil
                tekst = Self.normalisert(Self.sett(ferdige, ny), ferdigstill: false)
            }
        )
    }

    // MARK: Tekst ↔ bobler

    /// Ferdige adresser og det som skrives nå (teksten etter siste komma/semikolon)
    static func deler(_ tekst: String) -> (ferdige: [String], utkast: String) {
        let biter = tekst.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "," || $0 == ";" || $0 == "\n" })
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard let siste = biter.last else { return ([], "") }
        return (biter.dropLast().filter { !$0.isEmpty }, siste)
    }

    static func sett(_ ferdige: [String], _ utkast: String) -> String {
        ferdige.isEmpty ? utkast : ferdige.joined(separator: ", ") + ", " + utkast
    }

    /// Mellomrom etter en adresse gjør den ferdig. `ferdigstill`: det som skrives nå blir også ferdig.
    static func normalisert(_ tekst: String, ferdigstill: Bool) -> String {
        var (ferdige, utkast) = deler(tekst)
        let trimmet = utkast.trimmingCharacters(in: .whitespaces)
        if trimmet.contains("@"), !trimmet.contains("<") || trimmet.contains(">"),
           ferdigstill || utkast.hasSuffix(" ") {
            ferdige.append(trimmet)
            utkast = ""
        } else if ferdigstill, !trimmet.isEmpty {
            // Uten @ blir det stående som du skrev det (navn du søkte på), men vises som boble uten fokus
            return sett(ferdige, trimmet)
        }
        return sett(ferdige, utkast)
    }

    /// «Ola Nordmann <ola@x.no>» → navn og adresse; ellers bare adressen
    static func navnOgAdresse(_ bit: String) -> (navn: String?, adresse: String) {
        if let start = bit.firstIndex(of: "<"), let slutt = bit.lastIndex(of: ">"), start < slutt {
            let adresse = String(bit[bit.index(after: start)..<slutt]).trimmingCharacters(in: .whitespaces)
            let navn = bit[..<start].trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
            return (navn.isEmpty ? nil : navn, adresse)
        }
        return (nil, bit.trimmingCharacters(in: CharacterSet(charactersIn: "<> ")))
    }
}

extension ContactDirectory {
    /// Navnet til en adresse, fra kontaktene eller folk du har hatt e-post med
    func navn(for adresse: String) -> String? {
        let nøkkel = adresse.lowercased()
        if let eget = NameBook.name(for: nøkkel) { return eget }
        if let k = kjente[nøkkel], !k.name.isEmpty, k.name.lowercased() != nøkkel { return k.name }
        if let k = stored.first(where: { $0.address.lowercased() == nøkkel }), !k.name.isEmpty { return k.name }
        return nil
    }
}

/// Boblene etter hverandre med linjeskift når det ikke er plass. Det siste elementet (tekstfeltet)
/// fyller resten av linja, eller får en ny linje hvis det er under 80 pt igjen.
struct MottakerLayout: Layout {
    var avstand: CGFloat = 5
    var linjeavstand: CGFloat = 5

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let bredde = proposal.width ?? 320
        let r = plasser(bredde: bredde, subviews: subviews)
        return CGSize(width: bredde, height: r.høyde)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let r = plasser(bredde: bounds.width, subviews: subviews)
        for (i, ramme) in r.rammer.enumerated() {
            subviews[i].place(at: CGPoint(x: bounds.minX + ramme.minX, y: bounds.minY + ramme.minY),
                              proposal: ProposedViewSize(width: ramme.width, height: ramme.height))
        }
    }

    private func plasser(bredde: CGFloat, subviews: Subviews) -> (rammer: [CGRect], høyde: CGFloat) {
        var rammer: [CGRect] = []
        var x: CGFloat = 0, y: CGFloat = 0, linjehøyde: CGFloat = 0
        // Linjene sentreres i høyden etterpå, så boblene og teksten står på linje
        var linjer: [[Int]] = [[]]
        for (i, s) in subviews.enumerated() {
            let sist = i == subviews.count - 1
            var st = s.sizeThatFits(ProposedViewSize(width: sist ? nil : bredde, height: nil))
            st.width = min(st.width, bredde)
            if sist {
                if x > 0, bredde - x < 80 { x = 0; y += linjehøyde + linjeavstand; linjehøyde = 0; linjer.append([]) }
                st.width = bredde - x
            } else if x > 0, x + st.width > bredde {
                x = 0; y += linjehøyde + linjeavstand; linjehøyde = 0; linjer.append([])
            }
            rammer.append(CGRect(x: x, y: y, width: st.width, height: st.height))
            linjer[linjer.count - 1].append(i)
            x += st.width + avstand
            linjehøyde = max(linjehøyde, st.height)
        }
        for linje in linjer {
            let topp = linje.map { rammer[$0].minY }.min() ?? 0
            let høyde = linje.map { rammer[$0].height }.max() ?? 0
            for i in linje { rammer[i].origin.y = topp + (høyde - rammer[i].height) / 2 }
        }
        return (rammer, y + linjehøyde)
    }
}
