import WidgetKit
import SwiftUI
import Security

// MARK: - Felles med appen (samme definisjon ligger i Jobb/Briefing.swift – hold dem like)

struct JobbWidgetTog: Codable, Equatable {
    var id: String
    var start: Date
    var slutt: Date
    var oppmote: Date?
    var fra: String
    var til: String
    var dv: String
}

struct JobbWidgetData: Codable, Equatable {
    var tog: [JobbWidgetTog] = []
    static func les() -> JobbWidgetData {
        guard let d = JobbWidgetLager.les(),
              let v = try? JSONDecoder().decode(JobbWidgetData.self, from: d) else { return JobbWidgetData() }
        return v
    }
}

/// Lagres i den delte nøkkelringen (samme gruppe som Almanakk bruker), ikke i en app-gruppe:
/// Jobb signeres i skyen ved opplasting, og det tåler ikke app-grupper (Tor 1.12.2026).
enum JobbWidgetLager {
    static let gruppe = "58JTXHRBED.no.sparhell.almanakk.shared"
    static let konto = "jobb.widget"
    private static var sok: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "no.sparhell.jobb.widget",
         kSecAttrAccount as String: konto, kSecAttrAccessGroup as String: gruppe]
    }
    static func les() -> Data? {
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
}

// MARK: - Widget «Neste tog» (design-review 30.11.2026)

struct JobbEntry: TimelineEntry {
    let date: Date
    let tog: JobbWidgetTog?
    let etter: JobbWidgetTog?
}

struct JobbProvider: TimelineProvider {
    private static let eksempel = JobbWidgetTog(id: "5513", start: .now.addingTimeInterval(5400), slutt: .now.addingTimeInterval(16000),
                                                oppmote: .now.addingTimeInterval(1800), fra: "Alnabru", til: "Hamar", dv: "4401")
    func placeholder(in context: Context) -> JobbEntry { JobbEntry(date: .now, tog: Self.eksempel, etter: nil) }
    func getSnapshot(in context: Context, completion: @escaping (JobbEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : entry(at: .now, JobbWidgetData.les().tog))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<JobbEntry>) -> Void) {
        let tog = JobbWidgetData.les().tog
        // Ny visning hver gang et tog er ferdig, så widgeten alltid viser det som er nå eller neste
        var tider = [Date.now] + tog.map(\.slutt).filter { $0 > .now }
        tider = Array(Set(tider)).sorted()
        let entries = tider.map { entry(at: $0, tog) }
        completion(Timeline(entries: entries, policy: .after(.now.addingTimeInterval(3 * 3600))))
    }
    private func entry(at d: Date, _ tog: [JobbWidgetTog]) -> JobbEntry {
        let igjen = tog.filter { $0.slutt > d }.sorted { $0.start < $1.start }
        return JobbEntry(date: d, tog: igjen.first, etter: igjen.dropFirst().first)
    }
}

private func kl(_ d: Date) -> String { d.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute().locale(Locale(identifier: "nb_NO"))) }

struct JobbWidgetView: View {
    @Environment(\.widgetFamily) var family
    let entry: JobbEntry

    var body: some View {
        if let t = entry.tog {
            let pagar = t.start <= entry.date
            switch family {
            case .accessoryRectangular:
                VStack(alignment: .leading, spacing: 1) {
                    Label(pagar ? "Kjører \(t.id)" : "Tog \(t.id) \(kl(t.start))", systemImage: "tram.fill").font(.caption.weight(.semibold))
                    Text("\(t.fra) → \(t.til)").font(.caption).lineLimit(1)
                    if pagar { Text("Fremme ca. \(kl(t.slutt))").font(.caption2) }
                    else if let o = t.oppmote, o > entry.date { Text("Oppmøte \(kl(o))").font(.caption2) }
                }
            case .accessoryInline:
                Text(pagar ? "\(t.id) til \(t.til) \(kl(t.slutt))" : "\(t.id) \(kl(t.start)) \(t.fra)")
            default:
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Label(t.dv.isEmpty ? "Neste tog" : "Dagsverk \(t.dv)", systemImage: "tram.fill")
                            .font(.caption.weight(.semibold)).foregroundStyle(.orange).lineLimit(1)
                        Spacer()
                    }
                    if !pagar, let o = t.oppmote, o > entry.date {
                        Text(kl(o)).font(.system(.largeTitle, design: .rounded).weight(.bold)).monospacedDigit()
                        Text("Oppmøte · ") .font(.subheadline).foregroundStyle(.secondary) + Text(o, style: .relative).font(.subheadline).foregroundStyle(.secondary)
                    } else {
                        Text(kl(pagar ? t.slutt : t.start)).font(.system(.largeTitle, design: .rounded).weight(.bold)).monospacedDigit()
                        Text(pagar ? "Fremme \(t.til)" : "Avgang \(t.fra)").font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Text("\(t.id)  \(t.fra) → \(t.til)").font(.footnote.weight(.semibold)).lineLimit(1)
                    if family == .systemMedium, let e = entry.etter {
                        Text("Deretter \(e.id) \(kl(e.start)) \(e.fra) → \(e.til)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 4) {
                Label("Jobb", systemImage: "tram.fill").font(.caption.weight(.semibold)).foregroundStyle(.orange)
                Text("Ingen tog lagt inn").font(.subheadline).foregroundStyle(.secondary)
                Text("Åpne Jobb for å hente dagsverket.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

struct JobbWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "JobbNesteTog", provider: JobbProvider()) { entry in
            JobbWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Neste tog")
        .description("Oppmøte og toget du skal kjøre, fra dagsverket.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryInline])
    }
}

@main
struct JobbWidgets: WidgetBundle {
    var body: some Widget { JobbWidget() }
}
