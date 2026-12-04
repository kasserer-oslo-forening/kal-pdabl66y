import WidgetKit
import SwiftUI

/// Widgetene på Apple Watch (Smart Stack og urskiver), 4.12.2026.
/// Henter selv fra Supabase og forteller klokka hvor relevante de er, så Smart Stack viser dem når det passer.

struct KlokkeEntry: TimelineEntry {
    let date: Date
    let snap: WidgetSnapshot
    let relevance: TimelineEntryRelevance?
}

struct KlokkeProvider: TimelineProvider {
    func placeholder(in context: Context) -> KlokkeEntry { KlokkeEntry(date: .now, snap: .preview, relevance: nil) }

    func getSnapshot(in context: Context, completion: @escaping (KlokkeEntry) -> Void) {
        let s = KlokkeData.lagret()
        completion(KlokkeEntry(date: .now, snap: (context.isPreview && s.items.isEmpty) ? .preview : s.visible(at: .now),
                               relevance: nil))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<KlokkeEntry>) -> Void) {
        Task {
            let s = await KlokkeData.hent()
            let now = Date()
            let midnight = Calendar.current.startOfDay(for: now.addingTimeInterval(86_400))
            let next = min(midnight, now.addingTimeInterval(30 * 60))
            // Ny oppføring hver gang en oppgave med klokkeslett skal dukke opp.
            let times = Set(s.items.compactMap { $0.appears(on: now) }.filter { $0 > now && $0 < next })
            let entries = ([now] + times.sorted()).map { d in
                KlokkeEntry(date: d, snap: s.visible(at: d),
                            relevance: TimelineEntryRelevance(score: KlokkeData.relevans(s, ved: d), duration: 30 * 60))
            }
            completion(Timeline(entries: entries, policy: .after(next)))
        }
    }
}

// MARK: - Neste oppgave (Smart Stack)

struct NesteView: View {
    @Environment(\.widgetFamily) var family
    let entry: KlokkeEntry

    var body: some View {
        let s = entry.snap
        let first = s.items.first
        switch family {
        case .accessoryInline:
            Label(first.map { s.urgentLeft > 1 ? "\(s.urgentLeft) i dag · \($0.t)" : $0.t } ?? "Alt er gjort",
                  systemImage: "checklist")
        case .accessoryCorner:
            Image(systemName: "checklist")
                .font(.title3)
                .widgetLabel(first.map { $0.t } ?? "Alt er gjort")
        default:
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Image(systemName: "checklist").font(.caption2)
                    Text(s.urgentLeft > 0 ? "\(s.urgentLeft) i dag" : "Gjøreliste")
                        .font(.caption2.weight(.bold))
                    Spacer(minLength: 0)
                    if let k = first?.kl { Text(k).font(.caption2.monospacedDigit()) }
                }
                .foregroundStyle(.tint)
                .widgetAccentable()
                if let first {
                    Text(first.t).font(.headline).lineLimit(2).minimumScaleFactor(0.85)
                } else {
                    Text(s.loggedIn ? "Alt er gjort" : "Åpne Gjøreliste på iPhonen").font(.headline).lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct NesteWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "GjorelisteKlokkeNeste", provider: KlokkeProvider()) { entry in
            NesteView(entry: entry).containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Neste oppgave")
        .description("Den øverste oppgaven i gjørelista.")
        .supportedFamilies([.accessoryRectangular, .accessoryInline, .accessoryCorner])
    }
}

// MARK: - Dagsmålet

struct KlokkeDagsmalView: View {
    @Environment(\.widgetFamily) var family
    let entry: KlokkeEntry

    var body: some View {
        let s = entry.snap
        let verdi = s.mal != nil ? (s.lukket ?? 0) : s.points
        let mal = s.mal ?? s.goal
        let frac = min(1, Double(verdi) / Double(max(1, mal)))
        switch family {
        case .accessoryCircular:
            Gauge(value: frac) {
                Image(systemName: "checklist")
            } currentValueLabel: {
                Text("\(verdi)").font(.system(.title3, design: .rounded).weight(.bold))
            }
            .gaugeStyle(.accessoryCircularCapacity)
            .widgetAccentable()
            .accessibilityLabel("\(verdi) av \(mal) til dagsmålet")
        default:
            VStack(alignment: .leading, spacing: 2) {
                Text(verdi >= mal ? "Dagsmålet er nådd" : (s.mal != nil ? "\(verdi) av \(mal) unna" : "\(verdi) av \(mal) poeng"))
                    .font(.headline).widgetAccentable()
                Gauge(value: frac) { EmptyView() }.gaugeStyle(.accessoryLinearCapacity)
                if let a = s.ajour { Text("🎯 " + a).font(.caption2) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct DagsmalKlokkeWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "GjorelisteKlokkeDagsmal", provider: KlokkeProvider()) { entry in
            KlokkeDagsmalView(entry: entry).containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Dagsmålet")
        .description("Hvor mange som er unna i dag.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular])
    }
}

@main
struct GjorelisteKlokkeWidgetBundle: WidgetBundle {
    var body: some Widget {
        NesteWidget()
        DagsmalKlokkeWidget()
    }
}
