import WidgetKit
import SwiftUI
import AppIntents
import ActivityKit

@main
struct ReferatWidgets: WidgetBundle {
    var body: some Widget {
        ReferatLockWidget()
        StartRecordingControl()
        ReferatLiveActivity()
    }
}

// MARK: - Låseskjerm-widget: ikon som åpner appen

struct SimpleEntry: TimelineEntry { let date: Date }

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> SimpleEntry { SimpleEntry(date: .now) }
    func getSnapshot(in context: Context, completion: @escaping (SimpleEntry) -> Void) {
        completion(SimpleEntry(date: .now))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<SimpleEntry>) -> Void) {
        completion(Timeline(entries: [SimpleEntry(date: .now)], policy: .never))
    }
}

struct ReferatLockWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ReferatLock", provider: Provider()) { _ in
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "waveform")
                    .font(.system(size: 22, weight: .semibold))
            }
            .widgetURL(URL(string: "referat://open"))
            .containerBackground(for: .widget) { Color.clear }
        }
        .configurationDisplayName("Referat")
        .description("Åpner Referat.")
        .supportedFamilies([.accessoryCircular])
    }
}

// MARK: - Kontroll for låseskjermen og Kontrollsenter: starter opptak med en gang

struct StartRecordingControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "no.sparhell.referat.start") {
            ControlWidgetButton(action: StartRecordingIntent()) {
                Label("Start opptak", systemImage: "record.circle")
            }
        }
        .displayName("Start opptak")
        .description("Starter opptak i Referat med en gang.")
    }
}

/// Samme handling som i appen. Når den kjøres, åpnes Referat og appens versjon starter opptaket.
struct StartRecordingIntent: AppIntent {
    static let title: LocalizedStringResource = "Start opptak"
    static let description = IntentDescription("Åpner Referat og starter opptak med en gang.")
    static let openAppWhenRun: Bool = true

    func perform() async throws -> some IntentResult {
        .result()
    }
}

// MARK: - Live Activity mens opptaket går (samme definisjon ligger i Motelogg/Recorder.swift – hold dem like)

struct ReferatAktivitet: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// Tidspunktet opptaket ville startet hvis det aldri hadde vært pause, så klokka kan telle selv.
        var start: Date
        var tittel: String
    }
}

struct ReferatLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ReferatAktivitet.self) { ctx in
            // Låseskjermen
            HStack(spacing: 14) {
                Image(systemName: "waveform")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.red)
                    .symbolEffect(.variableColor.iterative)
                VStack(alignment: .leading, spacing: 2) {
                    Text(ctx.state.tittel).font(.headline).lineLimit(1)
                    Text("Tar opp").font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                Text(timerInterval: ctx.state.start...Date.distantFuture, countsDown: false)
                    .font(.title2.weight(.semibold))
                    .monospacedDigit()
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 110, alignment: .trailing)
            }
            .padding()
            .widgetURL(URL(string: "referat://open"))
        } dynamicIsland: { ctx in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: "waveform").foregroundStyle(.red).font(.title2)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(timerInterval: ctx.state.start...Date.distantFuture, countsDown: false)
                        .monospacedDigit().font(.title3.weight(.semibold))
                        .frame(maxWidth: 90, alignment: .trailing)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Text(ctx.state.tittel).font(.headline).lineLimit(1)
                }
            } compactLeading: {
                Image(systemName: "waveform").foregroundStyle(.red)
            } compactTrailing: {
                Text(timerInterval: ctx.state.start...Date.distantFuture, countsDown: false)
                    .monospacedDigit()
                    .frame(maxWidth: 52)
            } minimal: {
                Image(systemName: "waveform").foregroundStyle(.red)
            }
            .widgetURL(URL(string: "referat://open"))
        }
    }
}
