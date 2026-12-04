import SwiftUI

/// En banklinje i Superføring
struct Banklinje: Identifiable, Hashable {
    let id: Int
    let tittel: String
    let tekst: String
    let dato: String
    let belop: Double
    let ignorert: Bool
    let mottaker: String?
    let linjetype: String

    init(_ j: J) {
        id = j["id"].i ?? 0
        tittel = j["tittel"].s ?? ""
        tekst = j["tekst"].s ?? ""
        dato = j["besteDato"].s ?? j["dato"].s ?? ""
        belop = j["besteBelop"].d ?? j["linjeBelop"].d ?? 0
        ignorert = j["ignorert"].b
        mottaker = j["motpartInfo"]["tekst"].s
        linjetype = j["linjetype"].s ?? "overforing"
    }
}

struct Bankkontovalg: Identifiable, Hashable {
    let id: Int
    let navn: String
    let kontokode: String
    let nye: Int
}

/// Superføring: banklinjene som ikke er ført, med Fikens forslag og vårt eget bilagssøk.
struct BankView: View {
    @EnvironmentObject var web: FikenWeb
    @EnvironmentObject var store: Store
    @State private var kontoer: [Bankkontovalg] = []
    @State private var valgt: Bankkontovalg?
    @State private var linjer: [Banklinje] = []
    @State private var laster = false
    @State private var feil: String?
    @State private var visInnlogging = false
    @State private var sok = ""

    private var synlige: [Banklinje] {
        let a = linjer.filter { !$0.ignorert }
        return sok.isEmpty ? a : a.filter { "\($0.tittel) \($0.tekst) \(belopTekst(abs($0.belop)))".localizedCaseInsensitiveContains(sok) }
    }
    private var ignorerte: [Banklinje] { linjer.filter(\.ignorert) }

    var body: some View {
        NavigationStack {
            List {
                if web.innlogget != true {
                    Section {
                        Button {
                            visInnlogging = true
                        } label: {
                            Label("Logg inn på Fiken", systemImage: "person.crop.circle.badge.checkmark")
                        }
                    } footer: {
                        Text("Banklinjene og Superføring hentes fra Fiken-nettsiden med din vanlige Fiken-innlogging. Bruk e-post og passord (Google-innlogging virker ikke inne i apper), og kryss av for «Husk meg».")
                    }
                } else {
                    if let feil { Section { Text(feil).foregroundStyle(.red) } }
                    if linjer.isEmpty && !laster && feil == nil {
                        ContentUnavailableView("Alt er ført", systemImage: "checkmark.circle")
                            .listRowBackground(Color.clear)
                    }
                    if !synlige.isEmpty {
                        Section("\(synlige.count) linjer å føre") {
                            ForEach(synlige) { l in
                                NavigationLink(value: l) { LinjeRad(l: l) }
                                    .swipeActions(edge: .trailing) {
                                        Button { Task { await ignorer(l, true) } } label: { Label("Ignorer", systemImage: "eye.slash") }
                                            .tint(.gray)
                                    }
                            }
                        }
                    }
                    if !ignorerte.isEmpty && sok.isEmpty {
                        Section("Ignorert") {
                            ForEach(ignorerte) { l in
                                NavigationLink(value: l) { LinjeRad(l: l).opacity(0.5) }
                                    .swipeActions(edge: .trailing) {
                                        Button { Task { await ignorer(l, false) } } label: { Label("Vis igjen", systemImage: "eye") }
                                    }
                            }
                        }
                    }
                }
            }
            .navigationTitle(valgt?.navn ?? "Bank")
            .navigationSubtitle(laster ? "Henter fra Fiken …" : "")
            .navigationDestination(for: Banklinje.self) { l in
                BanklinjeView(linje: l, konto: valgt) { Task { await last() } }
            }
            .searchable(text: $sok, prompt: "Tekst eller beløp")
            .refreshable { await last(samleNye: true) }
            .toolbar {
                if web.innlogget == true, kontoer.count > 1 {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            Picker("Bankkonto", selection: $valgt) {
                                ForEach(kontoer) { k in
                                    Text(k.nye > 0 ? "\(k.navn) (\(k.nye))" : k.navn).tag(Bankkontovalg?.some(k))
                                }
                            }
                            Divider()
                            Button("Logg ut av Fiken", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                                Task { await web.loggUt() }
                            }
                        } label: {
                            Label("Bankkonto", systemImage: "building.columns")
                        }
                    }
                }
            }
            .sheet(isPresented: $visInnlogging) {
                FikenInnlogging { Task { await last(samleNye: true) } }
            }
            .task {
                if web.innlogget == nil { await web.sjekk() }
                if web.innlogget == true, linjer.isEmpty { await last(samleNye: true) }
            }
            .onChange(of: valgt) { _, _ in Task { await last() } }
            .onChange(of: web.innlogget) { _, ny in if ny == true, linjer.isEmpty { Task { await last(samleNye: true) } } }
        }
    }

    private func last(samleNye: Bool = false) async {
        guard web.innlogget == true, !laster else { return }
        laster = true
        defer { laster = false }
        feil = nil
        do {
            if kontoer.isEmpty {
                let k = try await web.get("bank/bkbf/kontoer")
                kontoer = k.a.compactMap { j in
                    guard let id = j["bankkontoId"].i, !j["bankkontoInfo"]["inaktiv"].b else { return nil }
                    return Bankkontovalg(id: id, navn: j["kontonavn"].s ?? j["bankkontoInfo"]["navn"].s ?? "Konto",
                                         kontokode: j["kontokode"].s ?? j["bankkontoInfo"]["kontokode"].s ?? "",
                                         nye: j["antallNyeLinjer"].i ?? 0)
                }
                if valgt == nil {
                    valgt = kontoer.first { $0.kontokode == "1920:10001" } ?? kontoer.first
                    return // onChange laster linjene
                }
            }
            guard let konto = valgt else { return }
            if samleNye { _ = try? await web.post("bank/bkbf/samleNyeKontoutskriftlinjer?bankkonto=\(konto.id)") }
            var alle: [Banklinje] = []
            var side = 0
            while side < 20 {
                let s = try await web.get("bank/bkbf/linjer?bankkonto=\(konto.id)&inkluderBehandlet=false&inkluderIgnorert=true&nyesteForst=true&pageNumber=\(side)")
                let nye = s["data"].a.map(Banklinje.init)
                alle += nye
                let tot = s["totalResults"].i ?? 0
                if nye.isEmpty || alle.count >= tot { break }
                side += 1
            }
            linjer = alle
        } catch {
            feil = error.localizedDescription
        }
    }

    private func ignorer(_ l: Banklinje, _ ja: Bool) async {
        do {
            try await web.post("bank/bkbf/kontoutskriftAnalysertLinje/\(l.id)?ignorert=\(ja)")
            await last()
            if ja {
                store.vis(.init(tekst: "Ignorert") { [web] in
                    _ = try? await web.post("bank/bkbf/kontoutskriftAnalysertLinje/\(l.id)?ignorert=false")
                })
            }
        } catch { feil = error.localizedDescription }
    }
}

struct LinjeRad: View {
    let l: Banklinje
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text(l.tittel).lineLimit(1)
                Spacer()
                Text(kr(l.belop)).monospacedDigit().foregroundStyle(l.belop > 0 ? .green : .primary)
            }
            HStack {
                Text(l.tekst).lineLimit(1)
                Spacer()
                Text(datoTekst(l.dato))
            }
            .font(.subheadline).foregroundStyle(.secondary)
        }
    }
}
