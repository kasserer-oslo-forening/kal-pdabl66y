import Foundation

/// Jobbsidene appen samler. Hver side har sin egen fane og sitt eget nettvindu,
/// men alle deler innlogging (samme lagring for informasjonskapsler).
enum Site: String, CaseIterable, Identifiable {
    case dagsverk, tog, fido, tpo, vognopptak, sirkulaerer, gtps, lok, innstillinger

    var id: String { rawValue }

    var title: String {
        switch self {
        case .dagsverk: "Dagsverk"
        case .tog: "Tog"
        case .sirkulaerer: "Sirkulærer"
        case .fido: "FIDO"
        case .tpo: "TPO"
        case .vognopptak: "SharePoint"
        case .gtps: "GTPS"
        case .lok: "Lok"
        case .innstillinger: "Innstillinger"
        }
    }

    var symbol: String {
        switch self {
        case .dagsverk: "list.bullet.clipboard"
        case .tog: "tram.fill"
        case .sirkulaerer: "doc.richtext"
        case .fido: "checklist"
        case .tpo: "person.2.badge.gearshape"
        case .vognopptak: "folder"
        case .gtps: "map"
        case .lok: "parkingsign.circle"
        case .innstillinger: "gearshape"
        }
    }

    /// Visningen i TOPAS-skallet for sidene som hentes fra TOPAS.
    var topasView: String? {
        switch self {
        case .dagsverk: "dag"
        case .tog: "tog"
        case .sirkulaerer: "sirk"
        default: nil
        }
    }

    static func fromTopasView(_ v: String) -> Site? {
        allCases.first { $0.topasView == v }
    }

    var home: URL {
        switch self {
        case .dagsverk, .tog, .sirkulaerer: URL(string: "https://tog.personell.vy.no/")!
        case .fido: URL(string: "https://fido.banenor.no/Rolle/Foerer")!
        case .tpo: URL(string: "https://tpowebservice.nsb.no:8512/app/dashboard")!
        case .vognopptak: URL(string: "https://nsbas.sharepoint.com/sites/OperativdriftsinformasjonCN")!
        case .gtps: URL(string: "https://gtps2.cargonet.no/main.page")!
        case .lok: URL(string: "https://alnabru.cnlok.org/")!
        case .innstillinger: URL(string: "about:blank")!
        }
    }

    /// Hvilken fane en adresse hører hjemme i. Innloggingssider (Microsoft o.l.)
    /// hører ikke til noen fane og åpnes der du er.
    static func owner(of url: URL) -> Site? {
        guard let host = url.host?.lowercased() else { return nil }
        switch host {
        case "tog.personell.vy.no": return .dagsverk
        case "fido.banenor.no": return .fido
        case "tpowebservice.nsb.no": return .tpo
        case "nsbas.sharepoint.com": return .vognopptak
        case "gtps2.cargonet.no": return .gtps
        default:
            if host == "cnlok.org" || host.hasSuffix(".cnlok.org") { return .lok }
            return nil
        }
    }

    /// Sider som deler nettsted (Dagsverk, Tog og Sirkulærer er alle TOPAS).
    func sameSite(as other: Site) -> Bool {
        self == other || (topasView != nil && other.topasView != nil)
    }
}

/// Skriptene fra Safari-utvidelsen, nå bygd inn i appen.
/// `world: .page` = kjører sammen med sidens egne skript (trenger sidens variabler).
/// `world: .isolated` = egen verden (som «inject-into content» i Userscripts).
struct PageScript {
    enum World { case page, isolated }
    let file: String
    let atStart: Bool
    let world: World
    /// JavaScript-uttrykk som må være sant for at skriptet skal kjøre (erstatter @match).
    let guardJS: String

    static let all: [PageScript] = [
        PageScript(file: "topas-skall", atStart: false, world: .page,
                   guardJS: "location.hostname === 'tog.personell.vy.no'"),
        PageScript(file: "fido-drakt", atStart: true, world: .page,
                   guardJS: "location.hostname === 'fido.banenor.no'"),
        PageScript(file: "sharepoint-snarvei", atStart: false, world: .isolated,
                   guardJS: "location.hostname === 'nsbas.sharepoint.com' && !/\\.pdf/i.test(location.pathname)"),
        PageScript(file: "gtps-mobil", atStart: false, world: .page,
                   guardJS: "location.hostname === 'gtps2.cargonet.no' && location.pathname.indexOf('/main.page') === 0"),
        PageScript(file: "lokparkering", atStart: false, world: .isolated,
                   guardJS: "/(^|\\.)cnlok\\.org$/.test(location.hostname)"),
        // Husker og fyller inn innlogginger på alle sidene (passord bare i nøkkelringen)
        PageScript(file: "innlogging", atStart: false, world: .page, guardJS: "true"),
    ]

    var source: String? {
        let url = Bundle.main.url(forResource: file, withExtension: "js")
            ?? Bundle.main.url(forResource: file, withExtension: "js", subdirectory: "Scripts")
        guard let url, let js = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return "if (\(guardJS)) {\n\(js)\n}"
    }
}
