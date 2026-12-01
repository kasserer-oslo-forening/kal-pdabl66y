import WidgetKit
import SwiftUI
import Security

// MARK: - Felles med widgeten (samme definisjon ligger i Budsjett/Store.swift – hold dem like)

struct BudsjettWidgetData: Codable, Equatable {
    var klar: Double = 0
    var overforbruk: [String] = []
    var aaSePaa: Int = 0
    var oppdatert: Date = .distantPast
    var harData = false
    /// Lagres i en egen delt nøkkelring-gruppe (bare denne enheten), ikke i en app-gruppe:
    /// appen signeres i skyen ved opplasting, og det tåler ikke app-grupper (1.12.2026).
    static let gruppe = "58JTXHRBED.no.sparhell.budsjett.widget"
    private static var sok: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "no.sparhell.budsjett.widget",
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
    static func les() -> BudsjettWidgetData {
        guard let d = lesData(),
              let v = try? JSONDecoder().decode(BudsjettWidgetData.self, from: d) else { return BudsjettWidgetData() }
        return v
    }
}

// MARK: - Widget: klar til fordeling (design-review 30.11.2026)

struct BudsjettEntry: TimelineEntry {
    let date: Date
    let data: BudsjettWidgetData
}

struct BudsjettProvider: TimelineProvider {
    func placeholder(in context: Context) -> BudsjettEntry {
        BudsjettEntry(date: .now, data: BudsjettWidgetData(klar: 1250, overforbruk: ["Mat"], aaSePaa: 3, oppdatert: .now, harData: true))
    }
    func getSnapshot(in context: Context, completion: @escaping (BudsjettEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : BudsjettEntry(date: .now, data: BudsjettWidgetData.les()))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<BudsjettEntry>) -> Void) {
        completion(Timeline(entries: [BudsjettEntry(date: .now, data: BudsjettWidgetData.les())], policy: .never))
    }
}

private let kr: NumberFormatter = {
    let f = NumberFormatter()
    f.numberStyle = .currency; f.locale = Locale(identifier: "nb_NO"); f.currencyCode = "NOK"; f.maximumFractionDigits = 0
    return f
}()
private func belop(_ d: Double) -> String { kr.string(from: NSNumber(value: abs(d) < 0.5 ? 0 : d)) ?? "\(Int(d)) kr" }

struct BudsjettWidgetView: View {
    @Environment(\.widgetFamily) var family
    let entry: BudsjettEntry
    var body: some View {
        let d = entry.data
        let farge: Color = d.klar < -0.5 ? .red : d.klar > 0.5 ? .green : .secondary
        switch family {
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Text("Klar til fordeling").font(.caption2)
                Text(belop(d.klar)).font(.headline).privacySensitive()
                if !d.overforbruk.isEmpty { Text("\(d.overforbruk.count) over budsjett").font(.caption2) }
            }
        default:
            VStack(alignment: .leading, spacing: 4) {
                Label("Budsjett", systemImage: "chart.pie.fill").font(.caption.weight(.semibold)).foregroundStyle(.purple)
                if !d.harData {
                    Text("Åpne Budsjett for å hente tallene.").font(.subheadline).foregroundStyle(.secondary)
                } else {
                    Text(d.klar < -0.5 ? "Fordelt for mye" : "Klar til fordeling").font(.subheadline).foregroundStyle(.secondary)
                    Text(belop(d.klar))
                        .font(.system(.title, design: .rounded).weight(.bold))
                        .foregroundStyle(farge)
                        .minimumScaleFactor(0.6).lineLimit(1)
                        .privacySensitive()
                    Spacer(minLength: 0)
                    if !d.overforbruk.isEmpty {
                        Label(family == .systemMedium ? "Over: " + d.overforbruk.prefix(3).joined(separator: ", ") : "\(d.overforbruk.count) over budsjett",
                              systemImage: "exclamationmark.circle.fill")
                            .font(.caption).foregroundStyle(.red).lineLimit(1)
                    }
                    if d.aaSePaa > 0 {
                        Label("\(d.aaSePaa) å se på", systemImage: "tray.full").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

struct BudsjettWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "BudsjettKlar", provider: BudsjettProvider()) { entry in
            BudsjettWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Klar til fordeling")
        .description("Hvor mye som er klart til fordeling, og kategorier over budsjett.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular])
    }
}

@main
struct BudsjettWidgets: WidgetBundle {
    var body: some Widget { BudsjettWidget() }
}
