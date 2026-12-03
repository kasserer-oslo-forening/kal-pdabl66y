import SwiftUI
import AppKit

/// Enkelttaster uten ⌘, som i Spark: E arkiverer osv. (Tor 2.12.2026). Virker når du ikke skriver i et felt.
/// Tastene kan endres og slås av i Innstillinger → Hurtigtaster.
@MainActor
final class Hurtigtaster: ObservableObject {
    /// Enkelttastene hører til e-postlista. I nettleser-, skrive- og kalendervinduet skal tastene skrive vanlig.
    static func erHovedvindu(_ vindu: NSWindow) -> Bool {
        let id = vindu.identifier?.rawValue ?? ""
        return !["nettleser", "compose", "kalender"].contains { id.hasPrefix($0) }
    }

    static let shared = Hurtigtaster()

    enum Handling: String, CaseIterable, Identifiable, Codable {
        case arkiver, slett, svar, svarAlle, videresend, nyEpost, lestUlest, fest, utsett
        var id: String { rawValue }

        var navn: String {
            switch self {
            case .arkiver: return "Arkiver"
            case .slett: return "Slett"
            case .svar: return "Svar"
            case .svarAlle: return "Svar alle"
            case .videresend: return "Videresend"
            case .nyEpost: return "Ny e-post"
            case .lestUlest: return "Merk som lest / ulest"
            case .fest: return "Fest / løsne"
            case .utsett: return "Utsett …"
            }
        }

        var ikon: String {
            switch self {
            case .arkiver: return "archivebox"
            case .slett: return "trash"
            case .svar: return "arrowshape.turn.up.left"
            case .svarAlle: return "arrowshape.turn.up.left.2"
            case .videresend: return "arrowshape.turn.up.right"
            case .nyEpost: return "square.and.pencil"
            case .lestUlest: return "envelope.badge"
            case .fest: return "pin"
            case .utsett: return "clock"
            }
        }

        /// Som i Spark
        var standard: String {
            switch self {
            case .arkiver: return "e"
            case .slett: return "#"
            case .svar: return "r"
            case .svarAlle: return "a"
            case .videresend: return "f"
            case .nyEpost: return "c"
            case .lestUlest: return "u"
            case .fest: return "s"
            case .utsett: return "h"
            }
        }
    }

    @Published var på: Bool { didSet { UserDefaults.standard.set(på, forKey: "brev.hurtigtaster.på") } }
    @Published var taster: [Handling: String] { didSet { lagre() } }

    private init() {
        på = UserDefaults.standard.object(forKey: "brev.hurtigtaster.på") as? Bool ?? true
        let lagret = (UserDefaults.standard.dictionary(forKey: "brev.hurtigtaster") as? [String: String]) ?? [:]
        var t: [Handling: String] = [:]
        for h in Handling.allCases { t[h] = lagret[h.rawValue] ?? h.standard }
        taster = t
    }

    private func lagre() {
        UserDefaults.standard.set(Dictionary(uniqueKeysWithValues: taster.map { ($0.key.rawValue, $0.value) }), forKey: "brev.hurtigtaster")
    }

    func tilbakestill() {
        for h in Handling.allCases { taster[h] = h.standard }
    }

    func handling(for tegn: String) -> Handling? {
        let t = tegn.lowercased()
        return Handling.allCases.first { taster[$0]?.lowercased() == t && !t.isEmpty }
    }

    /// Lytter på tastetrykk i appen. Slipper alt gjennom når du skriver i et felt eller holder ⌘/⌃/⌥.
    private var monitor: Any?
    func start(utfør: @escaping (Handling) -> Void) {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.på,
                  event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return event }
            if let r = NSApp.keyWindow?.firstResponder as? NSTextView, r.isEditable { return event }
            if NSApp.keyWindow?.firstResponder is NSTextField { return event }
            // Bare i hovedvinduet: aldri i nettleservinduet, skrivevinduer eller andre vinduer (Tor 3.12.2026)
            guard let vindu = NSApp.keyWindow, Self.erHovedvindu(vindu) else { return event }
            // Delete/Backspace sletter også, som i Mail og Spark
            if event.keyCode == 51 || event.keyCode == 117 { utfør(.slett); return nil }
            guard let tegn = event.characters, let h = self.handling(for: tegn) else { return event }
            utfør(h)
            return nil
        }
    }
}

/// Innstillinger → Hurtigtaster
struct HurtigtasterPane: View {
    @ObservedObject private var hurtig = Hurtigtaster.shared

    var body: some View {
        Form {
            Section {
                Toggle("Enkelttaster uten ⌘ (som i Spark)", isOn: $hurtig.på)
                Text("Virker på e-posten du har markert, når du ikke skriver i et felt. Delete sletter også.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Section("Taster") {
                ForEach(Hurtigtaster.Handling.allCases) { h in
                    HStack {
                        Label(h.navn, systemImage: h.ikon)
                        Spacer()
                        TextField("", text: Binding(
                            get: { hurtig.taster[h] ?? "" },
                            set: { hurtig.taster[h] = String($0.suffix(1)) }))
                            .multilineTextAlignment(.center)
                            .font(.body.monospaced().weight(.semibold))
                            .frame(width: 44)
                            .accessibilityLabel("Tast for \(h.navn)")
                        if let tast = hurtig.taster[h], !tast.isEmpty,
                           Hurtigtaster.Handling.allCases.contains(where: { $0 != h && hurtig.taster[$0]?.lowercased() == tast.lowercased() }) {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                                .help("Samme tast brukes til noe annet")
                        }
                    }
                }
                Button("Tilbakestill til Spark-tastene") { hurtig.tilbakestill() }
            }
            .disabled(!hurtig.på)
            Section("Med ⌘ (alltid på)") {
                rad("Ny e-post", "⌘N"); rad("Svar", "⌘R"); rad("Svar alle", "⇧⌘R"); rad("Videresend", "⇧⌘F")
                rad("Arkiver", "⌃⌘A"); rad("Slett", "⌘⌫"); rad("Send", "⇧⌘↩"); rad("Hent ny e-post", "⇧⌘N")
            }
        }
        .formStyle(.grouped)
    }

    private func rad(_ navn: String, _ tast: String) -> some View {
        LabeledContent(navn) { Text(tast).font(.body.monospaced()).foregroundStyle(.secondary) }
    }
}
