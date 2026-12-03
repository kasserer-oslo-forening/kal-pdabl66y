import Foundation
import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Poeng i Brev, i samme system som Gjøreliste (Tor 3.12.2026):
/// - Arkiverer du en e-post med gjøremål, er gjøremålet gjort: full poeng, og det teller i dagsmålet.
/// - Arkiverer du en e-post uten gjøremål: 2 poeng (ikke dagsmålet). Regler som arkiverer gir ingenting.
/// - Svar uten gjøremål: 10 poeng, og teller som «ut» i dagsmålet «mer ut enn inn».
/// - Tom innboks: +25 første gang hver dag, og en egen rekke.
/// Poengene vises med en gang (i angre-boblen og i poengene), og lagres når angre-tiden er over.
@MainActor
final class PoengStore: ObservableObject {
    static let shared = PoengStore()

    @Published private(set) var status: GjorelisteAPI.PoengStatus?
    /// «+30» som spretter opp ved poengene en liten stund
    @Published private(set) var gevinst: (id: UUID, poeng: Int)?
    /// Tom innboks i dag: vises i den tomme lista
    @Published private(set) var tomFeiring: (poeng: Int, rekke: Int)?

    /// Gjøremålene (settes av appen), så Brev vet hvilke e-poster som er gjøremål
    weak var tasks: TaskStore?

    private var sisteHenting: Date?

    func oppdater(tving: Bool = false) async {
        if !tving, let s = sisteHenting, Date().timeIntervalSince(s) < 20 { return }
        sisteHenting = Date()
        if let s = try? await GjorelisteAPI.poengStatus() { status = s }
    }

    /// Gjøremålet til en e-post som hukes av når den arkiveres (åpent og ikke gjentakende)
    func gjoremal(for item: MailItem) -> GjorelisteAPI.LinkedTask? {
        guard let t = tasks?.task(for: item), t.isOpen, t.gjentar != true else { return nil }
        return t
    }

    /// Poengene arkiveringen gir, til angre-boblen
    func forArkiv(_ item: MailItem) -> Int { gjoremal(for: item).map { $0.pts ?? 10 } ?? 2 }

    /// Vis poengene med en gang (lagres først når angre-tiden er over)
    func vis(_ poeng: Int, lukket: Int = 0) {
        guard poeng > 0 else { return }
        if var s = status { s.poeng += poeng; s.lukket += lukket; status = s }
        let id = UUID()
        withAnimation(.spring(duration: 0.35, bounce: 0.45)) { gevinst = (id, poeng) }
        Task {
            try? await Task.sleep(for: .seconds(1.6))
            if gevinst?.id == id { withAnimation(.easeOut(duration: 0.3)) { gevinst = nil } }
        }
    }

    /// Angret før angre-tiden var over: ta poengene bort igjen
    func angreVist(_ item: MailItem) {
        let g = gjoremal(for: item)
        if var s = status { s.poeng -= forArkiv(item); s.lukket -= g == nil ? 0 : 1; status = s }
    }

    /// Arkiveringen er gjort (angre-tiden er over): huk av gjøremålet, eller gi 2 poeng
    func arkivert(_ item: MailItem) async {
        if let t = gjoremal(for: item) {
            if let done = try? await GjorelisteAPI.complete(taskID: t.id, done: true) {
                NotificationCenter.default.post(name: .brevGjoremalFullfortStille, object: nil, userInfo: ["id": done.id])
            }
        } else {
            _ = try? await GjorelisteAPI.poeng("arkiv")
        }
        await oppdater(tving: true)
    }

    /// Svar levert uten gjøremål: 10 poeng og én «ut» i dagsmålet
    func svar(messageID: String?, tekst: String) async {
        vis(10, lukket: 1)
        _ = try? await GjorelisteAPI.poeng("svar", id: messageID ?? UUID().uuidString, tekst: tekst)
        await oppdater(tving: true)
    }

    /// Innboksen er tom: +25 første gang i dag
    func tomInnboks() async {
        guard status?.tom_i_dag != true else {
            if let s = status { tomFeiring = (0, s.tom_rekke) }
            return
        }
        guard let s = try? await GjorelisteAPI.poeng("tom") else { return }
        status = s
        if s.ny == true {
            tomFeiring = (25, s.tom_rekke)
            vis(25)
            #if os(iOS)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            #else
            NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
            #endif
        } else {
            tomFeiring = (0, s.tom_rekke)
        }
    }

    /// Innboksen har fått e-post igjen
    func ikkeTom() { tomFeiring = nil }
}

extension Notification.Name {
    /// Gjøremålet er huket av fra Brev uten egen boble (arkivering viser poengene i angre-boblen)
    static let brevGjoremalFullfortStille = Notification.Name("brevGjoremalFullfortStille")
}
