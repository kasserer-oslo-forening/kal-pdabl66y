import SwiftUI
import QuickLook

// MARK: Tall og datoer

private let kroneformat: NumberFormatter = {
    let f = NumberFormatter()
    f.locale = Locale(identifier: "nb_NO")
    f.numberStyle = .decimal
    f.minimumFractionDigits = 2
    f.maximumFractionDigits = 2
    return f
}()

/// «1 234,50 kr»
func kr(_ v: Double?) -> String {
    guard let v else { return "–" }
    return (kroneformat.string(from: NSNumber(value: v)) ?? String(format: "%.2f", v)) + " kr"
}

/// «1 234,50» (til tekstfelt)
func belopTekst(_ v: Double?) -> String {
    guard let v else { return "" }
    return kroneformat.string(from: NSNumber(value: v)) ?? String(format: "%.2f", v)
}

/// Tolker «1 234,50», «1234.5» og «kr 300»
func tolkBelop(_ s: String) -> Double? {
    Tolker.tall(s.replacingOccurrences(of: "kr", with: "").trimmingCharacters(in: .whitespaces))
}

private let isoDag: DateFormatter = {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = TimeZone(identifier: "Europe/Oslo")
    f.dateFormat = "yyyy-MM-dd"
    return f
}()

func dag(_ s: String?) -> Date? {
    guard let s, s.count >= 10 else { return nil }
    return isoDag.date(from: String(s.prefix(10)))
}

func isoTekst(_ d: Date) -> String { isoDag.string(from: d) }

/// «20. okt. 2025»
func datoTekst(_ s: String?) -> String {
    guard let d = dag(s) else { return s ?? "" }
    return d.formatted(.dateTime.day().month(.abbreviated).year().locale(Locale(identifier: "nb_NO")))
}

// MARK: Angre-boble (som Mail)

struct AngreBoble: View {
    @EnvironmentObject var store: Store
    var body: some View {
        if let a = store.angre {
            HStack(spacing: 16) {
                Text(a.tekst)
                Button("Angre") {
                    store.angre = nil
                    Task { await a.handling() }
                }
                .fontWeight(.semibold)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .glassEffect(.regular, in: .capsule)
            .padding(.bottom, 8)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .sensoryFeedback(.success, trigger: a.id)
        }
    }
}

// MARK: Visning av bilag og vedlegg

/// Henter filen (fra Fiken-innboksen eller e-postvedlegget) og viser den med Hurtigvisning.
struct FilVisning: View {
    var bilag: Int?
    var vedlegg: Int?
    var navn: String
    @State private var url: URL?
    @State private var feil: String?

    var body: some View {
        Group {
            if let url {
                Hurtigvisning(url: url).ignoresSafeArea(edges: .bottom)
            } else if let feil {
                ContentUnavailableView("Kunne ikke åpne filen", systemImage: "doc.questionmark", description: Text(feil))
            } else {
                ProgressView("Henter …")
            }
        }
        .navigationTitle(navn)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            do { url = try await FilHenter.hent(bilag: bilag, vedlegg: vedlegg, navn: navn).url }
            catch { feil = error.localizedDescription }
        }
    }
}

/// Henter filer én gang og gjenbruker dem (de brukes både til visning og til forslaget)
@MainActor
enum FilHenter {
    struct Fil { let url: URL; let data: Data; let type: String }
    private static var lager: [String: Fil] = [:]

    static func hent(bilag: Int?, vedlegg: Int?, navn: String) async throws -> Fil {
        let nokkel = bilag.map { "b\($0)" } ?? "v\(vedlegg ?? 0)"
        if let f = lager[nokkel] { return f }
        let (data, type) = try await API.fil(bilag: bilag, vedlegg: vedlegg)
        var filnavn = navn.replacingOccurrences(of: "/", with: "-")
        if (filnavn as NSString).pathExtension.isEmpty {
            filnavn += type.contains("pdf") ? ".pdf" : type.contains("png") ? ".png" : type.contains("xml") ? ".xml" : ".jpg"
        }
        let mappe = FileManager.default.temporaryDirectory.appendingPathComponent(nokkel, isDirectory: true)
        try? FileManager.default.createDirectory(at: mappe, withIntermediateDirectories: true)
        let url = mappe.appendingPathComponent(filnavn)
        try data.write(to: url)
        let f = Fil(url: url, data: data, type: type)
        lager[nokkel] = f
        return f
    }
}

struct Hurtigvisning: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> QLPreviewController {
        let c = QLPreviewController()
        c.dataSource = context.coordinator
        return c
    }
    func updateUIViewController(_ c: QLPreviewController, context: Context) {}
    func makeCoordinator() -> Datakilde { Datakilde(url: url) }
    final class Datakilde: NSObject, QLPreviewControllerDataSource {
        let url: URL
        init(url: URL) { self.url = url }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem { url as NSURL }
    }
}
