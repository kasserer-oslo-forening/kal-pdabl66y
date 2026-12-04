import SwiftUI
import AppKit
import SwiftMail
import UserNotifications

@main
struct BrevMacApp: App {
    @StateObject private var accounts: AccountStore
    @StateObject private var settings: SettingsStore
    @StateObject private var mail: MailStore
    @StateObject private var state = MacState()
    @StateObject private var calendar: CalendarStore
    @StateObject private var tasks: TaskStore
    /// Været i kalendervinduet (felles Mac-skjermer fra Almanakk, 3.12.2026)
    @StateObject private var weather: WeatherStore

    init() {
        BrevFelles.start()
        let store = AccountStore()
        let prefs = SettingsStore()
        _accounts = StateObject(wrappedValue: store)
        _settings = StateObject(wrappedValue: prefs)
        _weather = StateObject(wrappedValue: WeatherStore(settings: prefs))
        _mail = StateObject(wrappedValue: MailStore(accounts: store, settings: prefs))
        let kalender = CalendarStore(accounts: store, settings: prefs)
        _calendar = StateObject(wrappedValue: kalender)
        // Forslag fra e-post sjekkes mot kalenderen før de vises (Tor 3.12.2026)
        HendelseAI.kalender = { [weak kalender] in kalender?.utdrag() ?? [] }
        EventDetector.finnesIKalender = { [weak kalender] s in await kalender?.finnes(s) }
        let gjoremal = TaskStore(settings: prefs)
        _tasks = StateObject(wrappedValue: gjoremal)
        // Poeng i Brev, i samme system som Gjøreliste (Tor 3.12.2026)
        PoengStore.shared.tasks = gjoremal
        NesteGjoremalStore.shared.tasks = gjoremal
        _ = NotificationManager.shared
    }

    var body: some Scene {
        Window("Brev", id: "main") {
            MainView()
                .environmentObject(accounts)
                .environmentObject(settings)
                .environmentObject(mail)
                .environmentObject(state)
                .environmentObject(calendar)
                .environmentObject(tasks)
                .tint(Theme.accent)
                .preferredColorScheme(colorScheme)
                .frame(minWidth: 900, minHeight: 560)
                // Kontoer lagt til eller endret på iPhone kommer hit via iCloud-nøkkelringen
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    accounts.syncFromCloud()
                }
        }
        .defaultSize(width: 1280, height: 800)
        .commands {
            BrevCommands(mail: mail, state: state, settings: settings)
            // Format-menyen (⌘B, ⌘I, ⌘U) for formatert tekst i skrivevinduet
            TextFormattingCommands()
        }

        // Månedskalenderen, som på iPhone (Tor 2.12.2026)
        Window("Kalender", id: "kalender") {
            MacKalenderVindu()
                .environmentObject(accounts)
                .environmentObject(settings)
                .environmentObject(calendar)
                .environmentObject(weather)
                // Kontakter fra e-posten i skjemaet, og forslaget fjernes når hendelsen er lagt inn
                .environment(\.kalenderTillegg, KalenderTillegg(
                    kontakter: { [mail] tekst in
                        var sett = Set<String>()
                        return mail.items.compactMap { item -> (navn: String, adresse: String)? in
                            let adresse = item.senderAddress.lowercased()
                            guard adresse.contains(tekst) || item.senderName.lowercased().contains(tekst),
                                  sett.insert(adresse).inserted else { return nil }
                            return (navn: item.senderName, adresse: item.senderAddress)
                        }.prefix(4).map { $0 }
                    },
                    lagret: { [mail] draft in
                        if let kilde = draft.sourceItemID { mail.dismissSuggestion(kilde) }
                    }))
                .tint(Theme.accent)
                .preferredColorScheme(colorScheme)
                .frame(minWidth: 900, minHeight: 600)
        }
        .defaultSize(width: 1200, height: 800)
        .keyboardShortcut("k", modifiers: [.command, .option])

        // Dobbeltklikk på en e-post åpner den i eget vindu, som i Apple Mail (Tor 2.12.2026)
        WindowGroup("E-post", id: "reader", for: String.self) { $id in
            if let id, let item = mail.item(id) {
                ReaderView(item: item, iEgetVindu: true)
                    .environmentObject(accounts)
                    .environmentObject(settings)
                    .environmentObject(mail)
                    .environmentObject(state)
                    .environmentObject(calendar)
                    .environmentObject(tasks)
                    .tint(Theme.accent)
                    .preferredColorScheme(colorScheme)
                    .frame(minWidth: 560, minHeight: 480)
                    .navigationTitle(item.subject)
            } else {
                ContentUnavailableView("E-posten finnes ikke lenger", systemImage: "envelope")
            }
        }
        .defaultSize(width: 820, height: 760)

        // Hver e-post du skriver får sitt eget vindu, som i Apple Mail
        // Lenker fra e-post åpnes i Brev (Tor 3.12.2026)
        WindowGroup("Nettside", id: "nettleser", for: URL.self) { $url in
            if let url { MacNettleser(start: url) }
        }
        .defaultSize(width: 1100, height: 800)
        WindowGroup("Ny e-post", id: "compose", for: UUID.self) { $id in
            if let id, let context = state.composeContexts[id] {
                MacComposeView(windowID: id, initial: context)
                    .environmentObject(accounts)
                    .environmentObject(settings)
                    .environmentObject(mail)
                    .environmentObject(state)
                    .tint(Theme.accent)
                    .preferredColorScheme(colorScheme)
            } else {
                // Vinduet er ferdig (sendt, lagret eller slettet): lukk det i stedet for å vise et tomt vindu
                TomtSkrivevindu(id: id)
            }
        }
        .defaultSize(width: 680, height: 560)

        Settings {
            MacSettingsView()
                .environmentObject(accounts)
                .environmentObject(settings)
                .environmentObject(mail)
                .tint(Theme.accent)
                .preferredColorScheme(colorScheme)
        }
    }

    private var colorScheme: ColorScheme? {
        switch settings.appearance {
        case "light": return .light
        case "dark": return .dark
        default: return nil
        }
    }
}

/// Felles tilstand for vinduene: valgt postkasse, valgt e-post og åpne skrivevinduer
@MainActor
final class MacState: ObservableObject {
    @Published var sidebar: SidebarItem? = .inbox(nil)
    @Published var selection: Set<String> = []
    /// Innhold til skrivevinduene (nøkkel: vindu-ID)
    @Published var composeContexts: [UUID: ComposeContext] = [:]
    /// E-post som skal utsettes (viser valg)
    @Published var snoozing: MailItem?
    /// Ny regel fra en e-post (høyreklikk → «Lag regel for …»)
    @Published var ruleDraft: MailRule?
    /// «Lag regel» med Claudes forslag, fra en e-post
    @Published var ruleBuilderItem: MailItem?
    /// Økes når du klikker i sidemenyen (også på mappen du står i), så søket avsluttes
    @Published var avsluttSøk = 0
    /// Logget inn i gjørelista? Vises tydelig i hovedvinduet når den mangler (Tor 2.12.2026)
    @Published var gjoreInnlogget = GjorelisteInnlogging.innloggetSom != nil
    @Published var visInnlogging = false
    /// E-post som er på vei ut av lista (arkivert/slettet): skjules med en gang med animasjon,
    /// før serveren er ferdig, så raden krymper bort jevnt som i Spark og Mail (Tor 3.12.2026)
    @Published var fjernes: Set<String> = []
    /// Rader som glir ut akkurat nå (tastatur og meny), med hva som skjer med dem
    @Published var utgang: [String: SwipeAction] = [:]
    /// Radene i lista slik de vises (settes av lista), for å velge neste e-post etter arkivering
    var rekkefølge: [String] = []
    /// Innstillingen «Etter arkivering»: gå til neste e-post (settes av lista)
    var gåTilNeste = true

    /// Arkiver/slett/utsett med en jevn animasjon: raden krymper bort, de under glir opp,
    /// og styreflaten gir et lite «klikk».
    /// `glid`: raden glir ut med farge og ikon først (E, Delete, meny). Ved sveip gjør systemet det selv.
    func fjern(_ alle: [MailItem], som: SwipeAction = .archive, glid: Bool = true,
               _ handling: @escaping (MailItem) async -> Void) {
        let ider = Set(alle.map(\.id))
        guard !ider.isEmpty else { return }
        // Som Mail og innstillingen «Etter arkivering»: neste e-post blir valgt (Tor 3.12.2026)
        if !selection.isDisjoint(with: ider) {
            let gjenværende = rekkefølge.filter { !ider.contains($0) && !fjernes.contains($0) }
            let sisteIndeks = rekkefølge.lastIndex(where: { ider.contains($0) }) ?? 0
            let neste = rekkefølge[min(sisteIndeks + 1, rekkefølge.count)...].first { !ider.contains($0) && !fjernes.contains($0) }
                ?? gjenværende.last
            selection = gåTilNeste ? (neste.map { [$0] } ?? []) : selection.subtracting(ider)
        }
        selection.subtract(ider)
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        Task { @MainActor in
            if glid {
                // 1: raden blir farget (grønn = arkiv, rød = slett) med ikon, og innholdet glir ut til venstre
                withAnimation(.easeIn(duration: 0.22)) { for id in ider { utgang[id] = som } }
                try? await Task.sleep(for: .milliseconds(240))
            }
            // 2: raden krymper bort og de under glir opp
            withAnimation(.smooth(duration: 0.28)) { fjernes.formUnion(ider) }
            for id in ider { utgang[id] = nil }
            // La animasjonen gå ferdig før lista under endres
            try? await Task.sleep(for: .milliseconds(300))
            for i in alle { await handling(i) }
            try? await Task.sleep(for: .seconds(1))
            fjernes.subtract(ider)
        }
    }

    func newCompose(_ context: ComposeContext) -> UUID {
        let id = UUID()
        composeContexts[id] = context
        return id
    }

    /// Svar eller videresending under e-posten i hovedvinduet, som i Gmail (Tor 3.12.2026)
    struct InlineSvar: Equatable { let id: UUID; let itemID: String }
    @Published var inlineSvar: InlineSvar?
    /// Lenken musa er over i e-posten (vises nederst til venstre, som i Safari)
    @Published var svevendeLenke: String?

    /// Starter et svar under e-posten. Er det alt et påbegynt svar et annet sted, flyttes det til eget vindu så ingenting går tapt.
    func svarInline(_ context: ComposeContext, itemID: String, openWindow: OpenWindowAction) {
        if let gammel = inlineSvar, let c = composeContexts[gammel.id] {
            let tekst = c.body.replacingOccurrences(of: c.insertedSignature ?? "", with: "")
            if !tekst.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !c.attachments.isEmpty {
                openWindow(id: "compose", value: gammel.id)
            } else {
                composeContexts[gammel.id] = nil
            }
        }
        inlineSvar = InlineSvar(id: newCompose(context), itemID: itemID)
    }
}

/// Det som kan velges i sidemenyen
enum SidebarItem: Hashable {
    case inbox(UUID?)              // nil = alle innbokser
    case unread, pinned, snoozed
    /// Utboks: det som venter på å bli sendt eller er planlagt (vises i stedet for lista)
    case outbox
    /// Smart filter (egen postkasse)
    case filter(UUID)
    case folder(SpecialFolder)     // alle kontoer
    case accountFolder(UUID, SpecialFolder)

    var scope: MailboxScope {
        switch self {
        case .inbox: return .all
        case .unread: return .unread
        case .pinned: return .flagged
        case .snoozed: return .snoozed
        case .outbox: return .all
        case .filter(let id): return .filter(id)
        case .folder(let f), .accountFolder(_, let f): return .folder(f)
        }
    }

    var accountFilter: UUID? {
        switch self {
        case .inbox(let id): return id
        case .accountFolder(let id, _): return id
        default: return nil
        }
    }
}

/// Lukker et skrivevindu som ikke har noe innhold (lenger)
private struct TomtSkrivevindu: View {
    let id: UUID?
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Color.clear
            .frame(width: 1, height: 1)
            .onAppear {
                if let id { dismissWindow(id: "compose", value: id) } else { dismiss() }
            }
    }
}
