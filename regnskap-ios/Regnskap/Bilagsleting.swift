import PhotosUI
import SwiftUI
import UIKit

// Bilagsleting (0.9, Tor 5.12.2026: «Når det mangler bilag så søk på kasserereposten … Og sjekk meldingsappene»).
// Under en banklinje uten bilag viser appen det som er funnet med samme beløp (eller fra samme person):
//  • kasserer-e-posten (RPC regnskap_bilagsok, med tekst fra PDF-vedlegg), også kvitteringer som står i selve e-posten
//  • kvitteringer den daglige gjennomgangen har funnet i meldinger (Beeper: foreningschatter og samtaler med den det gjelder)
// «Hent» legger bilaget i Fiken-innboksen. Ingenting føres uten at Tor registrerer linja selv.

struct FunnetBilag: Decodable {
    var epost: [FunnetEpost]
    var meldinger: [FunnetMelding]
}

struct FunnetEpost: Decodable, Identifiable, Hashable {
    var id: String
    var dato: String?
    var fra_navn: String?
    var fra: String?
    var emne: String?
    var tekst: String?
    var belop_treff: Bool?
    var i_teksten: Bool?
    var vedlegg: [FunnetVedlegg]?
    var avsender: String { fra_navn?.isEmpty == false ? fra_navn! : (fra ?? "Ukjent") }
}

struct FunnetVedlegg: Decodable, Identifiable, Hashable {
    var id: Int
    var filnavn: String?
    var mime: String?
    var treff: Bool?
    var sendt: String?
    var erBilag: Bool {
        let n = (filnavn ?? "").lowercased(), m = (mime ?? "").lowercased()
        return m.hasPrefix("application/pdf") || m.hasPrefix("image/") || n.hasSuffix(".pdf") || n.hasSuffix(".jpg")
            || n.hasSuffix(".jpeg") || n.hasSuffix(".png") || n.hasSuffix(".xml")
    }
}

struct FunnetMelding: Decodable, Identifiable, Hashable {
    var id: Int
    var kilde: String?
    var chat: String?
    var avsender: String?
    var dato: String?
    var tekst: String?
    var belop: Double?
    var beskrivelse: String?
    var filnavn: String?
    var mime: String?
    var sendt_fiken: String?
    /// false: den daglige gjennomgangen fant kvitteringen, men kunne ikke ta med fila – Tor velger bildet fra Bilder
    var har_fil: Bool?
}

/// Treff i HELE kasserer-postkassen (Gmail-søk via Edge-funksjonen regnskap-mottak, også innholdet i PDF-er)
struct FunnetPost: Decodable, Identifiable, Hashable {
    var uid: Int
    var dato: String?
    var fra_navn: String?
    var fra: String?
    var emne: String?
    var tekst: String?
    var belop_treff: Bool?
    /// 0.11: beløpet er sjekket av oss (hovedbeløpet i e-posten/PDF-en), ikke bare av Gmail-søket
    var sjekket: Bool?
    /// Dokumentets hovedbeløp når det IKKE er likt banklinja (f.eks. strømregningen på 3 238,33 mot en linje på 580)
    var annet_belop: Double?
    /// Én linje om hva dette er: «Strømregning fra Entelios AS for feriehjemmet Granholtet … · videresendt av deg til …»
    var kontekst: String?
    var vedlegg: [PostVedlegg]
    var id: Int { uid }
    var avsender: String { fra_navn?.isEmpty == false ? fra_navn! : (fra ?? "Ukjent") }
    struct PostVedlegg: Decodable, Hashable { var indeks: Int; var filnavn: String; var mime: String }
    struct Svar: Decodable { var epost: [FunnetPost] }
    /// Som FunnetEpost, så PDF-en av teksten kan lages likt
    var somEpost: FunnetEpost { FunnetEpost(id: "\(uid)", dato: dato, fra_navn: fra_navn, fra: fra, emne: emne, tekst: tekst,
                                            belop_treff: belop_treff, i_teksten: belop_treff, vedlegg: []) }
}

/// Seksjonen «Funnet i e-post og meldinger» på banklinja
struct FunnetSeksjon: View {
    let linje: Banklinje
    let mottaker: String?
    /// Kalles med filnavnet når et bilag er lagt i Fiken-innboksen, så banklinja kan velge det
    let hentet: (String) async -> Void

    @State private var funnet: FunnetBilag?
    @State private var post: [FunnetPost]?
    @State private var bildeFor: FunnetMelding?
    @State private var bildeValg: PhotosPickerItem?
    @State private var jobber: Set<String> = []
    @State private var ferdig: Set<String> = []
    @State private var feil: String?

    private var belop: Double { abs(linje.belop) }

    var body: some View {
        Section {
            if funnet == nil {
                HStack { ProgressView(); Text("Leter i e-post og meldinger …").foregroundStyle(.secondary) }
            } else if rader.isEmpty {
                Text("Fant ingenting med samme beløp i kasserer-e-posten eller i meldingene.")
                    .foregroundStyle(.secondary)
            }
            ForEach(rader) { r in rad(r) }
            if let feil { Text(feil).font(.footnote).foregroundStyle(.red) }
        } header: {
            Text("Funnet i e-post og meldinger")
        } footer: {
            Text("Hele kasserer-e-posten (også innholdet i PDF-er – beløpet sjekkes mot det som faktisk skal betales) og kvitteringer den daglige gjennomgangen har funnet i meldingene. «Hent» legger bilaget i Fiken-innboksen.")
        }
        .task { await last() }
        .photosPicker(isPresented: Binding(get: { bildeFor != nil }, set: { if !$0 && bildeValg == nil { bildeFor = nil } }),
                      selection: $bildeValg, matching: .images)
        .onChange(of: bildeValg) { _, valg in
            guard let valg, let m = bildeFor else { return }
            bildeValg = nil
            bildeFor = nil
            Task { await kjor("m\(m.id)") { try await lastOppBilde(valg, for: m) } }
        }
    }

    // MARK: Rader

    private enum Rad: Identifiable {
        case vedlegg(FunnetEpost, FunnetVedlegg)
        case epost(FunnetEpost)
        case melding(FunnetMelding)
        case post(FunnetPost, FunnetPost.PostVedlegg)
        case postTekst(FunnetPost)
        var id: String {
            switch self {
            case .vedlegg(_, let v): "v\(v.id)"
            case .epost(let e): "e\(e.id)"
            case .melding(let m): "m\(m.id)"
            case .post(let p, let v): "p\(p.uid)-\(v.indeks)"
            case .postTekst(let p): "t\(p.uid)"
            }
        }
    }

    private var rader: [Rad] {
        guard let f = funnet else { return [] }
        var ut: [Rad] = f.meldinger.map { .melding($0) }
        // Hele postkassen (Gmail-søk) når den svarer; ellers kopien i Supabase (fra november)
        if let post {
            for p in post {
                if !p.vedlegg.isEmpty { ut += p.vedlegg.map { .post(p, $0) } }
                else if p.belop_treff == true { ut.append(.postTekst(p)) }
            }
            return ut
        }
        for e in f.epost {
            let bilag = (e.vedlegg ?? []).filter(\.erBilag)
            let medTreff = bilag.filter { $0.treff == true }
            if !medTreff.isEmpty { ut += medTreff.map { .vedlegg(e, $0) } }
            else if e.i_teksten == true { ut.append(.epost(e)) }
            else if !bilag.isEmpty { ut += bilag.map { .vedlegg(e, $0) } }   // fra samme person, uten beløpstreff
        }
        return ut
    }

    @ViewBuilder private func rad(_ r: Rad) -> some View {
        switch r {
        case .melding(let m):
            let samme = m.belop.map { abs($0 - belop) < 0.005 } ?? false
            let visning = Linje(ikon: "message", tittel: m.avsender ?? "Melding",
                              under: [m.chat, kortDato(m.dato), m.beskrivelse].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "),
                              merke: samme ? "Samme beløp" : nil)
            if m.har_fil == false {
                visning
                if jobber.contains(r.id) {
                    HStack { ProgressView(); Text("Legger i Fiken-innboksen …").foregroundStyle(.secondary) }
                } else if ferdig.contains(r.id) {
                    Label("Lagt i Fiken-innboksen", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                } else {
                    Button("Velg bildet fra Bilder", systemImage: "photo.on.rectangle") { bildeFor = m }
                }
            } else {
                NavigationLink { MeldingsbilagVisning(m: m) } label: { visning }
                knappRad(r.id, sendt: m.sendt_fiken != nil) { try await hentMelding(m) }
            }
        case .post(let p, let v):
            NavigationLink {
                PostVedleggVisning(uid: p.uid, indeks: v.indeks, navn: v.filnavn)
            } label: {
                Linje(ikon: "paperclip", tittel: v.filnavn, under: postUnder(p), kontekst: p.kontekst,
                      merke: postMerke(p), merkeFarge: p.belop_treff == true ? .green : .orange)
            }
            knappRad(r.id, sendt: false) {
                try await API.mottak("epost-til-fiken", ["uid": p.uid, "indeks": v.indeks])
                await hentet(v.filnavn)
            }
        case .postTekst(let p):
            NavigationLink {
                EpostVisning(e: p.somEpost)
            } label: {
                Linje(ikon: "envelope", tittel: p.emne ?? "E-post",
                      under: "\(p.avsender) · \(kortDato(p.dato)) · kvitteringen står i e-posten", kontekst: p.kontekst, merke: "Samme beløp")
            }
            knappRad(r.id, sendt: false, tekst: "Lagre e-posten som bilag") { try await hentEpostSomPDF(p.somEpost) }
        case .vedlegg(let e, let v):
            NavigationLink {
                FilVisning(vedlegg: v.id, navn: v.filnavn ?? "Vedlegg")
            } label: {
                Linje(ikon: "paperclip", tittel: v.filnavn ?? "Vedlegg",
                      under: "E-post fra \(e.avsender) · \(kortDato(e.dato))", merke: v.treff == true ? "Samme beløp" : nil)
            }
            knappRad(r.id, sendt: v.sendt != nil) { try await hentVedlegg(v) }
        case .epost(let e):
            NavigationLink {
                EpostVisning(e: e)
            } label: {
                Linje(ikon: "envelope", tittel: e.emne ?? "E-post",
                      under: "\(e.avsender) · \(kortDato(e.dato)) · kvitteringen står i e-posten", merke: "Samme beløp")
            }
            knappRad(r.id, sendt: false, tekst: "Lagre e-posten som bilag") { try await hentEpostSomPDF(e) }
        }
    }

    /// Egen rad med «Hent» under hvert funn (tydeligere enn en liten knapp inni raden)
    @ViewBuilder private func knappRad(_ id: String, sendt: Bool, tekst: String = "Hent til Fiken-innboksen",
                                       _ handling: @escaping () async throws -> Void) -> some View {
        if jobber.contains(id) {
            HStack { ProgressView(); Text("Legger i Fiken-innboksen …").foregroundStyle(.secondary) }
        } else if ferdig.contains(id) {
            Label("Lagt i Fiken-innboksen", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        } else {
            Button(sendt ? "\(tekst) (igjen)" : tekst, systemImage: "tray.and.arrow.down") { Task { await kjor(id, handling) } }
        }
    }

    /// Avsender og dato (konteksten står på egen linje)
    private func postUnder(_ p: FunnetPost) -> String {
        p.kontekst == nil ? "E-post fra \(p.avsender) · \(kortDato(p.dato)) · \(p.emne ?? "")" : "E-post fra \(p.avsender) · \(kortDato(p.dato))"
    }

    /// 0.11: «Samme beløp» bare når vi selv har sjekket hovedbeløpet. Ellers sier vi hva dokumentet faktisk gjelder.
    private func postMerke(_ p: FunnetPost) -> String? {
        if p.belop_treff == true { return "Samme beløp" }
        if let a = p.annet_belop { return "Annet beløp: \(kr(a)) – ikke \(kr(belop))" }
        return p.sjekket == false ? "Fra samme person – beløpet står ikke i e-posten" : "Fra samme person – annet beløp"
    }

    private func kr(_ v: Double) -> String {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "nb_NO"); f.numberStyle = .decimal; f.minimumFractionDigits = 2; f.maximumFractionDigits = 2
        return (f.string(from: NSNumber(value: v)) ?? String(format: "%.2f", v)) + " kr"
    }

    private struct Linje: View {
        let ikon: String
        let tittel: String
        let under: String
        var kontekst: String? = nil
        let merke: String?
        var merkeFarge: Color = .green
        var body: some View {
            HStack(spacing: 12) {
                Image(systemName: ikon).foregroundStyle(.tint).frame(width: 24).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(tittel).lineLimit(1)
                    if let kontekst { Text(kontekst).font(.subheadline).lineLimit(3) }
                    Text(under).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                    if let merke { Text(merke).font(.caption.weight(.semibold)).foregroundStyle(merkeFarge) }
                }
            }
        }
    }

    // MARK: Handlinger

    private func last() async {
        let dato = String(linje.dato.prefix(10)), navn = mottaker ?? linje.tittel
        async let gmail = hentPost(dato: dato, navn: navn)
        do {
            let d = try await API.rpc("regnskap_bilagsok", ["p_belop": belop, "p_dato": dato, "p_navn": navn])
            funnet = try JSONDecoder().decode(FunnetBilag.self, from: d)
        } catch {
            funnet = FunnetBilag(epost: [], meldinger: [])
            feil = error.localizedDescription
        }
        post = await gmail
    }

    private func hentPost(dato: String, navn: String) async -> [FunnetPost]? {
        guard let svar = try? await API.mottak("epost-sok", ["belop": belop, "dato": dato, "navn": navn]) else { return nil }
        return try? JSONDecoder().decode(FunnetPost.Svar.self, from: svar.0).epost
    }

    /// Tor har lagret bildet fra chatten i Bilder og valgt det her: lastes opp til Fiken-innboksen som JPEG
    private func lastOppBilde(_ valg: PhotosPickerItem, for m: FunnetMelding) async throws {
        guard let data = try await valg.loadTransferable(type: Data.self) else { throw API.Feil(errorDescription: "Fikk ikke tak i bildet") }
        let jpeg = UIImage(data: data)?.jpegData(compressionQuality: 0.85) ?? data
        let navn = "Kvittering \(m.avsender ?? "") \(kortDato(m.dato)).jpg".replacingOccurrences(of: "/", with: "-")
        try await API.funksjon("last_opp", ["navn": navn, "base64": jpeg.base64EncodedString(), "type": "image/jpeg",
                                            "beskrivelse": [m.avsender, m.chat, m.beskrivelse].compactMap { $0 }.joined(separator: " – ")])
        _ = try? await API.rpc("regnskap_meldingsbilag_sendt", ["p_id": m.id])
        await hentet(navn)
    }

    private func kjor(_ id: String, _ handling: @escaping () async throws -> Void) async {
        jobber.insert(id)
        defer { jobber.remove(id) }
        feil = nil
        do {
            try await handling()
            ferdig.insert(id)
        } catch { feil = error.localizedDescription }
    }

    private func hentMelding(_ m: FunnetMelding) async throws {
        try await API.mottak("til-fiken", ["id": m.id])
        await hentet(m.filnavn ?? "")
    }

    private func hentVedlegg(_ v: FunnetVedlegg) async throws {
        _ = try await API.handling("send_til_innboks", ["vedlegg_id": v.id, "igjen": v.sendt != nil])
        await hentet(v.filnavn ?? "")
    }

    private func hentEpostSomPDF(_ e: FunnetEpost) async throws {
        let navn = "E-post \(kortDato(e.dato)) – \((e.emne ?? "kvittering").prefix(60)).pdf".replacingOccurrences(of: "/", with: "-")
        let pdf = EpostPDF.lag(e)
        try await API.funksjon("last_opp", ["navn": navn, "base64": pdf.base64EncodedString(), "type": "application/pdf",
                                            "beskrivelse": "E-post fra \(e.avsender)"])
        await hentet(navn)
    }
}

// MARK: - Visninger

/// Kvittering fra en melding (bilde eller PDF), vist med Hurtigvisning
struct MeldingsbilagVisning: View {
    let m: FunnetMelding
    @State private var url: URL?
    @State private var feil: String?

    var body: some View {
        Group {
            if let url { Hurtigvisning(url: url).ignoresSafeArea(edges: .bottom) }
            else if let feil { ContentUnavailableView("Kunne ikke åpne bilaget", systemImage: "doc.questionmark", description: Text(feil)) }
            else { ProgressView("Henter …") }
        }
        .navigationTitle(m.avsender ?? "Melding")
        .navigationSubtitle([m.chat, kortDato(m.dato)].compactMap { $0 }.joined(separator: " · "))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            do {
                let (data, _) = try await API.mottak("fil", ["id": m.id])
                let mappe = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
                try FileManager.default.createDirectory(at: mappe, withIntermediateDirectories: true)
                var navn = (m.filnavn ?? "bilag").replacingOccurrences(of: "/", with: "-")
                if !navn.contains(".") { navn += (m.mime ?? "").contains("pdf") ? ".pdf" : ".jpg" }
                let fil = mappe.appendingPathComponent(navn)
                try data.write(to: fil)
                url = fil
            } catch { feil = error.localizedDescription }
        }
    }
}

/// Vedlegg fra kasserer-postkassen (hentes direkte fra Gmail når det åpnes)
struct PostVedleggVisning: View {
    let uid: Int
    let indeks: Int
    let navn: String
    @State private var url: URL?
    @State private var feil: String?
    var body: some View {
        Group {
            if let url { Hurtigvisning(url: url).ignoresSafeArea(edges: .bottom) }
            else if let feil { ContentUnavailableView("Kunne ikke åpne vedlegget", systemImage: "doc.questionmark", description: Text(feil)) }
            else { ProgressView("Henter fra e-posten …") }
        }
        .navigationTitle(navn)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            do {
                let (data, _) = try await API.mottak("epost-fil", ["uid": uid, "indeks": indeks])
                let mappe = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
                try FileManager.default.createDirectory(at: mappe, withIntermediateDirectories: true)
                let fil = mappe.appendingPathComponent(navn.replacingOccurrences(of: "/", with: "-"))
                try data.write(to: fil)
                url = fil
            } catch { feil = error.localizedDescription }
        }
    }
}

/// E-post der kvitteringen står i selve teksten
struct EpostVisning: View {
    let e: FunnetEpost
    var body: some View {
        List {
            Section {
                LabeledContent("Fra", value: e.avsender)
                LabeledContent("Dato", value: kortDato(e.dato))
                if let emne = e.emne { LabeledContent("Emne", value: emne) }
            }
            Section { Text(e.tekst ?? "").textSelection(.enabled) }
        }
        .navigationTitle(e.emne ?? "E-post")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Lager en enkel PDF av en e-post (A4, systemskrift), laget på telefonen – ingen KI-kreditter
enum EpostPDF {
    static func lag(_ e: FunnetEpost) -> Data {
        let side = CGRect(x: 0, y: 0, width: 595, height: 842)
        let marg: CGFloat = 50
        let tekst = NSMutableAttributedString()
        let hode: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 10), .foregroundColor: UIColor.darkGray]
        tekst.append(NSAttributedString(string: "Fra: \(e.avsender)\(e.fra.map { " <\($0)>" } ?? "")\nDato: \(datoTekst(e.dato))\nEmne: \(e.emne ?? "")\n\n", attributes: hode))
        tekst.append(NSAttributedString(string: e.tekst ?? "", attributes: [.font: UIFont.systemFont(ofSize: 11), .foregroundColor: UIColor.black]))
        let ramme = side.insetBy(dx: marg, dy: marg)
        return UIGraphicsPDFRenderer(bounds: side).pdfData { ctx in
            let lager = NSTextStorage(attributedString: tekst)
            let layout = NSLayoutManager()
            lager.addLayoutManager(layout)
            var ferdig = false
            while !ferdig {
                let boks = NSTextContainer(size: ramme.size)
                layout.addTextContainer(boks)
                let omrade = layout.glyphRange(for: boks)
                ctx.beginPage()
                layout.drawBackground(forGlyphRange: omrade, at: ramme.origin)
                layout.drawGlyphs(forGlyphRange: omrade, at: ramme.origin)
                ferdig = NSMaxRange(omrade) >= layout.numberOfGlyphs || omrade.length == 0
            }
        }
    }
}
