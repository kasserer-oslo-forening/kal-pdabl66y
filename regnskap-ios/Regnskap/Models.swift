import Foundation

/// Alt appen viser, hentet med RPC-en `regnskap_data()` (kopier av Fiken som hentes hver time i Supabase).
struct RegnskapData: Codable {
    var hentet: String?
    var bank: [Bankkonto]
    var a_betale: [ABetale]
    var utestaende: [Utestaende]
    var innboks: [Bilag]
    var monstre: [Leverandormonster]
    var kontoer: [Konto]
    var kontakter: [Kontakt]
    var salg: [Faktura]
    var epost: [Epost]
    var laering: [Laering]?

    static let tom = RegnskapData(hentet: nil, bank: [], a_betale: [], utestaende: [], innboks: [], monstre: [],
                                  kontoer: [], kontakter: [], salg: [], epost: [], laering: [])
}

struct Bankkonto: Codable, Identifiable, Hashable {
    var navn: String?
    var kontokode: String
    var kontonr: String?
    var avstemt_saldo: Double?
    var avstemt_dato: String?
    var id: String { kontokode }
}

struct ABetale: Codable, Identifiable, Hashable {
    var purchase_id: Int
    var nummer: String?
    var leverandor: String?
    var belop: Double?
    var dato: String?
    var forfall: String?
    var dager_til_forfall: Int?
    var beskrivelse: String?
    var linjer: [ABetaleLinje]?
    var kid: String?
    var type: String?
    var bilag: [FilRef]?
    var id: Int { purchase_id }
}

struct ABetaleLinje: Codable, Hashable {
    var tekst: String?
    var konto: String?
    var belop: Double?
}

/// Et bilag som ligger i Fiken (åpnes med Fiken-innloggingen)
struct FilRef: Codable, Hashable {
    var navn: String?
    var sti: String
}

/// Det appen har lært av hvordan Tor registrerer (org.nr., mottaker, ord → konto)
struct Laering: Codable, Hashable {
    var nokkel: String
    var konto: String
    var tekst: String?
    var antall: Int
}

struct Utestaende: Codable, Identifiable, Hashable {
    var invoice_id: Int
    var fakturanr: Int?
    var kunde: String?
    var belop: Double?
    var utstedt: String?
    var forfall: String?
    var dager_forfalt: Int?
    var tekst: String?
    /// Det som faktisk gjenstår (kan være mindre enn beløpet etter delbetaling eller kreditering)
    var rest: Double?
    var kid: String?
    var sale_id: Int?
    var kunde_id: Int?
    var epost: String?
    var orgnr: String?
    /// Datoene fakturaen er sendt (første = opprinnelig, resten = påminnelser/ny sending)
    var sendt: [String]?
    var linjer: [String]?
    var bilag: [FilRef]?
    var tidligere: Tidligere?
    var id: Int { invoice_id }

    /// Hvordan kunden har betalt tidligere fakturaer
    struct Tidligere: Codable, Hashable {
        var antall: Int
        var betalt: Int
        var snitt_dager: Double?
    }

    var igjen: Double { rest ?? belop ?? 0 }
    var forfalt: Bool { (dager_forfalt ?? 0) > 0 }
    /// Hva fakturaen gjelder, kort
    var gjelder: String {
        if let l = linjer?.compactMap({ $0 }).filter({ !$0.isEmpty }), !l.isEmpty { return l.joined(separator: ", ") }
        return tekst ?? ""
    }
}

/// Et ubrukt bilag i Fiken-innboksen
struct Bilag: Codable, Identifiable, Hashable {
    var document_id: Int
    var navn: String?
    var beskrivelse: String?
    var filnavn: String?
    var opprettet: String?
    var id: Int { document_id }
    var tittel: String { [navn, filnavn].compactMap { $0 }.first { !$0.isEmpty } ?? "Bilag \(document_id)" }
}

/// Hva som pleier å bokføres for en leverandør (fra kjøpene de siste 18 månedene)
struct Leverandormonster: Codable, Identifiable, Hashable {
    var leverandor: String
    var kontakt_id: Int?
    var orgnr: String?
    var antall: Int
    var siste_dato: String?
    var konto: String?
    var mva: String?
    var siste_tekst: String?
    var typisk_belop: Double?
    var min_belop: Double?
    var max_belop: Double?
    var id: String { leverandor }
}

struct Konto: Codable, Identifiable, Hashable {
    var kode: String
    var navn: String?
    var id: String { kode }
    var visning: String { "\(kode) \(navn ?? "")" }
}

struct Kontakt: Codable, Identifiable, Hashable {
    var id: Int
    var navn: String
    var orgnr: String?
    var epost: String?
    var kunde: Bool
    var leverandor: Bool
}

struct Faktura: Codable, Identifiable, Hashable {
    var id: Int
    var nr: Int?
    var kunde: String?
    var kunde_id: Int?
    var kunde_epost: String?
    var utstedt: String?
    var forfall: String?
    var belop: Double?
    var netto: Double?
    var tekst: String?
    var oppgjort: Bool?
    var deres_ref: String?
    var var_ref: String?
    var ordre_ref: String?
    var sendt_via: String?
    var linjer: [Fakturalinje]
}

struct Fakturalinje: Codable, Hashable {
    var tekst: String?
    var antall: Double?
    var enhetspris: Double?
    var netto: Double?
    var mva: String?
    var konto: String?
    var produkt_id: Int?
}

struct Epost: Codable, Identifiable, Hashable {
    var id: String
    var dato: String?
    var fra_navn: String?
    var fra: String?
    var emne: String?
    var utdrag: String?
    var vedlegg: [Vedlegg]?
    var avsender: String { fra_navn?.isEmpty == false ? fra_navn! : (fra ?? "Ukjent") }
    /// Vedlegg som ennå ikke er sendt til Fiken eller bokført
    var ubehandlede: [Vedlegg] { (vedlegg ?? []).filter { $0.sendt == nil && $0.erBilag } }
}

struct Vedlegg: Codable, Identifiable, Hashable {
    var id: Int
    var filnavn: String?
    var mime: String?
    var storrelse: Int?
    var tekst: String?
    var sendt: String?
    var erBilag: Bool {
        let n = (filnavn ?? "").lowercased()
        let m = (mime ?? "").lowercased()
        return m.hasPrefix("application/pdf") || m.hasPrefix("image/") || n.hasSuffix(".pdf") || n.hasSuffix(".xml")
            || n.hasSuffix(".jpg") || n.hasSuffix(".jpeg") || n.hasSuffix(".png")
    }
}

/// MVA-typene i Fiken, med norske navn
enum MVA: String, CaseIterable, Identifiable {
    case NONE, HIGH, MEDIUM, LOW, EXEMPT, OUTSIDE
    var id: String { rawValue }
    var navn: String {
        switch self {
        case .NONE: "Ingen mva"
        case .HIGH: "25 %"
        case .MEDIUM: "15 % (mat)"
        case .LOW: "12 %"
        case .EXEMPT: "Fritatt"
        case .OUTSIDE: "Utenfor mva-loven"
        }
    }
    static func navn(_ s: String?) -> String { MVA(rawValue: s ?? "NONE")?.navn ?? (s ?? "") }
}
