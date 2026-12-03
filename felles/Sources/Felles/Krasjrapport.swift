import Foundation
import MetricKit

/// Felles for alle appene (flyttet hit 3.12.2026). Krasjrapporter (01.12.2026): iOS/macOS samler krasj, heng og diskfeil (MetricKit) og leverer dem til appen
/// én gang i døgnet. De sendes til Supabase-tabellen `krasjrapporter` med den offentlige nøkkelen.
/// Rapportene inneholder bare stakkspor og enhetstype, ingen innhold fra appen.
/// Uten nett lagres de på enheten og sendes neste gang appen starter.
public final class Krasjrapport: NSObject, MXMetricManagerSubscriber, @unchecked Sendable {
    static let shared = Krasjrapport()
    private var app = ""
    private static let url = URL(string: "https://oqdjxiokzjepznvhbvkn.supabase.co/rest/v1/krasjrapporter")!
    private static let nokkel = "sb_publishable_PxQBW9-6M1Xm3YKiSWI6ow_1XNsT0YH"

    private static var mappe: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("krasj-ventende", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Kalles når appen starter
    public static func start(app: String) {
        shared.app = app
        MXMetricManager.shared.add(shared)
        Task.detached(priority: .background) { await shared.sendLagrede() }
    }

    public func didReceive(_ payloads: [MXDiagnosticPayload]) {
        for p in payloads {
            let data = p.jsonRepresentation()
            let fil = Self.mappe.appendingPathComponent(UUID().uuidString + ".json")
            try? data.write(to: fil, options: .atomic)
        }
        Task.detached(priority: .background) { await self.sendLagrede() }
    }

    private func sendLagrede() async {
        let filer = (try? FileManager.default.contentsOfDirectory(at: Self.mappe, includingPropertiesForKeys: nil)) ?? []
        for fil in filer {
            guard let data = try? Data(contentsOf: fil), let innhold = try? JSONSerialization.jsonObject(with: data) else {
                try? FileManager.default.removeItem(at: fil); continue
            }
            if await send(innhold) { try? FileManager.default.removeItem(at: fil) } else { return }
        }
    }

    private func send(_ innhold: Any) async -> Bool {
        #if os(macOS)
        let plattform = "mac"
        #else
        let plattform = "ios"
        #endif
        let info = Bundle.main.infoDictionary ?? [:]
        let versjon = "\(info["CFBundleShortVersionString"] ?? "?") (\(info["CFBundleVersion"] ?? "?"))"
        var u = utsname(); uname(&u)
        let enhet = withUnsafeBytes(of: &u.machine) { buf in String(decoding: buf.prefix(while: { b in b != 0 }), as: UTF8.self) }
        let rad: [String: Any] = ["app": app, "plattform": plattform, "versjon": versjon, "enhet": enhet, "data": innhold]
        guard let body = try? JSONSerialization.data(withJSONObject: rad) else { return true }
        var req = URLRequest(url: Self.url)
        req.httpMethod = "POST"
        req.setValue(Self.nokkel, forHTTPHeaderField: "apikey")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("return=minimal", forHTTPHeaderField: "Prefer")
        req.httpBody = body
        guard let (_, resp) = try? await URLSession.shared.data(for: req) else { return false }
        let kode = (resp as? HTTPURLResponse)?.statusCode ?? 0
        return (200..<300).contains(kode) || (400..<500).contains(kode)   // 4xx: ikke prøv igjen
    }
}
