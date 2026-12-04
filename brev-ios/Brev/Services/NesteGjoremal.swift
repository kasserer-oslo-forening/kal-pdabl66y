import Foundation
import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Ett gjøremål øverst i innboksen (Tor 4.12.2026): en liten linje du kan trykke på for å åpne
/// gjøremålet i Gjøreliste, eller huke av der og da.
///
/// Hvilket gjøremål velges gratis i databasen (`brev_neste_gjoremal`, ingen KI-kreditter), ut fra det
/// som mest sannsynlig får Tor i gang akkurat nå:
/// - frist i dag eller gått ut → den viktigste av dem
/// - ingenting gjort i dag ennå → en kjapp start (≤ 10 min)
/// - sent på kvelden → en kjapp en
/// - god flyt (3+ gjort i dag) → den viktigste
/// - ellers → mest igjen for minst tid
/// Tommel ned på en måte å velge på gjør at den hoppes over (spill_logg, eksperiment «brev_neste»).
/// «Vis en annen» hopper over gjøremålet resten av dagen på denne enheten.
@MainActor
final class NesteGjoremalStore: ObservableObject {
    static let shared = NesteGjoremalStore()
    /// Innstillingen «Vis ett gjøremål øverst i innboksen» (@AppStorage, standard på)
    static let visKey = "brev.visNesteGjoremal"

    @Published private(set) var oppgave: GjorelisteAPI.NesteOppgave?
    /// Tommel gitt på gjøremålet som vises nå (vises som valgt i menyen)
    @Published private(set) var tommel: Int?

    weak var tasks: TaskStore?

    private var sisteHenting: Date?
    private var vistLogget: Set<String> = []

    private static let hoppKey = "brev.nesteHopp"
    private static let dagKey = "brev.nesteHoppDag"

    private init() {
        NotificationCenter.default.addObserver(forName: .brevGjoremalAngret, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { Task { await self?.oppdater(tving: true) } }
        }
        NotificationCenter.default.addObserver(forName: .brevGjoremalFullfortStille, object: nil, queue: .main) { [weak self] note in
            // Huket av andre steder i Brev (arkivert e-post): finn et nytt hvis det var dette
            guard let id = note.userInfo?["id"] as? String else { return }
            MainActor.assumeIsolated { if self?.oppgave?.id == id { Task { await self?.oppdater(tving: true) } } }
        }
    }

    private static var idag: String {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date())
    }

    /// Gjøremål du har bedt om å få se et annet enn – gjelder resten av dagen
    private var hopp: [String] {
        get {
            guard UserDefaults.standard.string(forKey: Self.dagKey) == Self.idag else { return [] }
            return UserDefaults.standard.stringArray(forKey: Self.hoppKey) ?? []
        }
        set {
            UserDefaults.standard.set(Self.idag, forKey: Self.dagKey)
            UserDefaults.standard.set(Array(newValue.suffix(200)), forKey: Self.hoppKey)
        }
    }

    func oppdater(tving: Bool = false) async {
        if !tving, let s = sisteHenting, Date().timeIntervalSince(s) < 60 { return }
        sisteHenting = Date()
        guard let ny = try? await GjorelisteAPI.nesteOppgave(hopp: hopp) else {
            // Feil eller ingenting å vise: behold det som står hvis det var en nettfeil
            if tving { oppgave = nil }
            return
        }
        if ny.id != oppgave?.id { tommel = nil }
        withAnimation(.smooth) { oppgave = ny }
        if !vistLogget.contains(ny.id) {
            vistLogget.insert(ny.id)
            Task { await GjorelisteAPI.nesteLogg("vist", id: ny.id, modus: ny.modus) }
        }
    }

    /// Huk av gjøremålet: poengene og Angre-boblen med en gang, så neste gjøremål
    func gjort() async {
        guard let o = oppgave else { return }
        let poeng = o.pts ?? 10
        withAnimation(.smooth) { oppgave = nil }
        PoengStore.shared.vis(poeng, lukket: 1)
        tasks?.visGjort(id: o.id, title: o.t, tekst: "Gjort · +\(poeng) p")
        do {
            _ = try await GjorelisteAPI.complete(taskID: o.id, done: true)
            await GjorelisteAPI.nesteLogg("gjort", id: o.id, modus: o.modus)
        } catch {
            tasks?.error = MailStore.describe(error)
        }
        await PoengStore.shared.oppdater(tving: true)
        await oppdater(tving: true)
    }

    /// Vis et annet gjøremål (dette hoppes over resten av dagen)
    func annen() async {
        guard let o = oppgave else { return }
        hopp = hopp + [o.id]
        Task { await GjorelisteAPI.nesteLogg("annen", id: o.id, modus: o.modus) }
        await oppdater(tving: true)
    }

    /// Hjalp linja deg i gang? +1 eller −1 for måten den ble valgt på
    func gi(tommel verdi: Int) {
        guard let o = oppgave else { return }
        tommel = verdi
        Task { await GjorelisteAPI.nesteLogg("tommel", id: o.id, modus: o.modus, verdi: verdi) }
    }

    /// Åpner gjøremålet i Gjøreliste-appen (gjoreliste://task/<id>), ellers nettsiden
    func apne() {
        guard let o = oppgave,
              let url = URL(string: "gjoreliste://task/\(o.id)") else { return }
        Task { await GjorelisteAPI.nesteLogg("apnet", id: o.id, modus: o.modus) }
        let nett = URL(string: "https://torsparhell.github.io/kal-pdabl66y/gjoreliste/")!
        #if os(iOS)
        Task {
            if !(await UIApplication.shared.open(url)) { _ = await UIApplication.shared.open(nett) }
        }
        #else
        // Spør først om en app eier gjoreliste:// – ellers viser macOS «Det er ikke angitt noen app»
        if NSWorkspace.shared.urlForApplication(toOpen: url) != nil { NSWorkspace.shared.open(url) }
        else { NSWorkspace.shared.open(nett) }
        #endif
    }

    /// «Kjapp start · 5 min · +12 p»
    static func undertekst(_ o: GjorelisteAPI.NesteOppgave) -> String {
        var deler = [o.grunn]
        if let m = o.m, m > 0 { deler.append("\(m) min") }
        if let p = o.pts { deler.append("+\(p) p") }
        return deler.joined(separator: " · ")
    }

    static func symbol(_ o: GjorelisteAPI.NesteOppgave) -> String {
        switch o.modus {
        case "frist": return "flag.fill"
        case "start", "kveld": return "hare.fill"
        case "mest": return "sparkles"
        default: return "star.fill"
        }
    }
}

extension Notification.Name {
    /// Avhukingen er angret fra boblen
    static let brevGjoremalAngret = Notification.Name("brevGjoremalAngret")
}
