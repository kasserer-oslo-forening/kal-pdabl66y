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
    /// Programmet (tidsplan) for møtet, vises som tidsinndelt saksliste til møtet er over (Tor 2.12.2026)
    var tidsplan: [Programpunkt]?

    var startDato: Date? { Dato.les(start) }
    var sluttDato: Date? { Dato.les(slutt) }

    /// Møtet pågår nå: fra 30 min før start til slutt (eller 3 timer etter start uten slutt). Gjelder også natta mellom to møtedager.
    func pagar(naa: Date = Date()) -> Bool {
        guard status != "avholdt", let s = startDato else { return false }
        let slutt = sluttDato ?? programSlutt ?? s.addingTimeInterval(3 * 3600)
        return naa >= s.addingTimeInterval(-30 * 60) && naa <= slutt
    }
    private var programSlutt: Date? { tidsplan?.compactMap { Dato.les($0.tid) }.max() }

    /// Hva som skjer nå og neste, ut fra programmet: («Nå: …», «Neste 14:30: …» / «Fortsetter torsdag kl. 09:00»)
    func naaOgNeste(naa: Date = Date()) -> (naa: String?, neste: String?) {
        let f = DateFormatter(); f.locale = Locale(identifier: "nb_NO")
        let kl: (Date) -> String = { d in f.dateFormat = "HH:mm"; return f.string(from: d) }
        let punkter = (tidsplan ?? []).compactMap { p in Dato.les(p.tid).map { (p, $0) } }.sorted { $0.1 < $1.1 }
        guard !punkter.isEmpty else {
            if let s = startDato, s > naa { return (nil, "Starter kl. \(kl(s))") }
            return ("Pågår", nil)
        }
        let kal = Calendar.current
        let forrige = punkter.last { $0.1 <= naa }
        let neste = punkter.first { $0.1 > naa }
        f.dateFormat = "EEEE"
        let dag: (Date) -> String = { d in kal.isDateInToday(d) ? "i dag" : kal.isDateInTomorrow(d) ? "i morgen" : f.string(from: d) }
        guard let fo = forrige else {
            return (nil, neste.map { "Starter \(dag($0.1)) kl. \(kl($0.1)): \($0.0.tekst)" })
        }
        // Mellom to møtedager: dagen er slutt (eller vi er på en ny dato), og neste punkt er en annen dag
        if let ne = neste, !kal.isDate(ne.1, inSameDayAs: fo.1) {
            let tekst = !kal.isDate(fo.1, inSameDayAs: naa) ? "Pause til neste møtedag" : fo.0.type == "slutt" ? "Ferdig for i dag" : "Nå: \(fo.0.tekst)"
            return (tekst,
                    "Fortsetter \(dag(ne.1)) kl. \(kl(ne.1)): \(ne.0.tekst)")
        }
        return ("Nå: \(fo.0.tekst)", neste.map { "Neste \(kl($0.1)): \($0.0.tekst)" })
    }

    /// Programmet delt i dager, bare så lenge møtet ikke er over
    func programDager(naa: Date = Date()) -> [Programdag] {
        guard let plan = tidsplan, !plan.isEmpty, status != "avholdt" else { return [] }
        let punkter = plan.compactMap { p in Dato.les(p.tid).map { (p, $0) } }.sorted { $0.1 < $1.1 }
        guard let siste = punkter.last?.1 else { return [] }
        let over = max(siste, sluttDato ?? siste).addingTimeInterval(30 * 60)
        if naa > over { return [] }
        let kal = Calendar.current
        var dager: [Programdag] = []
        for (p, d) in punkter {
            if let i = dager.firstIndex(where: { kal.isDate($0.dato, inSameDayAs: d) }) { dager[i].punkter.append(.init(punkt: p, tid: d)) }
            else { dager.append(Programdag(nr: dager.count + 1, dato: d, punkter: [.init(punkt: p, tid: d)])) }
        }
        // Punktet som pågår nå
        if let naaIdx = punkter.lastIndex(where: { $0.1 <= naa }) {
            let naaTid = punkter[naaIdx].1
            for i in dager.indices { for j in dager[i].punkter.indices where dager[i].punkter[j].tid == naaTid { dager[i].punkter[j].naa = true } }
        }
        return dager
    }
    var erKommende: Bool { status == "kommende" && (startDato ?? .distantFuture) > Date().addingTimeInterval(-6 * 3600) }
    var organKort: String { organ.components(separatedBy: ",").first ?? organ }
    var kategori: Organkategori { Organkategori(organ: organ) }
    /// Lenke til kilden (Gmail/Drive), bare når det er en ekte nettadresse.
    var kildeURL: URL? { kilde.flatMap(URL.init(string:)).flatMap { $0.scheme?.hasPrefix("http") == true ? $0 : nil } }
}

struct Programpunkt: Codable, Hashable {
    var tid: String
    var tekst: String
    /// sak | pause | maltid | slutt
    var type: String?
    /// Nummeret på sakene i sakslista dette punktet gjelder
    var saker: [String]?

    var symbol: String {
        switch type {
        case "pause": "cup.and.saucer"
        case "maltid": "fork.knife"
        case "slutt": "moon"
        default: "doc.text"
        }
    }
    var erSak: Bool { (type ?? "sak") == "sak" }
}

/// Sakslista flettet med programmet: sakene i den rekkefølgen og på de tidene de behandles, med pauser og måltider imellom (Tor 3.12.2026)
struct FlettLinje: Identifiable, Hashable {
    enum Art: Hashable { case sak, fortsetter, pause }
    let id: String
    let art: Art
    let sak: Sak?
    let klokke: String?   // bare på første rad i et tidspunkt
    let tekst: String
    let symbol: String
    let naa: Bool
}
struct FlettDag: Identifiable, Hashable {
    let id: Int
    let tittel: String
    let linjer: [FlettLinje]
}

extension Mote {
    /// Dagene med sakene på plass i tidsplanen, og sakene som ikke står i programmet
    func flettet(med saker: [Sak], naa: Date = Date()) -> (dager: [FlettDag], resten: [Sak]) {
        let dager = programDager(naa: naa)
        guard !dager.isEmpty else { return ([], saker) }
        var sett = Set<String>()
        var ut: [FlettDag] = []
        for d in dager {
            var linjer: [FlettLinje] = []
            for l in d.punkter {
                let linket = (l.punkt.saker ?? []).compactMap { nr in saker.first { $0.nr == nr } }
                if !l.punkt.erSak || linket.isEmpty {
                    linjer.append(FlettLinje(id: l.id, art: .pause, sak: nil, klokke: l.klokke, tekst: l.punkt.tekst, symbol: l.punkt.symbol, naa: l.naa))
                    continue
                }
                for (i, sak) in linket.enumerated() {
                    let forste = !sett.contains(sak.id)
                    sett.insert(sak.id)
                    linjer.append(FlettLinje(id: l.id + sak.id, art: forste ? .sak : .fortsetter, sak: sak,
                                             klokke: i == 0 ? l.klokke : nil, tekst: l.punkt.tekst, symbol: "arrow.turn.down.right", naa: l.naa && i == 0))
                }
            }
            let start = d.punkter.first?.klokke ?? ""
            ut.append(FlettDag(id: d.nr, tittel: d.tittel + (start.isEmpty ? "" : " · start \(start)"), linjer: linjer))
        }
        return (ut, saker.filter { !sett.contains($0.id) })
    }
}

struct Programdag: Identifiable, Hashable {
    struct Linje: Identifiable, Hashable {
        let punkt: Programpunkt
        let tid: Date
        var naa = false
        var id: String { punkt.tid + punkt.tekst }
        var klokke: String { let k = Calendar.current.dateComponents([.hour, .minute], from: tid); return String(format: "%02d:%02d", k.hour ?? 0, k.minute ?? 0) }
    }
    let nr: Int
    let dato: Date
    var punkter: [Linje]
    var id: Int { nr }
    var tittel: String {
        let f = DateFormatter(); f.locale = Locale(identifier: "nb_NO"); f.dateFormat = "EEEE d. MMMM"
        return "Dag \(nr) · " + f.string(from: dato)
    }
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
    /// Saken i et tidligere møte som denne fortsetter (utsatt eller sendt videre)
    var fra_sak: String?

    static let kolonner = "id,mote_id,nr,rekkefolge,tittel,type,tekst_md,forslag,sammendrag,vedtak,utfall,status,endringer,mitt_standpunkt,mine_notater,lest,fra_sak"

    var skalVedtas: Bool { type == "vedtak" || type == "valg" }
    /// Saken er avgjort i møtet (vedtak i referatet/protokollen).
    var vedtatt: Bool { vedtak.map { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? false }
    var tittelMedNr: String { [nr.map { "Sak \($0)" }, tittel].compactMap { $0 }.joined(separator: ": ") }
}

/// Ett møte i saksgangen til en sak som er utsatt eller sendt videre (Tor 3.12.2026)
struct Gangsteg: Codable, Identifiable, Hashable {
    let sak_id: String
    let mote_id: String
    let mote_tittel: String
    let mote_start: String?
    let nr: String?
    let tittel: String
    let vedtak: String?
    let utfall: String?
    let status: String
    var id: String { sak_id }
    var dato: String { Dato.les(mote_start)?.formatted(.dateTime.day().month(.wide).year()) ?? "" }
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
