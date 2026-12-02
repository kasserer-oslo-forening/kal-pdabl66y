import Foundation

/// Datoer fra Supabase (timestamptz) – med og uten brøkdelssekunder.
enum Dato {
    private static let medBrok: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f
    }()
    private static let utenBrok = ISO8601DateFormatter()
    static func les(_ s: String?) -> Date? {
        guard let s, !s.isEmpty else { return nil }
        return medBrok.date(from: s) ?? utenBrok.date(from: s)
    }
    static func skriv(_ d: Date) -> String { utenBrok.string(from: d) }

    static func kort(_ d: Date?) -> String {
        guard let d else { return "Uten dato" }
        return d.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).year().locale(Locale(identifier: "nb_NO")))
    }
    static func medTid(_ d: Date?) -> String {
        guard let d else { return "Uten dato" }
        let f = DateFormatter(); f.locale = Locale(identifier: "nb_NO"); f.dateFormat = "EEEE d. MMMM yyyy 'kl.' HH:mm"
        return f.string(from: d).capitalizedFirst
    }
    static func relativ(_ d: Date?) -> String {
        guard let d else { return "" }
        let dager = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: .now),
                                                    to: Calendar.current.startOfDay(for: d)).day ?? 0
        switch dager {
        case 0: return "I dag"
        case 1: return "I morgen"
        case 2...6: return "Om \(dager) dager"
        default: return ""
        }
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

struct Mote: Codable, Identifiable, Hashable {
    let id: String
    var tittel: String
    var organ: String
    var nummer: String?
    var start: String?
    var slutt: String?
    var sted: String?
    var status: String
    var sammendrag: String?
    var mine_notater: String
    var forberedt: Bool
    var kilde: String?

    var startDato: Date? { Dato.les(start) }
    var erKommende: Bool { status == "kommende" && (startDato ?? .distantFuture) > Date().addingTimeInterval(-6 * 3600) }
    var organKort: String { organ.components(separatedBy: ",").first ?? organ }
    var kategori: Organkategori { Organkategori(organ: organ) }
    /// Lenke til kilden (Gmail/Drive), bare når det er en ekte nettadresse.
    var kildeURL: URL? { kilde.flatMap(URL.init(string:)).flatMap { $0.scheme?.hasPrefix("http") == true ? $0 : nil } }
}

struct Endring: Codable, Hashable {
    var dato: String?
    var hva: String?
    var dokument_id: String?
}

struct Sak: Codable, Identifiable, Hashable {
    let id: String
    let mote_id: String
    var nr: String?
    var rekkefolge: Int
    var tittel: String
    var type: String
    var tekst_md: String
    var forslag: String?
    var sammendrag: String?
    var vedtak: String?
    var utfall: String?
    var status: String
    var endringer: [Endring]
    var mitt_standpunkt: String?
    var mine_notater: String
    var lest: Bool

    static let kolonner = "id,mote_id,nr,rekkefolge,tittel,type,tekst_md,forslag,sammendrag,vedtak,utfall,status,endringer,mitt_standpunkt,mine_notater,lest"

    var skalVedtas: Bool { type == "vedtak" || type == "valg" }
    /// Saken er avgjort i møtet (vedtak i referatet/protokollen).
    var vedtatt: Bool { vedtak.map { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? false }
    var tittelMedNr: String { [nr.map { "Sak \($0)" }, tittel].compactMap { $0 }.joined(separator: ": ") }
}

/// Standpunktene Tor kan ta på forhånd.
enum Standpunkt: String, CaseIterable, Identifiable {
    case for_ = "for", mot, endring, usikker, avstar = "avstår"
    var id: String { rawValue }
    var navn: String {
        switch self {
        case .for_: "For forslaget"
        case .mot: "Mot forslaget"
        case .endring: "Vil foreslå endring"
        case .usikker: "Usikker"
        case .avstar: "Avstår"
        }
    }
    var kort: String {
        switch self {
        case .for_: "For"
        case .mot: "Mot"
        case .endring: "Endring"
        case .usikker: "Usikker"
        case .avstar: "Avstår"
        }
    }
    var symbol: String {
        switch self {
        case .for_: "hand.thumbsup.fill"
        case .mot: "hand.thumbsdown.fill"
        case .endring: "pencil.circle.fill"
        case .usikker: "questionmark.circle.fill"
        case .avstar: "minus.circle.fill"
        }
    }
}

struct Dokument: Codable, Identifiable, Hashable {
    let id: String
    var mote_id: String?
    var sak_id: String?
    var filnavn: String
    var mime: String?
    var sti: String?
    var rolle: String
    var kilde: String?
    var avsender: String?
    var mottatt: String
    var sammendrag: String?
    var status: String
    var feil: String?

    static let kolonner = "id,mote_id,sak_id,filnavn,mime,sti,rolle,kilde,avsender,mottatt,sammendrag,status,feil"

    var rolleNavn: String {
        switch rolle {
        case "innkalling": "Innkalling"
        case "saksliste": "Saksliste"
        case "sakspapir": "Sakspapir"
        case "vedlegg": "Vedlegg"
        case "tillegg": "Tilleggspapir"
        case "endring": "Endring"
        case "protokoll": "Protokoll"
        case "eget": "Lagt til av deg"
        default: "Dokument"
        }
    }
    var symbol: String {
        let n = filnavn.lowercased()
        if (mime ?? "").contains("pdf") || n.hasSuffix(".pdf") { return "doc.richtext" }
        if (mime ?? "").contains("google-apps") { return "doc.text" }
        if n.hasSuffix(".docx") || n.hasSuffix(".doc") { return "doc.text.fill" }
        return "doc"
    }
}

struct Samtale: Codable, Identifiable, Hashable {
    let id: String
    var mote_id: String?
    var sak_id: String?
    var sporsmal: String
    var svar: String?
    var opprettet: String
}

struct Sokestreff: Codable, Identifiable, Hashable {
    var sak_id: String
    var mote_id: String
    var nr: String?
    var tittel: String
    var vedtak: String?
    var mote_tittel: String
    var start: String?
    var utdrag: String?
    var id: String { sak_id }
}

/// Sak med møtet den hører til (for «Ta stilling»).
struct SakMedMote: Codable, Identifiable, Hashable {
    let id: String
    let mote_id: String
    var nr: String?
    var tittel: String
    var type: String
    var forslag: String?
    var sammendrag: String?
    var status: String
    var mitt_standpunkt: String?
    var mote_moter: MoteKort

    struct MoteKort: Codable, Hashable {
        var tittel: String
        var start: String?
        var status: String
    }
}

/// Hovedkategoriene i møtefilteret.
enum Organkategori: String, CaseIterable, Identifiable {
    case nlf = "NLF", lo = "LO", sv = "SV", annet = "Annet"
    var id: String { rawValue }
    var navn: String {
        switch self {
        case .nlf: "NLF og Osloforeningen"
        case .lo: "LO"
        case .sv: "SV"
        case .annet: "Annet"
        }
    }
    init(organ: String) {
        let o = organ.lowercased()
        let ord = Set(o.components(separatedBy: CharacterSet.alphanumerics.inverted))
        if ord.contains("sv") { self = .sv }
        else if ord.contains("lo") { self = .lo }
        else if o.contains("nlf") || o.contains("osloforeningen") || o.contains("forbundet") { self = .nlf }
        else { self = .annet }
    }
}
