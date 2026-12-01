import WidgetKit
import SwiftUI
import Security

// MARK: - Felles med widgeten (samme definisjon ligger i HjemWidgets/HjemWidgets.swift og Hjem/Store.swift – hold dem like)

struct HjemWidgetData: Codable, Equatable {
    var handle: [String] = []
    var huske: [String] = []
    var beskjed: String?
    var beskjedFra: String?
    /// Lagres i en egen delt nøkkelring-gruppe (bare denne enheten), ikke i en app-gruppe:
    /// appen signeres i skyen ved opplasting, og det tåler ikke app-grupper (1.12.2026).
    static let gruppe = "58JTXHRBED.no.sparhell.hjem.widget"
    private static var sok: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "no.sparhell.hjem.widget",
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
    static func les() -> HjemWidgetData {
        guard let d = lesData(),
              let v = try? JSONDecoder().decode(HjemWidgetData.self, from: d) else { return HjemWidgetData() }
        return v
    }
}

// MARK: - Widgeter for Hjem (design-review 30.11.2026): handlelista og det dere må huske i dag

struct HjemEntry: TimelineEntry {
    let date: Date
    let data: HjemWidgetData
}

struct HjemProvider: TimelineProvider {
    func placeholder(in context: Context) -> HjemEntry {
        HjemEntry(date: .now, data: HjemWidgetData(handle: ["Melk", "Egg", "Kaffe", "Brød"], huske: ["Søppel ut"], beskjed: nil, beskjedFra: nil))
    }
    func getSnapshot(in context: Context, completion: @escaping (HjemEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : HjemEntry(date: .now, data: HjemWidgetData.les()))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<HjemEntry>) -> Void) {
        // Appen ber om ny oppdatering når lista endres; ellers en gang i timen
        completion(Timeline(entries: [HjemEntry(date: .now, data: HjemWidgetData.les())], policy: .after(.now.addingTimeInterval(3600))))
    }
}

struct HandleView: View {
    let data: HjemWidgetData
    let antall: Int
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Label("Handle", systemImage: "cart.fill").font(.caption.weight(.semibold)).foregroundStyle(.green)
                Spacer()
                Text("\(data.handle.count)").font(.title3.weight(.bold)).foregroundStyle(.green).monospacedDigit()
            }
            if data.handle.isEmpty {
                Text("Ingenting å handle").font(.subheadline).foregroundStyle(.secondary)
            }
            ForEach(Array(data.handle.prefix(antall).enumerated()), id: \.offset) { _, v in
                Text(v).font(.subheadline).lineLimit(1)
            }
            if data.handle.count > antall {
                Text("og \(data.handle.count - antall) til").font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
    }
}

struct HuskView: View {
    let data: HjemWidgetData
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("Husk i dag", systemImage: "checklist").font(.caption.weight(.semibold)).foregroundStyle(.orange)
            if data.huske.isEmpty {
                Text("Ingenting å huske").font(.subheadline).foregroundStyle(.secondary)
            }
            ForEach(Array(data.huske.prefix(4).enumerated()), id: \.offset) { _, v in
                Text(v).font(.subheadline).lineLimit(1)
            }
            if let b = data.beskjed {
                Spacer(minLength: 2)
                Label { Text(b).lineLimit(1) } icon: { Image(systemName: "heart.fill").foregroundStyle(.pink) }
                    .font(.caption)
            }
            Spacer(minLength: 0)
        }
    }
}

struct HjemWidgetView: View {
    @Environment(\.widgetFamily) var family
    let entry: HjemEntry
    var body: some View {
        switch family {
        case .systemMedium:
            HStack(alignment: .top, spacing: 16) {
                HandleView(data: entry.data, antall: 4)
                Divider()
                HuskView(data: entry.data)
            }
        case .systemLarge:
            VStack(alignment: .leading, spacing: 14) {
                HandleView(data: entry.data, antall: 8)
                Divider()
                HuskView(data: entry.data)
            }
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Label("Handle · \(entry.data.handle.count)", systemImage: "cart").font(.caption.weight(.semibold))
                Text(entry.data.handle.prefix(4).joined(separator: ", ")).font(.caption).lineLimit(2)
            }
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) {
                    Image(systemName: "cart")
                    Text("\(entry.data.handle.count)").font(.headline)
                }
            }
        default:
            HandleView(data: entry.data, antall: 4)
        }
    }
}

struct HjemWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "HjemOversikt", provider: HjemProvider()) { entry in
            HjemWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Hjem")
        .description("Handlelista og det dere må huske i dag.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular, .accessoryCircular])
    }
}

@main
struct HjemWidgets: WidgetBundle {
    var body: some Widget {
        HjemWidget()
    }
}
