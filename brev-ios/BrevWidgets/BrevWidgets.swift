import WidgetKit
import SwiftUI

// MARK: - Felles med widgeten (samme definisjon ligger i BrevWidgets/BrevWidgets.swift og Brev/BrevApp.swift – hold dem like)

struct BrevWidgetPost: Codable, Equatable {
    var fra: String
    var emne: String
    var dato: Date
}

struct BrevWidgetData: Codable, Equatable {
    var uleste: Int = 0
    var fraPersoner: [BrevWidgetPost] = []
    static let gruppe = "group.no.sparhell.brev"
    static let nokkel = "widget"
    /// Lagres som fil i app-gruppa med filbeskyttelse og utenfor iCloud-sikkerhetskopien, som resten av appens data.
    static var fil: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: gruppe)?.appendingPathComponent("widget.json")
    }
    static func skriv(_ data: Data) {
        guard var f = fil else { return }
        try? data.write(to: f, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        var v = URLResourceValues(); v.isExcludedFromBackup = true
        try? f.setResourceValues(v)
    }
    static func les() -> BrevWidgetData {
        guard let f = fil, let d = try? Data(contentsOf: f),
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
