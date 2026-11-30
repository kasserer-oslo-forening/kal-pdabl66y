import Foundation

struct Oversikt: Decodable {
    var maned: String
    var klar_til_fordeling: Double
    var inntekt_maned: Double?
    var ukategorisert: Int?
    var ikke_godkjent: Int?
    var grupper: [Gruppe]
    var kontoer: [Konto]
    var pengealder: Int?
    var koblinger: [Kobling]?
}

struct Gruppe: Decodable, Identifiable {
    var id: String
    var navn: String
    var sortering: Int?
    var kategorier: [BudsjettKategori]?
}

struct BudsjettKategori: Decodable, Identifiable, Hashable {
    var id: String
    var navn: String
    var spesial: String?
    var kort_konto_id: String?
    var fordelt: Double
    var aktivitet: Double
    var tilgjengelig: Double
    var kreditt_over: Double?
    var mal_type: String?
    var mal_belop: Double?
    var mal_dato: String?
    var mal_behov: Double?
    /// Snitt brukt per måned de siste 12 månedene (før denne måneden).
    var snitt12: Double?
    var notat: String?

    var harMal: Bool { mal_type != nil && (mal_belop ?? 0) > 0 }
    /// Hvor langt målet er nådd denne måneden (0–1).
    var malFremdrift: Double? {
        guard harMal, let mb = mal_belop, mb > 0 else { return nil }
        switch mal_type {
        case "manedlig": return min(1, max(0, fordelt / mb))
        default: return min(1, max(0, tilgjengelig / mb))
        }
    }

    enum Status { case negativ, kreditt, underfinansiert, ok, null }
    var status: Status {
        if tilgjengelig < -0.004 { return (kreditt_over ?? 0) > 0 && spesial == nil ? .kreditt : .negativ }
        if let b = mal_behov, b > 0.5 { return .underfinansiert }
        if tilgjengelig > 0.004 { return .ok }
        return .null
    }
}

struct Konto: Decodable, Identifiable, Hashable {
    var id: String
    var navn: String
    var type: String
    var pa_budsjett: Bool
    var bank: String?
    var saldo: Double
    var saldo_bank: Double?
    var saldo_tid: String?
    var koblet: Bool?
    var kobling_gyldig_til: String?

    var ikon: String {
        switch type {
        case "kredittkort": return "creditcard"
        case "sparekonto": return "banknote"
        case "lan": return "building.columns"
        case "kontanter": return "dollarsign.circle"
        default: return "wallet.bifold"
        }
    }
    var typeNavn: String {
        switch type {
        case "kredittkort": return "Kredittkort"
        case "sparekonto": return "Sparekonto"
        case "lan": return "Lån"
        case "kontanter": return "Kontanter"
        case "annet": return "Annet"
        default: return "Brukskonto"
        }
    }
}

struct Kobling: Decodable, Identifiable, Hashable {
    var id: String
    var aspsp: String
    var status: String
    var gyldig_til: String?
    var sist_synk: String?
    var feil: String?
}

struct Transaksjon: Decodable, Identifiable, Hashable {
    var id: String
    var konto_id: String
    var konto: String?
    var dato: String
    var belop: Double
    var motpart: String?
    var tekst: String?
    var notat: String?
    var kategori_id: String?
    var kategori: String?
    var overforing_konto_id: String?
    var overforing_konto: String?
    var godkjent: Bool
    var avstemt: Bool?
    var flagg: String?
    var kilde: String
    var deler: [Del]?
    var forslag: Forslag?
    var detalj: String?

    var erForslag: Bool { !godkjent && forslag != nil && kategori_id != nil }

    var tittel: String { motpart ?? tekst ?? "Uten navn" }
    var trengerKategori: Bool {
        kategori_id == nil && overforing_konto_id == nil && kilde != "startsaldo" && (deler ?? []).isEmpty
    }
    var kategoriTekst: String {
        if let o = overforing_konto { return (belop < 0 ? "Til " : "Fra ") + o }
        if !(deler ?? []).isEmpty { return "Splittet (\(deler!.count))" }
        if kilde == "startsaldo" && kategori == nil { return "Startsaldo" }
        return kategori ?? "Trenger kategori"
    }
}

/// Claudes forslag til kategori: alternativer og et navn på en mulig ny kategori (undergruppe i Diverse).
struct Forslag: Decodable, Hashable {
    struct Alternativ: Decodable, Hashable, Identifiable { var id: String; var navn: String }
    var kilde: String?
    var ny_kategori: String?
    var alternativer: [Alternativ]?
}

struct Undergruppe: Decodable, Identifiable, Hashable {
    var detalj: String
    var antall: Int
    var sum: Double
    var snitt_mnd: Double?
    var id: String { detalj }
}
struct UndergruppeListe: Decodable { var undergrupper: [Undergruppe] }

struct Del: Codable, Hashable, Identifiable {
    var delId: String?
    var kategori_id: String?
    var belop: Double
    var notat: String?
    var id = UUID()
    enum CodingKeys: String, CodingKey { case delId = "id", kategori_id, belop, notat }
}

struct TransaksjonListe: Decodable { var transaksjoner: [Transaksjon] }

struct KategoriInfo: Decodable, Identifiable, Hashable {
    var id: String
    var navn: String
    var gruppe_id: String?
    var gruppe: String?
    var spesial: String?
    var skjult: Bool
    var mal_type: String?
    var mal_belop: Double?
    var mal_dato: String?
    var notat: String?
    var sortering: Int?
}
struct GruppeMedKategorier: Identifiable {
    var gruppe: GruppeInfo
    var kategorier: [KategoriInfo]
    var id: String { gruppe.id }
}
struct GruppeInfo: Decodable, Identifiable, Hashable {
    var id: String
    var navn: String
    var sortering: Int
    var skjult: Bool
}
struct KategoriListe: Decodable { var kategorier: [KategoriInfo]; var grupper: [GruppeInfo] }

struct Bank: Decodable, Identifiable, Hashable {
    var navn: String
    var land: String?
    var logo: String?
    var beta: Bool?
    var maks_dager: Int?
    var id: String { navn }
}
struct BankListe: Decodable { var banker: [Bank] }
struct KobleSvar: Decodable { var url: String }
struct SynkSvar: Decodable { var nye: Int; var koblinger: Int }

struct Regel: Decodable, Identifiable, Hashable {
    var id: String
    var monster: String
    var kategori: String?
}
struct RegelListe: Decodable { var regler: [Regel] }

struct Plan: Decodable {
    struct Snitt: Decodable, Identifiable, Hashable { var id: String; var navn: String; var gruppe: String?; var spesial: String?; var snitt_mnd: Double }
    struct Gjeld: Decodable, Identifiable, Hashable { var id: String; var navn: String; var type: String; var rente: Double?; var saldo: Double }
    struct Mal: Decodable, Identifiable, Hashable {
        var id: String; var navn: String; var type: String; var malbelop: Double?; var dato: String?
        var konto_id: String?; var kategori_id: String?; var manedlig: Double?; var notat: String?; var ferdig: Bool
    }
    var snitt: [Snitt]
    var gjeld: [Gjeld]
    var mal: [Mal]
}

// MARK: - Formatering

enum Fmt {
    static let kr: NumberFormatter = {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "nb_NO")
        f.numberStyle = .currency
        f.currencyCode = "NOK"
        f.maximumFractionDigits = 0
        f.minimumFractionDigits = 0
        return f
    }()
    static let krPresis: NumberFormatter = {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "nb_NO")
        f.numberStyle = .currency
        f.currencyCode = "NOK"
        f.maximumFractionDigits = 2
        f.minimumFractionDigits = 2
        return f
    }()
    static func belop(_ d: Double, presis: Bool = false) -> String {
        let v = abs(d) < 0.005 ? 0 : d
        return (presis ? krPresis : kr).string(from: NSNumber(value: v)) ?? "\(v)"
    }
    static let isoDag: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "Europe/Oslo")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
    static func dag(_ s: String) -> Date? { isoDag.date(from: String(s.prefix(10))) }
    static func iso(_ d: Date) -> String { isoDag.string(from: d) }
    static func manedNavn(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "nb_NO")
        f.dateFormat = "LLLL yyyy"
        return f.string(from: d).capitalized(with: Locale(identifier: "nb_NO"))
    }
    static func kortDato(_ s: String) -> String {
        guard let d = dag(s) else { return s }
        return d.formatted(.dateTime.day().month(.abbreviated).locale(Locale(identifier: "nb_NO")))
    }
    static func tidspunkt(_ s: String?) -> String? {
        guard let s else { return nil }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let d = f.date(from: s) ?? ISO8601DateFormatter().date(from: s)
        return d?.formatted(.relative(presentation: .named).locale(Locale(identifier: "nb_NO")))
    }
    static func datoFraTid(_ s: String?) -> Date? {
        guard let s else { return nil }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: s) ?? ISO8601DateFormatter().date(from: s) ?? dag(s)
    }
}

extension Date {
    var forsteIManed: Date {
        Calendar.current.date(from: Calendar.current.dateComponents([.year, .month], from: self))!
    }
    func leggTilManeder(_ n: Int) -> Date { Calendar.current.date(byAdding: .month, value: n, to: self)! }
}

// MARK: - Historikk (grafer i Plan)

struct Historikk: Decodable {
    struct Utgift: Decodable, Hashable { var maned: String; var kategori_id: String; var kategori: String; var gruppe: String?; var sum: Double }
    struct Inntekt: Decodable, Hashable { var maned: String; var hvem: String; var sum: Double }
    struct Netto: Decodable, Hashable { var maned: String; var sum: Double }
    var maneder: [String]
    var utgifter: [Utgift]
    var inntekt: [Inntekt]
    var nettoformue: [Netto]
}

extension Fmt {
    /// Tall uten «kr» – til tette kolonner som i et regneark.
    static let tall: NumberFormatter = {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "nb_NO")
        f.numberStyle = .decimal
        f.maximumFractionDigits = 0
        return f
    }()
    static func kolonne(_ d: Double) -> String {
        let v = abs(d) < 0.5 ? 0 : d
        return tall.string(from: NSNumber(value: v.rounded())) ?? "\(Int(v))"
    }
}
