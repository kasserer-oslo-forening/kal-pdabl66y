import Foundation
import Security
import WebKit
import PDFKit
import Vision
import CoreLocation
import WidgetKit

// MARK: - Data som vises på Tog-siden

struct NextTrain: Equatable {
    var id: String
    var date: String   // ÅÅÅÅ-MM-DD
    var start: String
    var end: String
    var oppmote: String = ""   // start på arbeidsøkta toget hører til (ISO)
    var park: Bool = false     // siste tog i økta og ender på Alnabru: finn parkeringen
    var fra: String = ""       // stasjonene og dagsverket, til widgeten
    var til: String = ""
    var dv: String = ""

    var oppmoteDate: Date? {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: oppmote) ?? ISO8601DateFormatter().date(from: oppmote)
    }
}

struct LokInfo: Codable, Equatable {
    var tekst: String       // «lok 185-696 + 185-697»
    var sted: String        // «Alnabru, spor R52 (2. fra venstre)» / «Nær Hønefoss»
    var kilde: String       // hvor opplysningene kommer fra
    var kart: String?       // GTPS-id for «Kart»-knappen
    var klar: Bool? = nil   // alle lokene står på et spor på Alnabru
    var park: String? = nil     // parkering på Alnabru fra lokparkering, f.eks. «R54»
    var parkStatus: String? = nil  // «planlagt» (ikke kommet), «står der» eller «delvis»
    var parkDetaljer: String? = nil  // per lok, f.eks. «714: står på R55 · 706: står på R55»
}

struct VognInfo: Codable, Equatable {
    var lengde: Int?
    var vekt: Int?
    var bremseprosent: Int?
    var bremsegruppe: String?
    var sth: Int?
    var loktype: String?
    var laget: String?
    var fil: String? = nil      // filnavn + endret-tid, for å kjenne igjen et nytt opptak
}

struct TrainInfo: Codable, Equatable {
    var lok: LokInfo?
    var lokStatus: String?
    var lokHentet: String?  // «19:42» – når lokparkering sist ble lest
    var lokHenter: Bool?
    var parkTid: String?    // når parkeringen ble funnet i lokparkering
    var vogn: VognInfo?
    var vognStatus: String?
    var vognNy: String?     // «13:42» – et nytt opptak erstattet det forrige
}

struct GTPSVehicle: Decodable {
    var id: String
    var navn: String
    var tog: String
    var lat: Double
    var lng: Double
    var ved: String
    var forrige: String
    var neste: String
    var fart: Double
    var tid: Double
}

// MARK: - Henting

/// «Brief» før jobb: finner neste tog fra TOPAS, og henter vognopptak, lok fra
/// vendingslista, hvor loket står (lokparkering, ellers GTPS) – og viser det på Tog-siden.
@MainActor
extension WebStore {

    /// Kalles når TOPAS-skallet melder hvilke tog som er neste.
    func trainsChanged(_ list: [NextTrain]) {
        JobbWidgetData.publiser(list)
        guard !list.isEmpty else { return }
        let changed = list != nextTrains
        nextTrains = list
        if changed { fillFIDOTrain(); pushMineTog() }
        if changed { runBriefing(force: true) }
    }

    /// Kjør henting (hvis ikke en pågår). `force` henter alt på nytt.
    func runBriefing(force: Bool = false) {
        guard !briefingRunning, let first = nextTrains.first else { return }
        if !force, let last = lastBriefing, Date().timeIntervalSince(last) < 9 * 60, trainInfo[first.id]?.vogn != nil {
            // Opptaket er funnet. Fram til avgang kan det komme et nytt (f.eks. nye vogner i KRS):
            // se etter nyere fil for togene foran deg, uten å hente alt det andre på nytt.
            Task {
                for t in nextTrains where (Self.iso(t.start) ?? .distantPast) > Date() || t.id == first.id {
                    await fetchVognopptak(t, withVending: false)
                }
            }
            return
        }
        briefingRunning = true
        lastBriefing = Date()
        Task {
            defer { briefingRunning = false }
            openFIDODefault(first)
            await briefing(first)
            // vognopptak for de andre togene i dag
            for t in nextTrains.dropFirst() {
                await fetchVognopptak(t, withVending: false)
            }
        }
    }

    /// Er vi i tidsrommet fra 1 t før oppmøtet til 30 min etter, og står loket ikke klart på et spor?
    /// Da leses lokparkering på nytt hver gang appen åpnes.
    func lokNeedsWatching() -> NextTrain? {
        guard let t = nextTrains.first else { return nil }
        // Siste tog hjem til Alnabru: les lokparkering til parkeringen er funnet
        if t.park, trainInfo[t.id]?.lok?.park == nil, let s = Self.iso(t.start), let e = Self.iso(t.end),
           Date() >= s, Date() <= e.addingTimeInterval(15 * 60) { return t }
        guard let opp = t.oppmoteDate else { return nil }
        let dt = Date().timeIntervalSince(opp)
        guard dt >= -3600, dt <= 1800 else { return nil }
        return trainInfo[t.id]?.lok?.klar == true ? nil : t
    }

    nonisolated static func iso(_ s: String) -> Date? {
        isoBrøk.date(from: s) ?? isoHel.date(from: s)
    }
    // Lages én gang (4.12.2026): ISO8601DateFormatter er dyr å lage, og iso() kalles for hvert tog ved hver oppdatering
    nonisolated(unsafe) private static let isoBrøk: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f
    }()
    nonisolated(unsafe) private static let isoHel = ISO8601DateFormatter()

    /// Les lokparkering (og GTPS) på nytt. `manual`: du trykket på knappen (for toget `id`, ellers neste tog).
    func refreshLok(manual: Bool = false, id: String? = nil, date: String? = nil) {
        var target = manual ? nextTrains.first : lokNeedsWatching()
        if manual, let id {
            target = nextTrains.first(where: { $0.id == id }) ?? NextTrain(id: id, date: date ?? "", start: "", end: "")
        }
        guard let t = target, !lokRefreshing else { return }
        lokRefreshing = true
        Task {
            defer { lokRefreshing = false }
            await lookupLok(t, reloadParking: true)
        }
    }

    private func setInfo(_ id: String, _ change: (inout TrainInfo) -> Void) {
        var i = trainInfo[id] ?? TrainInfo()
        change(&i)
        trainInfo[id] = i
        pushInfoToTopas()
    }

    func pushInfoToTopas() {
        guard let data = try? JSONEncoder().encode(trainInfo), let json = String(data: data, encoding: .utf8) else { return }
        for site in [Site.tog, .dagsverk] {
            views[site]?.evaluateJavaScript("window.__jobbSetInfo && window.__jobbSetInfo(\(json))", in: nil, in: .page, completionHandler: nil)
        }
    }

    // MARK: Hovedløp for neste tog

    private func briefing(_ t: NextTrain) async {
        var problemer: [String] = []

        // 1. Vognopptak og vendingslister fra SharePoint
        let vending = await fetchVognopptak(t, withVending: true)
        if vending.isEmpty { problemer.append("ingen vendingsliste på SharePoint") }

        // 3. Vendingslista (håndskrevet, tekstgjenkjenning) – bekrefter eller erstatter
        var shorts: [String] = []
        for v in vending {
            shorts = await Self.lokFromVendingsliste(pdf: v.data, train: t.id)
            if !shorts.isEmpty { break }
        }
        vendingShorts[t.id] = shorts
        // Last lokparkering på nytt hvis den har vært åpen en stund, ellers leses gamle kort
        await lookupLok(t, problemer: problemer, reloadParking: views[.lok]?.url != nil)
    }

    /// Ser i lokparkering og GTPS hvor loket er. Bruker vendingslista som allerede er lest.
    func lookupLok(_ t: NextTrain, problemer start: [String] = [], reloadParking: Bool = false) async {
        var problemer = start
        let shorts = vendingShorts[t.id] ?? []
        setInfo(t.id) { $0.lokHenter = true }
        defer {
            let f = DateFormatter(); f.dateFormat = "HH:mm"
            let tid = f.string(from: Date())
            setInfo(t.id) { $0.lokHenter = nil; $0.lokHentet = tid }
        }
        if reloadParking, let v = views[.lok] {
            v.reload()
            try? await Task.sleep(for: .milliseconds(800))
        }

        // 2. Lokparkering: kortene viser hvilket tog loket er satt opp til («1234-20:36»)
        struct Kort { var lok: String; var sted: String; var nr: Int; var av: Int; var ute: Bool; var spor: String; var planlagt: String }
        var board: [[String: Any]] = []
        do {
            board = (try await runJS(.lok, file: nil, inline: "return window.__jobbLokBoard ? await window.__jobbLokBoard() : null",
                                     world: .defaultClient, ready: { $0.host?.contains("cnlok.org") == true }) as? [[String: Any]]) ?? []
            if board.isEmpty { problemer.append("lokparkering viste ingen lok") }
        } catch { problemer.append("lokparkering: \(error.localizedDescription)") }
        func cards(where match: (String, [String]) -> Bool) -> [Kort] {
            var out: [Kort] = []
            for g in board {
                let spor = g["spor"] as? String ?? ""
                let kort = g["kort"] as? [[String: Any]] ?? []
                for (i, k) in kort.enumerated() {
                    let lok = k["lok"] as? String ?? ""
                    let info = k["info"] as? [String] ?? []
                    guard match(lok, info) else { continue }
                    let planlagt = k["planlagt"] as? String ?? ""
                    let ute = (k["ute"] as? Bool ?? false) || (g["ute"] as? Bool ?? false)
                    // Kort utenfor sporene: planlagt parkert der, men loket har ikke kommet ennå
                    var sted = ute ? "Ikke på Alnabru ennå" + (planlagt.isEmpty ? "" : " (planlagt \(planlagt))")
                                   : "Alnabru, " + (spor.hasPrefix("R") ? "spor " + spor : spor)
                    if !ute, spor.hasPrefix("R"), kort.count > 1 { sted += " (\(i + 1). fra venstre)" }
                    out.append(Kort(lok: lok, sted: sted, nr: i, av: kort.count, ute: ute, spor: spor, planlagt: planlagt))
                }
            }
            return out
        }
        let trainRe = try? NSRegularExpression(pattern: "(^|[^0-9])" + NSRegularExpression.escapedPattern(for: t.id) + "([^0-9]|$)")
        let oppsatt = cards { _, info in info.contains { trainRe?.firstMatch(in: $0, range: NSRange($0.startIndex..., in: $0)) != nil } }

        // 4. GTPS: fullt loknummer, posisjon og kart
        var vehicles: [GTPSVehicle] = []
        do {
            if let raw = try await runJS(.gtps, file: "gtps-lok", world: .page, ready: { $0.path.hasPrefix("/main.page") }),
               let data = try? JSONSerialization.data(withJSONObject: raw) {
                vehicles = (try? JSONDecoder().decode([GTPSVehicle].self, from: data)) ?? []
            }
        } catch { problemer.append("GTPS: \(error.localizedDescription)") }
        func gtps(_ s: String) -> GTPSVehicle? {
            let m = vehicles.filter { $0.navn == s || $0.navn.hasSuffix("-" + s) || $0.navn.replacingOccurrences(of: "-", with: "").hasSuffix(s.replacingOccurrences(of: "-", with: "")) }
            return m.count == 1 ? m[0] : nil
        }

        var lokNavn: [String] = []
        var steder: [String] = []
        var kilde = ""
        var klar = false
        if !oppsatt.isEmpty {
            klar = oppsatt.allSatisfy { !$0.ute }
            lokNavn = oppsatt.map(\.lok)
            // Står loket på et spor, er det her. Ellers: hvor er det nå (GTPS)?
            for k in oppsatt {
                if k.ute, let v = gtps(k.lok) { steder.append(k.sted + " · nå " + (await Self.describe(v)).lowercasedFirst) }
                else { steder.append(k.sted) }
            }
            kilde = "Lokparkering (oppsatt på \(t.id))"
            let bekreftet = !shorts.isEmpty && shorts.allSatisfy { s in lokNavn.contains { $0.hasSuffix(s) } }
            if bekreftet { kilde += " · stemmer med vendingslista" }
            else if !shorts.isEmpty { kilde += " · vendingslista leses som \(shorts.joined(separator: "+")) – sjekk" }
        } else if !shorts.isEmpty {
            lokNavn = shorts.map { gtps($0)?.navn ?? $0 }
            kilde = "Vendingslista (håndskrift lest automatisk)"
            // står de på Alnabru likevel?
            for s in shorts {
                if let k = cards(where: { lok, _ in lok.hasSuffix(s) }).first { steder.append(k.sted) }
            }
            if !steder.isEmpty { kilde += " · lokparkering"; klar = steder.count == shorts.count && steder.allSatisfy { $0.hasPrefix("Alnabru") } }
        } else if let inTrain = vehicles.first(where: { $0.tog == t.id }) {
            lokNavn = [inTrain.navn]
            kilde = "GTPS (loket går i toget)"
        }

        guard !lokNavn.isEmpty else {
            let why = problemer.isEmpty ? "Fant ikke \(t.id) i lokparkering eller vendingslista" : "Fant ikke loket – " + problemer.joined(separator: "; ")
            setInfo(t.id) { $0.lokStatus = why }
            return
        }
        // Ikke på Alnabru: posisjon fra GTPS
        if steder.isEmpty, let v = lokNavn.compactMap(gtps).first {
            steder = [await Self.describe(v)]
            kilde += " · GTPS"
        }
        var unikeSteder = Array(NSOrderedSet(array: steder)) as? [String] ?? steder
        // to lok på forskjellige steder: si hvilket som er hvor
        if unikeSteder.count > 1, steder.count == lokNavn.count {
            unikeSteder = zip(lokNavn, steder).map { "\($0): \($1)" }
        }
        // Parkering på Alnabru for disse lokene (brukes når du er ferdig for dagen)
        let norm = { (x: String) in x.replacingOccurrences(of: "-", with: "") }
        // Hvert lok for seg: begge lokene kan stå (eller være planlagt) på hvert sitt spor
        var perLok: [(lok: String, spor: String, status: String)] = []
        for n in lokNavn {
            guard let k = cards(where: { lok, _ in !lok.isEmpty && (norm(lok).hasSuffix(norm(n)) || norm(n).hasSuffix(norm(lok))) }).first else { continue }
            if !k.ute, k.spor.hasPrefix("R") { perLok.append((n, k.spor, "står der")) }
            else if k.ute, !k.planlagt.isEmpty { perLok.append((n, k.planlagt, "planlagt")) }
        }
        var unikeSpor: [String] = []
        for p in perLok where !unikeSpor.contains(p.spor) { unikeSpor.append(p.spor) }
        let park: String? = unikeSpor.isEmpty ? nil : unikeSpor.joined(separator: "/")
        let parkStatus: String? = perLok.isEmpty ? nil
            : perLok.allSatisfy({ $0.status == "står der" }) ? "står der"
            : perLok.allSatisfy({ $0.status == "planlagt" }) ? "planlagt" : "delvis"
        let parkDetaljer: String? = perLok.isEmpty ? nil : perLok.map { "\($0.lok): \($0.status == "står der" ? "står på" : "planlagt") \($0.spor)" }.joined(separator: " · ")
            + (perLok.count < lokNavn.count ? " · " + lokNavn.filter { n in !perLok.contains { $0.lok == n } }.map { "\($0): ikke funnet" }.joined(separator: " · ") : "")
        let tekst = "lok " + lokNavn.joined(separator: " + ")
        let sted = unikeSteder.joined(separator: "\n")
        let kart = lokNavn.compactMap(gtps).first?.id
        setInfo(t.id) { 
            $0.lok = LokInfo(tekst: tekst, sted: sted, kilde: kilde, kart: kart, klar: klar, park: park, parkStatus: parkStatus, parkDetaljer: parkDetaljer); $0.lokStatus = nil
            if park != nil { let f = DateFormatter(); f.dateFormat = "HH:mm"; $0.parkTid = f.string(from: Date()) }
        }
        if let kart { openGTPSDefault(kart) }
        lokSummary = "\(t.id): \(tekst)" + (sted.isEmpty ? "" : " (\(sted))")
    }

    /// Henter vognopptaket for et tog (og vendingslistene hvis bedt om). Gir vendingslistene tilbake.
    @discardableResult
    func fetchVognopptak(_ t: NextTrain, withVending: Bool) async -> [(navn: String, data: Data)] {
        guard let res = try? await runJS(.vognopptak, file: "sp-filer", world: .page,
                                         args: ["tog": t.id, "dato": t.date, "medVending": withVending],
                                         ready: { $0.host?.lowercased() == "nsbas.sharepoint.com" }) as? [String: Any] else {
            setInfo(t.id) { if $0.vogn == nil { $0.vognStatus = "Fikk ikke kontakt med SharePoint (innlogget?)" } }
            return []
        }
        if let vo = res["vognopptak"] as? [String: Any], let b64 = vo["data"] as? String, let data = Data(base64Encoded: b64) {
            let navn = vo["navn"] as? String ?? ""
            var info = Self.parseVognopptak(data: data, fileName: navn)
            info.fil = navn + "|" + (vo["endret"] as? String ?? "")
            setInfo(t.id) {
                if let old = $0.vogn?.fil, old != info.fil {
                    let f = DateFormatter(); f.dateFormat = "HH:mm"
                    $0.vognNy = f.string(from: Date())
                }
                $0.vogn = info; $0.vognStatus = nil
            }
        } else {
            setInfo(t.id) { if $0.vogn == nil { $0.vognStatus = "Vognopptaket er ikke lagt ut ennå – sjekker igjen" } }
        }
        let list = (res["vending"] as? [[String: Any]]) ?? []
        return list.compactMap { v in
            guard let b64 = v["data"] as? String, let d = Data(base64Encoded: b64) else { return nil }
            return (v["navn"] as? String ?? "", d)
        }
    }

    // MARK: Standardvisning i FIDO og GTPS

    private func openFIDODefault(_ t: NextTrain) {
        guard !fidoUserNavigated else { return }
        let p = t.date.split(separator: "-")
        guard p.count == 3, let url = URL(string: "https://fido.banenor.no/Rolle/Rute/\(p[2]).\(p[1]).\(p[0])/\(t.id)") else { return }
        let v = view(for: .fido)
        if v.url != url { v.load(URLRequest(url: url)) }
    }

    private func openGTPSDefault(_ id: String) {
        guard !gtpsUserNavigated, let url = URL(string: "https://gtps2.cargonet.no/main.page?currentLocationId=\(id)") else { return }
        view(for: .gtps).load(URLRequest(url: url))
    }

    /// «Kart»-knappen på Tog-siden
    func showOnMap(_ id: String) {
        guard let url = URL(string: "https://gtps2.cargonet.no/main.page?currentLocationId=\(id)") else { return }
        open(url, in: .gtps)
    }

    // MARK: Kjøre skript i en fane når den er klar

    enum World { case page, defaultClient }

    func runJS(_ site: Site, file: String?, inline: String? = nil, world: World, args: [String: Any] = [:],
               ready: @escaping (URL) -> Bool) async throws -> Any? {
        let js: String
        if let inline { js = inline }
        else {
            guard let file,
                  let url = Bundle.main.url(forResource: file, withExtension: "js") ?? Bundle.main.url(forResource: file, withExtension: "js", subdirectory: "Scripts"),
                  let s = try? String(contentsOf: url, encoding: .utf8) else { throw NSError(domain: "Jobb", code: 3) }
            js = s
        }
        let v = view(for: site)
        // vent til siden er lastet på riktig sted (maks 25 s)
        for _ in 0..<50 {
            if !v.isLoading, let u = v.url, ready(u) { break }
            try await Task.sleep(for: .milliseconds(500))
        }
        guard !v.isLoading, let u = v.url, ready(u) else { throw NSError(domain: "Jobb", code: 4, userInfo: [NSLocalizedDescriptionKey: "\(site.title) er ikke innlogget"]) }
        return try await v.callAsyncJavaScript(js, arguments: args, in: nil, contentWorld: world == .page ? .page : .defaultClient)
    }

    // MARK: Lesing av PDF-er

    /// Vognopptak (CargoNet «Godsvognopptak til lokfører»): summene på «Totalt for toget».
    nonisolated static func parseVognopptak(data: Data, fileName: String) -> VognInfo {
        let text = PDFDocument(data: data)?.string ?? ""
        func num(_ label: String) -> Int? {
            guard let r = text.range(of: label + #"[^\d\n]{0,40}(\d+)"#, options: [.regularExpression, .caseInsensitive]) else { return nil }
            let digits = text[r].reversed().prefix { $0.isNumber }.reversed()
            return Int(String(digits))
        }
        var v = VognInfo()
        v.lengde = num(#"Sum lengde inkl\.? lok"#)
        v.vekt = num(#"Sum togvekt inkl\.? lok"#)
        v.bremseprosent = num(#"Bremseprosent inkl\.? lok"#)
        v.sth = num(#"Største tillatte hastighet"#)
        if let r = text.range(of: #"Bremsegruppe:?\s*([GPR])\b"#, options: .regularExpression) {
            v.bremsegruppe = String(text[r].last!)
        }
        if let r = text.range(of: #"\b(BR-?\s?\d{3}(\.\d)?|EL\s?\d{2}|El\s?\d{2}|Di\s?\d|ED\s?\d{3}|CD\s?\d{3}|T68|TME)\b"#, options: .regularExpression) {
            v.loktype = String(text[r])
        }
        if let r = fileName.range(of: #"Laget [\d.]+ [\d.]+"#, options: .regularExpression) {
            let parts = fileName[r].split(separator: " ")
            if parts.count == 3 { v.laget = parts[1] + " kl. " + parts[2].replacingOccurrences(of: ".", with: ":") }
        }
        return v
    }

    /// Vendingslista er skannet med håndskrevne loknummer. Finn raden der toget står under
    /// «Til tog» og les loknummeret til venstre for det.
    nonisolated static func lokFromVendingsliste(pdf: Data, train: String) async -> [String] {
        guard let doc = PDFDocument(data: pdf) else { return [] }
        for i in 0..<doc.pageCount {
            guard let page = doc.page(at: i) else { continue }
            let box = page.bounds(for: .mediaBox)
            let scale = 2400 / max(box.width, box.height)
            let img = page.thumbnail(of: CGSize(width: box.width * scale, height: box.height * scale), for: .mediaBox)
            guard let cg = img.cgImage else { continue }
            let obs = await recognize(cg)
            let trainRe = try? NSRegularExpression(pattern: "(^|[^0-9])" + NSRegularExpression.escapedPattern(for: train) + "([^0-9]|$)")
            let hits = obs.filter { o in trainRe?.firstMatch(in: o.text, range: NSRange(o.text.startIndex..., in: o.text)) != nil }
            // «Til tog» står i høyre halvdel av tabellen
            guard let til = hits.max(by: { $0.box.midX < $1.box.midX }), til.box.midX > 0.4 else { continue }
            let rowH = max(til.box.height, 0.008)
            let cands = obs.filter { o in
                abs(o.box.midY - til.box.midY) < rowH * 0.9 &&
                o.box.maxX <= til.box.minX + 0.02 && o.box.maxX >= til.box.minX - 0.2 && o !== til
            }
            var numbers: [String] = []
            for c in cands.sorted(by: { $0.box.minX < $1.box.minX }) {
                // klokkeslett (ank.) kan bli lest sammen med loknummeret: ta dem bort først
                let cleaned = c.text.replacing(#/\d{1,2}[:.]\d{2}/#, with: " ")
                    .replacingOccurrences(of: "O", with: "0").replacingOccurrences(of: "o", with: "0")
                    .replacingOccurrences(of: "l", with: "1").replacingOccurrences(of: "I", with: "1")
                for m in cleaned.matches(of: #/\d{3,4}/#) { numbers.append(String(m.output)) }
            }
            if !numbers.isEmpty { return numbers }
        }
        return []
    }

    final class OCRBox { let text: String; let box: CGRect; init(_ t: String, _ b: CGRect) { text = t; box = b } }

    nonisolated static func recognize(_ image: CGImage) async -> [OCRBox] {
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        req.usesLanguageCorrection = false
        req.recognitionLanguages = ["nb-NO", "en-US"]
        do { try VNImageRequestHandler(cgImage: image).perform([req]) } catch { return [] }
        // Vision har origo nede til venstre; snu til oppe til venstre
        return (req.results ?? []).compactMap { o in
            guard let t = o.topCandidates(1).first?.string else { return nil }
            let b = o.boundingBox
            return OCRBox(t, CGRect(x: b.minX, y: 1 - b.maxY, width: b.width, height: b.height))
        }
    }

    /// «Ved Hønefoss», «Mellom Drammen og Hokksund» eller «Nær Hønefoss» (stedsnavn fra posisjonen)
    nonisolated static func describe(_ v: GTPSVehicle) async -> String {
        var s = ""
        if !v.ved.isEmpty { s = "Ved \(v.ved)" }
        else if !v.forrige.isEmpty && !v.neste.isEmpty { s = "Mellom \(v.forrige) og \(v.neste)" }
        else if v.lat != 0 {
            let loc = CLLocation(latitude: v.lat, longitude: v.lng)
            if let p = try? await CLGeocoder().reverseGeocodeLocation(loc, preferredLocale: Locale(identifier: "nb_NO")).first {
                s = "Nær " + (p.locality ?? p.subAdministrativeArea ?? p.name ?? "ukjent sted")
            }
        }
        if v.fart > 2 { s += s.isEmpty ? "I fart" : " · i fart" }
        if v.tid > 0 {
            let d = Date(timeIntervalSince1970: v.tid / 1000)
            if Date().timeIntervalSince(d) > 2 * 3600 {
                let f = DateFormatter(); f.locale = Locale(identifier: "nb_NO"); f.dateFormat = "d. MMM 'kl.' HH:mm"
                s += " (posisjon fra \(f.string(from: d)))"
            }
        }
        return s
    }
}


extension String {
    var lowercasedFirst: String { prefix(1).lowercased() + dropFirst() }
}

// MARK: - Til widgeten «Neste tog» (samme JobbWidgetData ligger i JobbWidgets/JobbWidgets.swift – hold dem like)

struct JobbWidgetTog: Codable, Equatable {
    var id: String
    var start: Date
    var slutt: Date
    var oppmote: Date?
    var fra: String
    var til: String
    var dv: String
}

struct JobbWidgetData: Codable, Equatable {
    var tog: [JobbWidgetTog] = []

    static func les() -> JobbWidgetData {
        guard let d = JobbWidgetLager.les(),
              let v = try? JSONDecoder().decode(JobbWidgetData.self, from: d) else { return JobbWidgetData() }
        return v
    }

    @MainActor
    static func publiser(_ list: [NextTrain]) {
        let p = { (s: String) -> Date? in WebStore.iso(s) }
        let tog = list.compactMap { t -> JobbWidgetTog? in
            guard let a = p(t.start), let b = p(t.end) else { return nil }
            return JobbWidgetTog(id: t.id, start: a, slutt: b, oppmote: t.oppmoteDate, fra: t.fra, til: t.til, dv: t.dv)
        }
        let d = JobbWidgetData(tog: tog)
        guard d != les(), let data = try? JSONEncoder().encode(d) else { return }
        JobbWidgetLager.skriv(data)
        WidgetCenter.shared.reloadAllTimelines()
    }
}

/// Lagres i den delte nøkkelringen (samme gruppe som Almanakk bruker), ikke i en app-gruppe:
/// Jobb signeres i skyen ved opplasting, og det tåler ikke app-grupper (Tor 1.12.2026).
enum JobbWidgetLager {
    static let gruppe = "58JTXHRBED.no.sparhell.almanakk.shared"
    static let konto = "jobb.widget"
    private static var sok: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "no.sparhell.jobb.widget",
         kSecAttrAccount as String: konto, kSecAttrAccessGroup as String: gruppe]
    }
    static func les() -> Data? {
        var q = sok; q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        var r: AnyObject?
        return SecItemCopyMatching(q as CFDictionary, &r) == errSecSuccess ? r as? Data : nil
    }
    static func skriv(_ d: Data) {
        let st = SecItemUpdate(sok as CFDictionary, [kSecValueData as String: d] as CFDictionary)
        if st == errSecItemNotFound {
            var q = sok; q[kSecValueData as String] = d; q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            SecItemAdd(q as CFDictionary, nil)
        }
    }
    /// Brukes av «Slett alt på denne telefonen».
    static func slett() { SecItemDelete(sok as CFDictionary) }
}
