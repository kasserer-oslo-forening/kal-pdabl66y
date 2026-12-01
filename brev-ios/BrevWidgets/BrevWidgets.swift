import WidgetKit
import SwiftUI
import Security

// MARK: - Felles med widgeten (samme definisjon ligger i BrevWidgets/BrevWidgets.swift og Brev/BrevApp.swift – hold dem like)

struct BrevWidgetPost: Codable, Equatable {
    var fra: String
    var emne: String
    var dato: Date
}

struct BrevWidgetData: Codable, Equatable {
    var uleste: Int = 0
    var fraPersoner: [BrevWidgetPost] = []
    /// Lagres i en egen delt nøkkelring-gruppe (bare denne enheten), ikke i en app-gruppe:
    /// appen signeres i skyen ved opplasting, og det tåler ikke app-grupper (1.12.2026).
    static let gruppe = "58JTXHRBED.no.sparhell.brev.widget"
    private static var sok: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "no.sparhell.brev.widget",
         kSecAttrAccount as String: "widget", kSecAttrAccessGroup as String: gruppe]
    }
    static func lesData() -> Data? {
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
    static func les() -> BrevWidgetData {
        guard let d = lesData(),
              let v = try? JSONDecoder().decode(BrevWidgetData.self, from: d) else { return BrevWidgetData() }
        return v
    }
}

// MARK: - Widget: uleste fra personer (design-review 30.11.2026)

struct BrevEntry: TimelineEntry {
    let date: Date
    let data: BrevWidgetData
}

struct BrevProvider: TimelineProvider {
    func placeholder(in context: Context) -> BrevEntry {
        BrevEntry(date: .now, data: BrevWidgetData(uleste: 5, fraPersoner: [
            BrevWidgetPost(fra: "Kari", emne: "Styremøtet torsdag", dato: .now.addingTimeInterval(-1200)),
            BrevWidgetPost(fra: "Ola", emne: "Re: Konferansen", dato: .now.addingTimeInterval(-5400)),
        ]))
    }
    func getSnapshot(in context: Context, completion: @escaping (BrevEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : BrevEntry(date: .now, data: BrevWidgetData.les()))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<BrevEntry>) -> Void) {
        completion(Timeline(entries: [BrevEntry(date: .now, data: BrevWidgetData.les())], policy: .never))
    }
}

struct BrevWidgetView: View {
    @Environment(\.widgetFamily) var family
    let entry: BrevEntry
    var body: some View {
        let d = entry.data
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) { Image(systemName: "envelope"); Text("\(d.fraPersoner.count)").font(.headline) }
            }
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Label("\(d.fraPersoner.count) fra personer", systemImage: "envelope.badge").font(.caption.weight(.semibold))
                ForEach(Array(d.fraPersoner.prefix(2).enumerated()), id: \.offset) { _, p in
                    Text("\(p.fra): \(p.emne)").font(.caption2).lineLimit(1).privacySensitive()
                }
            }
        default:
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label("Brev", systemImage: "envelope.fill").font(.caption.weight(.semibold)).foregroundStyle(.blue)
                    Spacer()
                    Text("\(d.uleste)").font(.title3.weight(.bold)).foregroundStyle(.blue).monospacedDigit()
                }
                if d.fraPersoner.isEmpty {
                    Text("Ingen uleste fra personer").font(.subheadline).foregroundStyle(.secondary)
                }
                ForEach(Array(d.fraPersoner.prefix(family == .systemSmall ? 2 : 3).enumerated()), id: \.offset) { _, p in
                    VStack(alignment: .leading, spacing: 0) {
                        Text(p.fra).font(.subheadline.weight(.semibold)).lineLimit(1)
                        Text(p.emne).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .privacySensitive()
                }
                Spacer(minLength: 0)
            }
        }
    }
}

struct BrevWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "BrevUleste", provider: BrevProvider()) { entry in
            BrevWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Uleste fra personer")
        .description("De nyeste uleste e-postene fra ekte personer, ikke nyhetsbrev.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryCircular])
    }
}

@main
struct BrevWidgets: WidgetBundle {
    var body: some Widget { BrevWidget() }
}
