import UIKit
import UniformTypeIdentifiers

/// «Del til Brev» (Tor 2.12.2026): bilder, filer, lenker og tekst fra andre apper blir en ny e-post i Brev.
/// Utvidelsen legger det som deles i den delte nøkkelringen (samme gruppe som widgeten) og åpner Brev,
/// som lager skrivevinduet med vedleggene. Ingen app-gruppe trengs.
final class ShareViewController: UIViewController {
    private let label = UILabel()
    private let spinner = UIActivityIndicatorView(style: .medium)

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        label.text = "Lager e-post i Brev …"
        label.font = .preferredFont(forTextStyle: .headline)
        label.adjustsFontForContentSizeCategory = true
        label.textAlignment = .center
        label.numberOfLines = 0
        let stack = UIStackView(arrangedSubviews: [spinner, label])
        stack.axis = .vertical
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 24),
        ])
        spinner.startAnimating()
        Task { await behandle() }
    }

    private func behandle() async {
        let items = (extensionContext?.inputItems as? [NSExtensionItem]) ?? []
        var pakke = DelPakke()
        var størrelse = 0
        for item in items {
            if let tekst = item.attributedContentText?.string, !tekst.isEmpty { pakke.tekst.append(tekst) }
            for provider in item.attachments ?? [] {
                if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier),
                   !provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier),
                   let url = try? await provider.loadItem(forTypeIdentifier: UTType.url.identifier) as? URL {
                    pakke.lenker.append(url.absoluteString)
                    continue
                }
                if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier),
                   !provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier),
                   let tekst = try? await provider.loadItem(forTypeIdentifier: UTType.plainText.identifier) as? String {
                    pakke.tekst.append(tekst)
                    continue
                }
                if let fil = await Self.fil(from: provider) {
                    størrelse += fil.data.count
                    // Over 20 MB tar ikke e-post imot uansett
                    guard størrelse < 20_000_000 else { break }
                    pakke.filer.append(fil)
                }
            }
        }
        let id = UUID().uuidString
        guard DelPakke.lagre(pakke, id: id) else {
            ferdig("Fikk ikke lagt det klar for Brev.")
            return
        }
        åpne(URL(string: "brev://del?id=\(id)")!)
        ferdig(nil)
    }

    private static func fil(from provider: NSItemProvider) async -> DelPakke.Fil? {
        let typer = [UTType.image, .movie, .pdf, .data, .item]
        guard let type = typer.first(where: { provider.hasItemConformingToTypeIdentifier($0.identifier) }) else { return nil }
        return await withCheckedContinuation { c in
            provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, _ in
                guard let url, let data = try? Data(contentsOf: url) else { c.resume(returning: nil); return }
                let navn = provider.suggestedName.map { n in
                    n.contains(".") ? n : n + "." + (url.pathExtension.isEmpty ? "dat" : url.pathExtension)
                } ?? url.lastPathComponent
                let mime = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
                c.resume(returning: DelPakke.Fil(navn: navn, mime: mime, data: data))
            }
        }
    }

    /// Åpner Brev fra utvidelsen (via svarkjeden, som Apple tillater for delingsutvidelser)
    private func åpne(_ url: URL) {
        // UIApplication kan ikke brukes direkte i en utvidelse; finn den i svarkjeden og kall open(_:options:completionHandler:)
        let sel = NSSelectorFromString("openURL:options:completionHandler:")
        var r: UIResponder? = self
        while let neste = r {
            if neste.responds(to: sel), let imp = neste.method(for: sel) {
                typealias Åpne = @convention(c) (AnyObject, Selector, URL, [String: Any], ((Bool) -> Void)?) -> Void
                let f = unsafeBitCast(imp, to: Åpne.self)
                f(neste, sel, url, [:], nil)
                return
            }
            r = neste.next
        }
    }

    private func ferdig(_ feil: String?) {
        if let feil {
            spinner.stopAnimating()
            label.text = feil
            Task {
                try? await Task.sleep(for: .seconds(2))
                extensionContext?.cancelRequest(withError: NSError(domain: "Brev", code: 1))
            }
        } else {
            extensionContext?.completeRequest(returningItems: nil)
        }
    }
}
