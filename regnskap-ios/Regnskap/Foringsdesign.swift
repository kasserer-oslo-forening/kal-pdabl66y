import SwiftUI

// Felles byggeklosser for sider der noe føres i regnskapet (Tor 5.12.2026: «et regnskapsprogram
// må ha et mer nøyaktig og presist design» – tydelig hva som er endrebart, hva feltene er og hva som skjer).
//
// Mønsteret:
// - Banklinja øverst er fakta fra nettbanken: retning (inn/ut) i farge, stort beløp, «kan ikke endres».
// - Felt du kan endre har verdien i appens farge og et blyant- eller pil-symbol. Faste felt er grå med lås.
// - Kontoer vises med kontoklasse i farge (inntekt grønn, kostnad oransje, balanse grå, finans lilla),
//   og appen advarer når kontoklassen ikke passer retningen.
// - «Slik føres det i Fiken» viser posteringen med debet og kredit før du trykker ✓.

/// Kontoklassen ut fra første siffer i norsk standard kontoplan (NS 4102)
enum Kontoklasse {
    case eiendel, gjeldEgenkapital, inntekt, kostnad, finans, ukjent

    init(_ kode: String?) {
        switch kode?.first {
        case "1": self = .eiendel
        case "2": self = .gjeldEgenkapital
        case "3": self = .inntekt
        case "4", "5", "6", "7": self = .kostnad
        case "8": self = .finans
        default: self = .ukjent
        }
    }

    var navn: String {
        switch self {
        case .eiendel: "Eiendel"
        case .gjeldEgenkapital: "Gjeld/egenkapital"
        case .inntekt: "Inntekt"
        case .kostnad: "Kostnad"
        case .finans: "Finans"
        case .ukjent: "Konto"
        }
    }

    /// «kostnadskonto», «inntektskonto» …
    var kontoord: String {
        switch self {
        case .eiendel: "balansekonto (eiendel)"
        case .gjeldEgenkapital: "balansekonto (gjeld/egenkapital)"
        case .inntekt: "inntektskonto"
        case .kostnad: "kostnadskonto"
        case .finans: "finanskonto"
        case .ukjent: "konto"
        }
    }

    var farge: Color {
        switch self {
        case .inntekt: .green
        case .kostnad: .orange
        case .finans: .purple
        case .eiendel, .gjeldEgenkapital, .ukjent: .gray
        }
    }
}

/// Kontonummeret som et lite farget merke med kontoklassen
struct KontoMerke: View {
    let kode: String
    var body: some View {
        let k = Kontoklasse(kode)
        Text(kode.split(separator: ":").first.map(String.init) ?? kode)
            .font(.subheadline.weight(.semibold)).monospacedDigit()
            .foregroundStyle(k.farge)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(k.farge.opacity(0.15), in: .capsule)
            .accessibilityLabel("Konto \(kode), \(k.navn.lowercased())")
    }
}

/// Banklinja som fakta: retning, beløp, motpart og teksten fra banken
struct BanklinjeTopp: View {
    let linje: Banklinje
    let motpart: String?
    let bank: String?

    var body: some View {
        let ut = linje.belop < 0
        let farge: Color = ut ? .red : .green
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(ut ? "Penger ut" : "Penger inn", systemImage: ut ? "arrow.up.right.circle.fill" : "arrow.down.left.circle.fill")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(farge)
                Spacer()
                Text(datoTekst(linje.dato)).font(.subheadline).foregroundStyle(.secondary)
            }
            Text(kr(linje.belop)).font(.largeTitle.weight(.bold)).monospacedDigit().foregroundStyle(farge)
                .minimumScaleFactor(0.6).lineLimit(1)
            if let motpart { Text("\(ut ? "Til" : "Fra") \(motpart)").font(.headline) }
            if let bank { Text("\(ut ? "Fra" : "Til") \(bank)").font(.subheadline).foregroundStyle(.secondary) }
            Text(linje.tekst).font(.footnote).foregroundStyle(.secondary).textSelection(.enabled)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

/// Overskrift for det som føres: hva slags føring, i farge
struct ForingsHode: View {
    let inntekt: Bool
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: inntekt ? "plus.circle.fill" : "minus.circle.fill")
            Text(inntekt ? "Inntekt – føres som salg" : "Kjøp – føres som kostnad")
        }
        .foregroundStyle(inntekt ? Color.green : Color.orange)
        .font(.subheadline.weight(.semibold))
        .textCase(nil)
    }
}

/// Felt du kan endre: etiketten til venstre, verdien i appens farge
struct EndreFelt: View {
    let etikett: String
    let verdi: String?
    var tom = "Velg"
    var body: some View {
        LabeledContent {
            Text(verdi ?? tom).foregroundStyle(verdi == nil ? AnyShapeStyle(.orange) : AnyShapeStyle(.tint))
        } label: {
            Text(etikett)
        }
    }
}

/// Felt som er låst (kommer fra banklinja eller er fast): grå med lås
struct FastFelt: View {
    let etikett: String
    let verdi: String
    var body: some View {
        LabeledContent {
            HStack(spacing: 4) {
                Text(verdi).monospacedDigit()
                Image(systemName: "lock.fill").font(.caption2).accessibilityHidden(true)
            }
            .foregroundStyle(.secondary)
        } label: {
            Text(etikett).foregroundStyle(.secondary)
        }
        .accessibilityHint("Kan ikke endres")
    }
}

/// Beskrivelsen som eget, merket felt (var før et tekstfelt uten etikett)
struct BeskrivelseFelt: View {
    @Binding var tekst: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("Beskrivelse", systemImage: "pencil").font(.caption).foregroundStyle(.secondary)
            TextField("Skriv hva dette gjelder", text: $tekst, axis: .vertical)
                .foregroundStyle(.tint)
        }
        .padding(.vertical, 2)
    }
}

/// Kontofeltet: farget kontonummer, navnet, klassen og hvorfor appen foreslo den
struct KontoFelt: View {
    let konto: Konto?
    let hvorfor: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Konto")
                Spacer()
                if let konto {
                    KontoMerke(kode: konto.kode)
                } else {
                    Text("Velg").foregroundStyle(.orange)
                }
            }
            if let konto {
                HStack(alignment: .firstTextBaseline) {
                    Text(konto.navn ?? "").foregroundStyle(.tint)
                    Spacer()
                    Text(Kontoklasse(konto.kode).navn).font(.caption).foregroundStyle(Kontoklasse(konto.kode).farge)
                }
            }
            if let hvorfor {
                Label(hvorfor, systemImage: "sparkles").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

/// Posteringen slik den blir i Fiken: konto, debet og kredit
struct PosteringVisning: View {
    struct Linje: Identifiable {
        let id = UUID()
        let kode: String
        let navn: String
        let debet: Double?
        let kredit: Double?
    }
    let linjer: [Linje]

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
            GridRow {
                Text("Konto")
                Text("Debet").gridColumnAlignment(.trailing)
                Text("Kredit").gridColumnAlignment(.trailing)
            }
            .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Divider()
            ForEach(linjer) { l in
                GridRow {
                    HStack(spacing: 6) {
                        KontoMerke(kode: l.kode)
                        Text(l.navn).font(.subheadline).lineLimit(2)
                    }
                    Text(l.debet.map { kr($0) } ?? "").font(.subheadline).monospacedDigit()
                    Text(l.kredit.map { kr($0) } ?? "").font(.subheadline).monospacedDigit()
                }
            }
        }
        .padding(.vertical, 4)
    }
}

/// Advarsel når kontoklassen ikke passer retningen på banklinja (Tor 5.12.2026: kontingent foreslått på 7798)
struct KontoAdvarsel: View {
    let konto: Konto?
    let inntekt: Bool
    var body: some View {
        if let konto, let tekst = Self.tekst(konto, inntekt: inntekt) {
            Label(tekst, systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline).foregroundStyle(.red)
        }
    }

    static func tekst(_ konto: Konto, inntekt: Bool) -> String? {
        let k = Kontoklasse(konto.kode)
        if inntekt, k != .inntekt, k != .finans {
            return "\(konto.kode) er en \(k.kontoord). Penger inn føres på en inntektskonto (3xxx)."
        }
        if !inntekt, k == .inntekt {
            return "\(konto.kode) er en inntektskonto. Penger ut føres normalt på en kostnadskonto (4xxx–7xxx)."
        }
        return nil
    }
}
