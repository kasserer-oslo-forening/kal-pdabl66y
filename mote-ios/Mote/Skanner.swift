#if os(iOS)
import SwiftUI
import VisionKit
import Vision
import UIKit

/// Skann sakspapirer på papir med kameraet (systemets dokumentskanner, som i Notater og Filer).
/// Sidene blir én PDF, og teksten leses av på telefonen (Vision), så Claude kan lese den inn som andre dokumenter.
struct DokumentSkanner: UIViewControllerRepresentable {
    /// Kalles med PDF-fila og teksten som ble lest av, eller nil hvis du avbrøt.
    var ferdig: (Skanning?) -> Void

    static var kanSkanne: Bool { VNDocumentCameraViewController.isSupported }

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let vc = VNDocumentCameraViewController()
        vc.delegate = context.coordinator
        return vc
    }

    func updateUIViewController(_ vc: VNDocumentCameraViewController, context: Context) {}

    func makeCoordinator() -> Koordinator { Koordinator(ferdig: ferdig) }

    final class Koordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let ferdig: (Skanning?) -> Void
        init(ferdig: @escaping (Skanning?) -> Void) { self.ferdig = ferdig }

        func documentCameraViewController(_ vc: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            let sider = (0..<scan.pageCount).map { scan.imageOfPage(at: $0) }
            ferdig(Skanning(sider: sider))
        }

        func documentCameraViewControllerDidCancel(_ vc: VNDocumentCameraViewController) { ferdig(nil) }

        func documentCameraViewController(_ vc: VNDocumentCameraViewController, didFailWithError error: Error) { ferdig(nil) }
    }
}

/// Sidene fra en skanning.
struct Skanning {
    let sider: [UIImage]

    /// Lager PDF-en og leser av teksten (norsk og engelsk). Kjøres utenfor hovedtråden.
    func lagPDFogTekst() async -> (fil: URL, tekst: String)? {
        let sider = self.sider
        guard !sider.isEmpty else { return nil }
        return await Task.detached(priority: .userInitiated) {
            let f = DateFormatter()
            f.locale = Locale(identifier: "nb_NO")
            f.dateFormat = "d.M.yyyy HH.mm"
            let fil = FileManager.default.temporaryDirectory
                .appendingPathComponent("Skannet saksliste \(f.string(from: .now)).pdf")

            // PDF: én side per bilde, i A4-bredde.
            let a4 = CGRect(x: 0, y: 0, width: 595, height: 842)
            let pdf = UIGraphicsPDFRenderer(bounds: a4).pdfData { ctx in
                for bilde in sider {
                    let skala = min(a4.width / bilde.size.width, a4.height / bilde.size.height)
                    let str = CGSize(width: bilde.size.width * skala, height: bilde.size.height * skala)
                    ctx.beginPage()
                    bilde.draw(in: CGRect(x: (a4.width - str.width) / 2, y: (a4.height - str.height) / 2,
                                          width: str.width, height: str.height))
                }
            }
            do { try pdf.write(to: fil) } catch { return nil }

            // Tekst: side for side, med sideskille som de andre PDF-ene.
            var tekst = ""
            for (i, bilde) in sider.enumerated() {
                guard let cg = bilde.cgImage else { continue }
                let foresporsel = VNRecognizeTextRequest()
                foresporsel.recognitionLevel = .accurate
                foresporsel.usesLanguageCorrection = true
                foresporsel.recognitionLanguages = ["nb-NO", "no-NO", "da-DK", "sv-SE", "en-US"]
                foresporsel.automaticallyDetectsLanguage = true
                try? VNImageRequestHandler(cgImage: cg, orientation: .up).perform([foresporsel])
                let linjer = (foresporsel.results ?? []).compactMap { $0.topCandidates(1).first?.string }
                tekst += "\n\n<!-- side \(i + 1) -->\n\n" + linjer.joined(separator: "\n")
            }
            return (fil, tekst.trimmingCharacters(in: .whitespacesAndNewlines))
        }.value
    }
}
#endif
