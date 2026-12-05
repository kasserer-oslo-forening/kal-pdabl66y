import SwiftUI

// Kursfakturering (0.5): kursene i Nettside Kalender, kostnadene i Fiken (konto 6864) og Fikens liste over
// kjøp som er lagt til viderefakturering. Appen viser hva som er klart til å faktureres per kurs og kunde,
// hva som mangler (vanlige kostnader som ikke er kommet inn, kostnader som ikke er lagt til viderefakturering)
// og lager fakturaen i Fiken – på samme måte som Fiken gjør det selv, så kjøpene merkes som viderefakturert.
// Ingenting sendes uten at Tor har trykket og bekreftet. «Send test til meg» sender en forhåndsvisning
// til Tors egen e-post i Fiken.

// MARK: - Data

/// Ett kjøp (linje) som står på Fikens liste over viderefakturering som ikke er fakturert
struct Viderefakturering: Identifiable, Hashable {
    let id: Int          // dto.id – brukes som «kjopLinjer» når fakturaen lages
    let handel: Int      // kjøpet
    let kundeId: Int
    let kundeNavn: String
    let dato: String
    let beskrivelse: String
    let netto: Double
}

/// En kostnad i Fiken som hører til et kurs (konto 6864)
struct Kurskostnad: Identifiable, Hashable, Decodable {
    let handel: Int
    let dato: String
    let leverandor: String?
    let tekst: String?
    let konto: String?
    let belop: Double
    var id: String { "\(handel)-\(tekst ?? "")-\(belop)" }
    var kategori: Kurs.Kategori { Kurs.kategori(tekst: tekst ?? "", leverandor: leverandor ?? "") }
    var visning: String {
        let l = leverandor == "cash_purchase" ? "Kontantkjøp" : (leverandor ?? "")
        return [tekst, l].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

struct Kursepost: Identifiable, Hashable, Decodable {
    let id: String
    let dato: String
    let fra: String?
    let emne: String?
    let tekst: String?
}

/// Status for et kjøp i Fikens viderefakturering (hentet per kjøp)
enum VfStatus: Hashable {
    case venter(kunde: String)
    case fakturert(kunde: String)
    case ikkeLagtTil
}

struct Kurs: Identifiable, Hashable {
    enum Kategori: String, CaseIterable {
        case snacks = "Snacks", lunsj = "Lunsj", middag = "Middag", hotell = "Hotell", lokale = "Lokale", annet = "Annet"
        var ikon: String {
            switch self {
            case .snacks: "cup.and.saucer"
            case .lunsj: "fork.knife"
            case .middag: "wineglass"
            case .hotell: "bed.double"
            case .lokale: "building.2"
            case .annet: "doc.text"
            }
        }
    }

    let id: String
    let tittel: String
    let start: Date
    let slutt: Date
    let fraKalender: Bool
    var kostnader: [Kurskostnad] = []
    var epost: [Kursepost] = []

    var type: String { Self.type(tittel) ?? "kurs" }
    /// Antall kursdager. Listekurs er to dager selv om kalenderen bare har én.
    var dager: Int {
        let d = (Calendar.current.dateComponents([.day], from: start, to: slutt).day ?? 0) + 1
        return type == "listekurs" ? max(d, 2) : max(d, 1)
    }
    var datoTekst: String {
        let f = Date.FormatStyle().day().month(.wide).year().locale(Locale(identifier: "nb_NO"))
        return dager > 1 && slutt > start
            ? "\(Calendar.current.component(.day, from: start)).–\(slutt.formatted(f))"
            : start.formatted(f)
    }

    /// Det som pleier å komme inn (Tor 4.12.2026): lønnskurs = snacks, lunsj, hotell og middag; listekurs to dager med det samme
    var forventet: [(Kategori, Int)] {
        switch type {
        case "lønnskurs", "listekurs":
            return [(.snacks, dager), (.lunsj, dager), (.middag, dager), (.hotell, 1)]
        case "pensjonskurs":
            return [(.lunsj, 1)]
        default:
            return []
        }
    }

    /// Snacks kjøpes ikke alltid inn (Tor 5.12.2026), så det regnes ikke som manglende
    var mangler: [String] {
        forventet.filter { $0.0 != .snacks }.compactMap { kat, antall in
            let har = kostnader.filter { $0.kategori == kat }.count
            guard har < antall else { return nil }
            return antall > 1 ? "\(kat.rawValue): \(har) av \(antall) (én per kursdag)" : "\(kat.rawValue) er ikke kommet inn"
        }
    }

    static func type(_ s: String) -> String? {
        let l = s.lowercased()
        for t in ["lønnskurs", "listekurs", "pensjonskurs", "basiskurs", "forbundskurs", "sikkerhetskurs"] where l.contains(t) { return t }
        if l.contains("organisasjon") { return "organisasjonskurs" }
        if l.contains("krise") || l.contains("togleder") || l.contains("samhandling") { return "samhandlingskurs" }
        return nil
    }

    static func kategori(tekst: String, leverandor: String) -> Kategori {
        let l = (tekst + " " + leverandor).lowercased()
        func har(_ ord: [String]) -> Bool { ord.contains { l.contains($0) } }
        if har(["hotell", "overnatting", "stay og fees", "hotelldrift", "scandic", "thon", "clarion"]) { return .hotell }
        if har(["middag", "olivia", "filetto", "asylet", "restaurant", "pasta", "tiramis"]) { return .middag }
        if har(["lunsj", "bespisning", "fehmab", "thaitec", "klasserommet", "rustiguette", "mat og drikke"]) { return .lunsj }
        if har(["snacks", "premier", "drikke", "kiwi", "rema", "meny", "coop", "joker"]) { return .snacks }
        if har(["deichman", "leie", "lokale"]) { return .lokale }
        if leverandor == "cash_purchase" { return .snacks }
        return .annet
    }
}

// MARK: - Modell

@MainActor
final class KursModell: ObservableObject {
    @Published var kurs: [Kurs] = []
    @Published var ventende: [Viderefakturering] = []
    @Published var status: [Int: VfStatus] = [:]
    @Published var laster = false
    @Published var feil: String?
    @Published var kalenderFeil: String?
    @Published var minEpost: String?
    /// Bilag i innboksen og e-posten som trolig hører til hvert kurs (kurs-id → bilag)
    @Published var bilag: [String: [KursBilag]] = [:]
    private var kostnader: [Kurskostnad] = []
    private var epost: [Kursepost] = []

    struct RPC: Decodable { let kostnader: [Kurskostnad]; let epost: [Kursepost] }

    /// Kjøp på viderefakturering som ikke hører til noe kurs (programvare, utlegg …)
    var annet: [Viderefakturering] {
        let kursHandler = Set(kurs.flatMap { $0.kostnader.map(\.handel) })
        return ventende.filter { !kursHandler.contains($0.handel) }
    }

    func ventende(for k: Kurs) -> [Viderefakturering] {
        let h = Set(k.kostnader.map(\.handel))
        return ventende.filter { h.contains($0.handel) }
    }

    /// Kurs som trenger noe: noe å fakturere, noe som ikke er lagt til, eller vanlige kostnader som mangler
    func trengerDeg(_ k: Kurs) -> Bool {
        !(bilag[k.id] ?? []).isEmpty || !ventende(for: k).isEmpty || k.kostnader.contains { status[$0.handel] == .ikkeLagtTil }
    }

    /// Finner bilagene som trolig hører til kursene, utenfor hovedtråden
    func finnBilag(data: RegnskapData) async {
        let k = kurs
        guard !k.isEmpty else { return }
        bilag = await Task.detached(priority: .userInitiated) { KursBilagFinner.finn(kurs: k, data: data) }.value
    }

    func last(web: FikenWeb, disk: GoogleDisk) async {
        laster = true
        defer { laster = false }
        feil = nil
        do {
            async let rpc = API.rpc("regnskap_kurs")
            async let vf = web.get("faktura/viderefakturering/oversiktOverViderefakturering")
            async let bruker = web.kall("GET", "/data/bruker")
            let r = try JSONDecoder().decode(RPC.self, from: try await rpc)
            kostnader = r.kostnader
            epost = r.epost
            let oversikt = try await vf
            var liste: [Viderefakturering] = []
            if let perKunde = oversikt["utenUtkastPerKunde"].v as? [String: Any] {
                for (_, v) in perKunde {
                    for x in J(v).a {
                        guard let id = x["dto"]["id"].i, let handel = x["handel"].i, let kunde = x["kunde"]["id"].i else { continue }
                        liste.append(Viderefakturering(id: id, handel: handel, kundeId: kunde, kundeNavn: x["kunde"]["navn"].s ?? "",
                                                       dato: x["dato"].s ?? "", beskrivelse: x["beskrivelse"].s ?? "",
                                                       netto: x["netto"].d ?? 0))
                    }
                }
            }
            ventende = liste.sorted { $0.dato < $1.dato }
            minEpost = (try? await bruker)?["epost"].s
        } catch {
            feil = error.localizedDescription
        }

        var hendelser: [GoogleDisk.Hendelse] = []
        kalenderFeil = nil
        if disk.innlogget {
            do {
                let na = Date()
                hendelser = try await disk.kurs(fra: Calendar.current.date(byAdding: .month, value: -15, to: na)!, til: na)
            } catch {
                kalenderFeil = error.localizedDescription
            }
        }
        byggKurs(hendelser)
        await sjekkStatus(web: web)
    }

    /// Knytter kostnadene til nærmeste kurs: fra 10 dager før til 45 dager etter, og samme kurstype hvis teksten sier det
    private func byggKurs(_ hendelser: [GoogleDisk.Hendelse]) {
        var liste = hendelser.map { Kurs(id: $0.id, tittel: $0.tittel, start: $0.start, slutt: $0.slutt, fraKalender: true) }
        var rest: [Kurskostnad] = []
        for k in kostnader {
            guard let d = dag(k.dato) else { continue }
            let ktype = Kurs.type(k.tekst ?? "")
            let kandidater = liste.indices.filter { i in
                let fra = Calendar.current.date(byAdding: .day, value: -10, to: liste[i].start)!
                let til = Calendar.current.date(byAdding: .day, value: 45, to: liste[i].slutt)!
                return d >= fra && d <= til && (ktype == nil || ktype == liste[i].type)
            }
            if let i = kandidater.min(by: { abs(liste[$0].start.timeIntervalSince(d)) < abs(liste[$1].start.timeIntervalSince(d)) }) {
                liste[i].kostnader.append(k)
            } else {
                rest.append(k)
            }
        }
        // Kostnader uten kurs i kalenderen: samles per kurstype og måned
        let grupper = Dictionary(grouping: rest) { k -> String in
            "\(Kurs.type(k.tekst ?? "") ?? "kurs")|\(k.dato.prefix(7))"
        }
        for (nokkel, ks) in grupper {
            let deler = nokkel.split(separator: "|").map(String.init)
            guard let d = dag(ks.map(\.dato).min()) else { continue }
            let navn = deler[0] == "kurs" ? "Kurskostnader" : deler[0].prefix(1).uppercased() + deler[0].dropFirst()
            var k = Kurs(id: "uten-\(nokkel)", tittel: navn, start: d, slutt: d, fraKalender: false)
            k.kostnader = ks
            liste.append(k)
        }
        for i in liste.indices {
            let fra = Calendar.current.date(byAdding: .day, value: -30, to: liste[i].start)!
            let til = Calendar.current.date(byAdding: .day, value: 30, to: liste[i].slutt)!
            let ord = liste[i].type
            liste[i].epost = epost.filter { e in
                guard let d = dag(e.dato), d >= fra, d <= til else { return false }
                let t = ((e.emne ?? "") + " " + (e.tekst ?? "")).lowercased()
                return ord == "kurs" || t.contains(ord) || t.contains(liste[i].tittel.lowercased())
            }
        }
        kurs = liste.filter { $0.start <= Date() }.sorted { $0.start > $1.start }
    }

    /// Hvilke kurskostnader som er lagt til viderefakturering (og om de er fakturert). Ett kall per kjøp, ett om gangen.
    private func sjekkStatus(web: FikenWeb) async {
        let venter = Dictionary(ventende.map { ($0.handel, $0.kundeNavn) }, uniquingKeysWith: { a, _ in a })
        for (h, navn) in venter { status[h] = .venter(kunde: navn) }
        let grense = Calendar.current.date(byAdding: .month, value: -13, to: Date())!
        let handler = Set(kurs.filter { $0.start > grense }.flatMap { $0.kostnader.map(\.handel) }).subtracting(venter.keys)
        for h in handler where status[h] == nil {
            guard let svar = try? await web.get("viderefaktureringAvKjop?handel=\(h)&cmd=forHandel") else { continue }
            let a = svar.a
            if let f = a.first(where: { $0["dto"]["faktura"].finnes }) {
                status[h] = .fakturert(kunde: f["kunde"]["navn"].s ?? "")
            } else if let v = a.first {
                status[h] = .venter(kunde: v["kunde"]["navn"].s ?? "")
            } else {
                status[h] = .ikkeLagtTil
            }
        }
    }

    // MARK: Handlinger (alle bekreftes i visningen først)

    /// Legger et kjøp til viderefakturering til en kunde (alle linjene i kjøpet med samme tekst og beløp)
    func viderefakturer(handel: Int, belop: Double, til kunde: Int, web: FikenWeb) async throws {
        let (data, _) = try await API.funksjon("kjop_linjer", ["kjop_id": handel])
        let linjer = J(try? JSONSerialization.jsonObject(with: data))["linjer"].a
        let valgt = linjer.filter { abs(($0["belop"].d ?? 0) - belop) < 0.01 }
        let bruk = valgt.isEmpty ? linjer : Array(valgt.prefix(1))
        try await web.post("viderefaktureringAvKjop", [
            "kjop": handel, "kunde": kunde,
            "linjer": bruk.compactMap { l -> [String: Any]? in
                guard let id = l["id"].i else { return nil }
                return ["linje": id, "belop": l["belop"].d ?? belop]
            },
        ])
        status[handel] = nil
    }

    /// Flytter en ventende viderefakturering til en annen kunde
    func flytt(_ v: Viderefakturering, til kunde: Int, web: FikenWeb) async throws {
        try await web.delete("viderefaktureringAvKjop/\(v.id)")
        try await viderefakturer(handel: v.handel, belop: v.netto, til: kunde, web: web)
    }

    struct LagetFaktura: Identifiable, Hashable {
        let fakturanr: Int
        let fakturaId: Int
        let kundeNavn: String
        let belop: Double
        var id: Int { fakturanr }
    }

    /// Lager fakturaen i Fiken fra kjøpene på viderefakturering, slik Fiken gjør det selv.
    /// `linjetekster`: ny tekst per viderefakturering (id → tekst). Fakturaen opprettes, men sendes ikke.
    func fakturer(_ valgte: [Viderefakturering], kundeId: Int, kundeNavn: String, fakturatekst: String,
                  linjetekster: [Int: String], web: FikenWeb) async throws -> LagetFaktura {
        guard !valgte.isEmpty else { throw FikenWeb.Feil(errorDescription: "Ingen linjer valgt") }
        let utkast = try await web.post("fakturautkast?kunde=\(kundeId)&cmd=tilKunde")
        guard let uuid = utkast["uuid"].s else { throw FikenWeb.Feil(errorDescription: "Fiken laget ikke noe fakturautkast") }
        var opprettet = false
        do {
            var body: [String: Any] = [
                "fakturautkastUuid": uuid,
                "kjopLinjer": valgte.map(\.id),
                "kjoreturLinjer": [Int](),
                "ansattReiseGodtgjorelseLinjer": [Int](),
                "kontoOgMvaKode": ["kontokode": "3291", "mvaKode": "SALG_FRITATT_FOR_MVA_UTENFOR_AVGIFTSOMRÅDET"],
                "kommentarMedStrekning": false,
                "kommentarMedDatoOgKm": false,
            ]
            do {
                try await web.post("fakturautkast/viderefaktureringTilKundeOversikt/opprettFakturautkastVarelinjer", body)
            } catch {
                body["kontoOgMvaKode"] = ["kontokode": "3291", "mvaKode": "SALG_INNTEKTER_UTEN_MVABEHANDLING"]
                try await web.post("fakturautkast/viderefaktureringTilKundeOversikt/opprettFakturautkastVarelinjer", body)
            }
            // Fakturatekst og linjetekster
            guard var dto = try await web.get("fakturautkast/\(uuid)").v as? [String: Any] else {
                throw FikenWeb.Feil(errorDescription: "Fant ikke fakturautkastet")
            }
            dto["kommentar"] = fakturatekst
            if var linjer = dto["varelinjer"] as? [[String: Any]] {
                for (i, l) in linjer.enumerated() {
                    for v in valgte {
                        guard let ny = linjetekster[v.id], ny != v.beskrivelse else { continue }
                        if let k = l.first(where: { ($0.value as? String) == v.beskrivelse })?.key { linjer[i][k] = ny }
                    }
                }
                dto["varelinjer"] = linjer
            }
            try await web.post("fakturautkast/\(uuid)", dto)
            let sum = valgte.reduce(0) { $0 + $1.netto }
            let kontroll = String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), sum)
            let r = try await web.post("fakturautkast/\(uuid)?totalbelopKontrollsum=\(kontroll)&cmd=opprettFakturaOgPosteringer")
            if r["success"].finnes, !r["success"].b {
                throw FikenWeb.Feil(errorDescription: "Fiken laget ikke fakturaen: \(r["error"].s ?? "ukjent feil")")
            }
            opprettet = true
            // Fakturanummeret (til forhåndsvisning) og API-id-en (til sending)
            let (data, _) = try await API.funksjon("finn_faktura", ["kunde_id": kundeId, "belop": sum])
            let f = J(try? JSONSerialization.jsonObject(with: data))
            guard let nr = f["fakturanr"].i, let fid = f["faktura_id"].i else {
                throw FikenWeb.Feil(errorDescription: "Fakturaen er laget i Fiken, men appen fant den ikke igjen. Send den fra Fiken.")
            }
            ventende.removeAll { v in valgte.contains { $0.id == v.id } }
            for v in valgte { status[v.handel] = .fakturert(kunde: kundeNavn) }
            return LagetFaktura(fakturanr: nr, fakturaId: fid, kundeNavn: kundeNavn, belop: sum)
        } catch {
            // Rydd opp: utkastet skal ikke bli liggende og holde på kjøpene
            if !opprettet { try? await web.delete("fakturautkast/\(uuid)") }
            throw error
        }
    }

    /// Forhåndsvisning til Tors egen e-post (Fikens «Send forhåndsvisning»). Fakturaen regnes ikke som sendt.
    func sendTest(_ f: LagetFaktura, til epost: String, melding: String, web: FikenWeb) async throws {
        try await web.post("faktura/\(f.fakturanr)?cmd=sendForhandsvisningAvForretningsdokument", [
            "tilNavn": "Tor Sparhell", "tilEpost": epost, "medVedlegg": true, "slaSammenVedlegg": false,
            "sendSom": "EPOST", "beskjed": melding, "hvilkeVedlegg": [Int](), "sendOgsaaSms": false,
        ])
    }

    /// Sender fakturaen til kunden (EHF eller e-post, Fiken velger)
    func send(_ f: LagetFaktura, melding: String) async throws {
        _ = try await API.handling("send_faktura", ["faktura_id": f.fakturaId, "melding": melding])
    }
}

// MARK: - Visninger

/// Oversikten: kurs som trenger noe først, så resten
struct KursOversikt: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var web: FikenWeb
    @EnvironmentObject var disk: GoogleDisk
    @StateObject private var m = KursModell()

    var body: some View {
        List {
            if web.innlogget != true {
                Section { Label("Logg inn på Fiken i Superføring for å se viderefaktureringen", systemImage: "person.crop.circle.badge.exclamationmark") }
            }
            if !disk.innlogget || m.kalenderFeil != nil {
                Section {
                    Button {
                        Task { try? await disk.loggInn(); await m.last(web: web, disk: disk) }
                    } label: {
                        Label("Logg inn med Google (kasserer-kontoen)", systemImage: "calendar.badge.exclamationmark")
                    }
                } footer: {
                    Text(m.kalenderFeil ?? "Trengs for å finne kursene i Nettside Kalender. Appen får bare lesetilgang.")
                }
            }
            if let f = m.feil { Section { Text(f).foregroundStyle(.red) } }

            let trenger = m.kurs.filter(m.trengerDeg)
            if !trenger.isEmpty {
                Section("Trenger deg") { ForEach(trenger) { KursRad(k: $0) } }
            }
            if !m.annet.isEmpty {
                Section {
                    NavigationLink {
                        AnnenViderefakturering().environmentObject(m)
                    } label: {
                        LabeledContent("Annen viderefakturering") {
                            Text(kr(m.annet.reduce(0) { $0 + $1.netto })).monospacedDigit()
                        }
                    }
                } footer: {
                    Text("Kjøp som er lagt til viderefakturering, men som ikke hører til et kurs.")
                }
            }
            let resten = m.kurs.filter { !m.trengerDeg($0) }
            if !resten.isEmpty {
                Section("Ferdige og andre kurs") { ForEach(resten) { KursRad(k: $0) } }
            }
            if m.laster && m.kurs.isEmpty {
                Section { HStack { ProgressView(); Text("Henter kurs og kostnader …").foregroundStyle(.secondary) } }
            }
        }
        .navigationTitle("Kurs")
        .refreshable { await m.last(web: web, disk: disk) }
        .task { if m.kurs.isEmpty { await m.last(web: web, disk: disk) } }
        .task(id: "\(m.kurs.count)-\(store.sistHentet?.timeIntervalSince1970 ?? 0)") { await m.finnBilag(data: store.data) }
        .environmentObject(m)
    }
}

struct KursRad: View {
    let k: Kurs
    @EnvironmentObject var m: KursModell

    var body: some View {
        let klar = m.ventende(for: k)
        let ikke = k.kostnader.filter { m.status[$0.handel] == .ikkeLagtTil }.count
        // Lenke med innhold, ikke verdi-lenke: Kurs åpnes med lenke med innhold fra Salg, og en verdi-lenke
        // etter det får iOS til å hoppe rett tilbake (Tor 5.12.2026: «går umiddelbart tilbake til samme siden»)
        NavigationLink {
            KursView(kurs: k).environmentObject(m)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(k.tittel).lineLimit(1)
                    Spacer()
                    Text(kr(k.kostnader.reduce(0) { $0 + $1.belop })).monospacedDigit().foregroundStyle(.secondary)
                }
                Text(k.datoTekst + (k.fraKalender ? "" : " · ikke i kalenderen")).font(.subheadline).foregroundStyle(.secondary)
                if let n = m.bilag[k.id]?.count, n > 0 {
                    Label("\(n) bilag å føre", systemImage: "tray.full")
                        .font(.footnote).foregroundStyle(.tint)
                }
                if !klar.isEmpty {
                    Label("\(kr(klar.reduce(0) { $0 + $1.netto })) klar til faktura", systemImage: "doc.badge.arrow.up")
                        .font(.footnote).foregroundStyle(.tint)
                }
                if ikke > 0 {
                    Label("\(ikke) kostnad\(ikke == 1 ? "" : "er") ikke lagt til viderefakturering", systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(.orange)
                }
                if !k.mangler.isEmpty && !k.kostnader.isEmpty {
                    Text("Mangler: " + k.mangler.joined(separator: ", ")).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                }
            }
        }
    }
}

/// Ett kurs: kostnadene, kontrollen, e-postene og fakturaene per kunde
struct KursView: View {
    let kurs: Kurs
    @EnvironmentObject var m: KursModell
    @EnvironmentObject var web: FikenWeb
    @EnvironmentObject var store: Store
    @State private var feil: String?
    @State private var viderefakturer: Kurskostnad?
    @State private var jobber = false

    struct KundeGruppe: Identifiable {
        let id: Int
        let navn: String
        let linjer: [Viderefakturering]
    }
    private var kunder: [KundeGruppe] {
        Dictionary(grouping: m.ventende(for: kurs), by: \.kundeId)
            .map { KundeGruppe(id: $0.key, navn: $0.value.first?.kundeNavn ?? "", linjer: $0.value) }
            .sorted { $0.navn < $1.navn }
    }
    /// Kurs faktureres til Lokomotivførerforbundet; andre foreninger bare for sin del (hotell)
    private var forbundet: Kontakt? { store.kunder.first { $0.navn.localizedCaseInsensitiveContains("lokomotivførerforbund") } }

    var body: some View {
        List {
            Section {
                LabeledContent("Dato", value: kurs.datoTekst)
                if kurs.dager > 1 { LabeledContent("Kursdager", value: "\(kurs.dager)") }
                LabeledContent("Kostnader", value: kr(kurs.kostnader.reduce(0) { $0 + $1.belop }))
            }

            if let funnet = m.bilag[kurs.id], !funnet.isEmpty {
                Section {
                    ForEach(funnet) { b in
                        NavigationLink {
                            BokforView(kilde: b.kilde, kursTekst: kurs.tittel)
                        } label: {
                            Rad(tittel: b.tittel, under: b.grunn, dato: datoTekst(b.dato), ikon: b.ikon)
                        }
                    }
                } header: {
                    Text("Bilag å føre")
                } footer: {
                    Text("Funnet i Fiken-innboksen og kasserer-e-posten ut fra datoer, navn og leverandør. Trykk for å føre det på kurset (6864).")
                }
            }

            ForEach(kunder) { kunde in
                Section {
                    ForEach(kunde.linjer) { v in
                        LabeledContent(v.beskrivelse) { Text(kr(v.netto)).monospacedDigit() }
                    }
                    NavigationLink("Lag faktura til \(kunde.navn)") {
                        KursFakturaView(kurs: kurs, kundeId: kunde.id, kundeNavn: kunde.navn, linjer: kunde.linjer)
                    }
                    .fontWeight(.semibold)
                } header: {
                    Text("Klar til faktura · \(kunde.navn)")
                }
            }

            Section {
                ForEach(kurs.kostnader) { k in
                    HStack(alignment: .firstTextBaseline) {
                        Image(systemName: k.kategori.ikon).foregroundStyle(.secondary).frame(width: 24)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(k.visning).lineLimit(2)
                            HStack(spacing: 6) {
                                Text(datoTekst(k.dato))
                                statusTekst(k)
                            }
                            .font(.footnote).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(kr(k.belop)).monospacedDigit()
                    }
                    .swipeActions(edge: .trailing) {
                        if m.status[k.handel] == .ikkeLagtTil {
                            Button("Viderefakturer", systemImage: "arrowshape.turn.up.right") { viderefakturer = k }.tint(.accentColor)
                        }
                    }
                    .contextMenu {
                        if m.status[k.handel] == .ikkeLagtTil {
                            Button("Viderefakturer …", systemImage: "arrowshape.turn.up.right") { viderefakturer = k }
                        }
                    }
                }
                if kurs.kostnader.isEmpty { Text("Ingen kostnader på konto 6864 ennå").foregroundStyle(.secondary) }
            } header: {
                Text("Kostnader")
            } footer: {
                Text("Sveip til venstre på en kostnad som ikke er lagt til viderefakturering.")
            }

            let ikkeLagtTil = kurs.kostnader.filter { m.status[$0.handel] == .ikkeLagtTil }
            let feilKunde = m.ventende(for: kurs).filter { v in
                !v.kundeNavn.localizedCaseInsensitiveContains("lokomotiv") && !v.kundeNavn.localizedCaseInsensitiveContains("lokpers")
            }
            Section {
                if kurs.mangler.isEmpty && ikkeLagtTil.isEmpty && feilKunde.isEmpty {
                    Label("Alt som pleier å komme inn, er kommet inn", systemImage: "checkmark.seal.fill").foregroundStyle(.green)
                }
                ForEach(kurs.mangler, id: \.self) { Label($0, systemImage: "questionmark.circle").foregroundStyle(.orange) }
                ForEach(ikkeLagtTil) { k in
                    Label("\(k.tekst ?? "Kostnad") (\(kr(k.belop))) er ikke lagt til viderefakturering", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
                ForEach(feilKunde) { v in
                    Label("«\(v.beskrivelse)» viderefaktureres til \(v.kundeNavn). Kurs går vanligvis til Lokomotivførerforbundet.",
                          systemImage: "person.crop.circle.badge.questionmark")
                        .foregroundStyle(.orange)
                        .contextMenu {
                            if let f = forbundet {
                                Button("Flytt til \(f.navn)", systemImage: "arrow.right") {
                                    Task { await gjor { try await m.flytt(v, til: f.id, web: web) } }
                                }
                            }
                        }
                }
            } header: {
                Text("Kontroll")
            } footer: {
                Text("Lønnskurs har vanligvis snacks, lunsj, middag og hotell for kursholderne. Listekurs har det samme for begge dagene. Hold inne en advarsel for å rette den.")
            }

            if !kurs.epost.isEmpty {
                Section("E-post om kurset") {
                    ForEach(kurs.epost) { e in
                        DisclosureGroup {
                            Text(e.tekst ?? "").font(.footnote).textSelection(.enabled)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(e.emne ?? "(uten emne)").lineLimit(1)
                                Text("\(e.fra ?? "") · \(datoTekst(e.dato))").font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }

            if let feil { Section { feilTekst(feil).foregroundStyle(.red) } }
        }
        .navigationTitle(kurs.tittel)
        .navigationBarTitleDisplayMode(.inline)
        .disabled(jobber)
        .sheet(item: $viderefakturer) { k in
            VelgKundeView(tittel: "Viderefakturer \(kr(k.belop))", forslag: forbundet) { kunde in
                Task { await gjor { try await m.viderefakturer(handel: k.handel, belop: k.belop, til: kunde.id, web: web) } }
            }
        }
    }

    @ViewBuilder private func statusTekst(_ k: Kurskostnad) -> some View {
        switch m.status[k.handel] {
        case .venter(let kunde): Text("· venter på faktura til \(kunde)")
        case .fakturert(let kunde): Text("· fakturert \(kunde)")
        case .ikkeLagtTil: Text("· ikke viderefakturert").foregroundStyle(.orange)
        case nil: EmptyView()
        }
    }

    private func gjor(_ f: () async throws -> Void) async {
        jobber = true
        defer { jobber = false }
        do {
            try await f()
            await m.last(web: web, disk: GoogleDisk.delt)
        } catch { feil = error.localizedDescription }
    }
}

/// Velg kunde (foreslår forbundet først)
struct VelgKundeView: View {
    let tittel: String
    let forslag: Kontakt?
    let valgt: (Kontakt) -> Void
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var lukk
    @State private var sok = ""

    var body: some View {
        NavigationStack {
            List {
                if let forslag, sok.isEmpty {
                    Section("Forslag") { Button(forslag.navn) { valgt(forslag); lukk() } }
                }
                Section("Kunder") {
                    ForEach(store.kunder.filter { sok.isEmpty || $0.navn.localizedCaseInsensitiveContains(sok) }) { k in
                        Button(k.navn) { valgt(k); lukk() }
                    }
                }
            }
            .navigationTitle(tittel)
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $sok, prompt: "Søk etter kunde")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Avbryt") { lukk() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Kjøp på viderefakturering som ikke hører til et kurs, per kunde
struct AnnenViderefakturering: View {
    @EnvironmentObject var m: KursModell

    private var grupper: [KursView.KundeGruppe] {
        Dictionary(grouping: m.annet, by: \.kundeId)
            .map { KursView.KundeGruppe(id: $0.key, navn: $0.value.first?.kundeNavn ?? "", linjer: $0.value) }
            .sorted { $0.navn < $1.navn }
    }

    var body: some View {
        List {
            ForEach(grupper) { g in
                Section(g.navn) {
                    ForEach(g.linjer) { v in
                        LabeledContent {
                            Text(kr(v.netto)).monospacedDigit()
                        } label: {
                            Text(v.beskrivelse).lineLimit(2)
                            Text(datoTekst(v.dato))
                        }
                    }
                    NavigationLink("Lag faktura") {
                        KursFakturaView(kurs: nil, kundeId: g.id, kundeNavn: g.navn, linjer: g.linjer)
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .navigationTitle("Annen viderefakturering")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Fakturaen: velg linjer, tekst på fakturaen og linjene, lag den i Fiken, send test til meg, send til kunden
struct KursFakturaView: View {
    let kurs: Kurs?
    let kundeId: Int
    let kundeNavn: String
    let linjer: [Viderefakturering]

    @EnvironmentObject var m: KursModell
    @EnvironmentObject var web: FikenWeb
    @EnvironmentObject var store: Store

    @State private var valgt: Set<Int> = []
    @State private var tekster: [Int: String] = [:]
    @State private var fakturatekst = ""
    @State private var melding = ""
    @State private var testEpost = ""
    @State private var laget: KursModell.LagetFaktura?
    @State private var testSendt = false
    @State private var sendt = false
    @State private var bekreftLag = false
    @State private var bekreftSend = false
    @State private var jobber = false
    @State private var feil: String?

    private var sum: Double { linjer.filter { valgt.contains($0.id) }.reduce(0) { $0 + $1.netto } }

    var body: some View {
        Form {
            Section {
                LabeledContent("Kunde", value: kundeNavn)
                LabeledContent("Sum", value: kr(sum)).monospacedDigit()
                TextField("Fakturatekst", text: $fakturatekst, axis: .vertical)
            } footer: {
                Text("Fakturateksten står over linjene på fakturaen, for eksempel antall deltakere.")
            }

            Section("Linjer") {
                ForEach(linjer) { v in
                    HStack(alignment: .top) {
                        Button {
                            if valgt.contains(v.id) { valgt.remove(v.id) } else { valgt.insert(v.id) }
                        } label: {
                            Image(systemName: valgt.contains(v.id) ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(valgt.contains(v.id) ? Color.accentColor : .secondary)
                                .font(.title3)
                                .frame(minWidth: 44, minHeight: 44)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(valgt.contains(v.id) ? "Valgt, trykk for å ta bort" : "Ikke valgt, trykk for å velge")
                        .disabled(laget != nil)
                        VStack(alignment: .leading, spacing: 2) {
                            TextField("Linjetekst", text: Binding(get: { tekster[v.id] ?? v.beskrivelse }, set: { tekster[v.id] = $0 }), axis: .vertical)
                                .disabled(laget != nil)
                            Text("\(datoTekst(v.dato)) · i Fiken: \(v.beskrivelse)").font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        Text(kr(v.netto)).monospacedDigit()
                    }
                }
            }

            if let laget {
                Section {
                    LabeledContent("Faktura", value: "nr. \(laget.fakturanr)")
                    TextField("Melding til mottakeren", text: $melding, axis: .vertical)
                    TextField("Din e-post", text: $testEpost).keyboardType(.emailAddress).textInputAutocapitalization(.never)
                    Button {
                        Task { await gjor { try await m.sendTest(laget, til: testEpost, melding: melding, web: web); testSendt = true
                            UserDefaults.standard.set(testEpost, forKey: "testEpost") } }
                    } label: {
                        Label(testSendt ? "Test sendt – send igjen" : "Send test til meg", systemImage: "paperplane")
                    }
                    .disabled(testEpost.isEmpty)
                    Button {
                        bekreftSend = true
                    } label: {
                        Label(sendt ? "Sendt til \(kundeNavn)" : "Send til \(kundeNavn)", systemImage: sendt ? "checkmark.circle.fill" : "paperplane.fill")
                    }
                    .disabled(sendt)
                } header: {
                    Text("Laget i Fiken")
                } footer: {
                    Text("Testen er Fikens forhåndsvisning: du får fakturaen på e-post, men den regnes ikke som sendt. Til kunden går den som EHF eller e-post, slik Fiken velger.")
                }
            }

            if let feil { Section { feilTekst(feil).foregroundStyle(.red) } }
        }
        .navigationTitle(laget.map { "Faktura \($0.fakturanr)" } ?? "Ny faktura")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if laget == nil {
                ToolbarItem(placement: .confirmationAction) {
                    Button { bekreftLag = true } label: {
                        if jobber { ProgressView() } else { Text("Lag faktura") }
                    }
                    .disabled(valgt.isEmpty || jobber)
                }
            }
        }
        .confirmationDialog("Lage faktura på \(kr(sum)) til \(kundeNavn)?", isPresented: $bekreftLag, titleVisibility: .visible) {
            Button("Lag faktura") {
                Task {
                    await gjor {
                        laget = try await m.fakturer(linjer.filter { valgt.contains($0.id) }, kundeId: kundeId, kundeNavn: kundeNavn,
                                                     fakturatekst: fakturatekst, linjetekster: tekster, web: web)
                    }
                }
            }
            Button("Avbryt", role: .cancel) {}
        } message: {
            Text("Fakturaen føres i regnskapet (konto 3291) og kjøpene merkes som viderefakturert. Den sendes ikke før du ber om det.")
        }
        .confirmationDialog("Sende faktura \(laget?.fakturanr ?? 0) på \(kr(laget?.belop ?? 0)) til \(kundeNavn)?",
                            isPresented: $bekreftSend, titleVisibility: .visible) {
            Button("Send") {
                Task { await gjor { if let laget { try await m.send(laget, melding: melding); sendt = true; store.melding = "Faktura \(laget.fakturanr) er sendt til \(kundeNavn)." } } }
            }
            Button("Avbryt", role: .cancel) {}
        } message: {
            Text(testSendt ? "Du har sendt en test til deg selv." : "Du har ikke sendt en test til deg selv ennå.")
        }
        .disabled(jobber)
        .sensoryFeedback(.success, trigger: sendt)
        .onAppear {
            if valgt.isEmpty { valgt = Set(linjer.map(\.id)) }
            if testEpost.isEmpty { testEpost = UserDefaults.standard.string(forKey: "testEpost") ?? m.minEpost ?? "" }
            if fakturatekst.isEmpty, let kurs { fakturatekst = "\(kurs.tittel) \(kurs.datoTekst)" }
            if tekster.isEmpty, let kurs {
                // Linjer uten kursord får «<Kategori> <kurstype>», f.eks. «Middag lønnskurs»
                for v in linjer where Kurs.type(v.beskrivelse) == nil {
                    let kat = Kurs.kategori(tekst: v.beskrivelse, leverandor: "")
                    let navn = kat == .annet ? v.beskrivelse : "\(kat.rawValue) \(kurs.type)"
                    tekster[v.id] = kurs.type == "kurs" ? v.beskrivelse : navn
                }
            }
        }
    }

    private func gjor(_ f: () async throws -> Void) async {
        jobber = true
        defer { jobber = false }
        feil = nil
        do { try await f() } catch { feil = error.localizedDescription }
    }
}
