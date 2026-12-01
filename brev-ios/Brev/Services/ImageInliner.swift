import Foundation

/// Laster ned bildene i en HTML-e-post og legger dem inn i HTML-en (data:), så e-posten vises
/// riktig med en gang, også uten dekning (Tor 1.12.2026). Grenser: 40 bilder, 3 MB per bilde,
/// 12 MB per e-post. Bilder som ikke kan hentes, beholder lenken sin.
enum ImageInliner {
    private static let imgPattern = try! NSRegularExpression(
        pattern: #"<img\b[^>]*?\bsrc\s*=\s*["'](https?://[^"']+)["']"#, options: [.caseInsensitive])
    private static let srcsetPattern = try! NSRegularExpression(
        pattern: #"\s(?:srcset|data-srcset)\s*=\s*("[^"]*"|'[^']*')"#, options: [.caseInsensitive])

    private static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        config.httpMaximumConnectionsPerHost = 6
        return URLSession(configuration: config)
    }()

    /// nil = ingen bilder å legge inn
    static func inline(_ html: String) async -> String? {
        let ns = html as NSString
        var raws: [String] = []
        for match in imgPattern.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            let raw = ns.substring(with: match.range(at: 1))
            if !raws.contains(raw) { raws.append(raw) }
            if raws.count >= 40 { break }
        }
        guard !raws.isEmpty else { return nil }

        var data: [String: String] = [:]
        var total = 0
        await withTaskGroup(of: (String, String?).self) { group in
            for raw in raws {
                group.addTask {
                    let decoded = raw.replacingOccurrences(of: "&amp;", with: "&")
                    guard let url = URL(string: decoded),
                          let (bytes, response) = try? await session.data(from: url),
                          let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                          bytes.count < 3_000_000 else { return (raw, nil) }
                    var mime = http.mimeType ?? ""
                    if !mime.hasPrefix("image/") { mime = Self.guessMime(url.pathExtension, bytes) }
                    guard mime.hasPrefix("image/") else { return (raw, nil) }
                    return (raw, "data:\(mime);base64," + bytes.base64EncodedString())
                }
            }
            for await (raw, uri) in group {
                guard let uri, total + uri.count < 16_000_000 else { continue }
                total += uri.count
                data[raw] = uri
            }
        }
        guard !data.isEmpty else { return nil }
        var result = html
        for (raw, uri) in data { result = result.replacingOccurrences(of: raw, with: uri) }
        // srcset peker fortsatt på nettet og ville blitt valgt foran det lagrede bildet
        result = srcsetPattern.stringByReplacingMatches(in: result, range: NSRange(location: 0, length: (result as NSString).length),
                                                        withTemplate: "")
        return result
    }

    private static func guessMime(_ ext: String, _ bytes: Data) -> String {
        switch ext.lowercased() {
        case "png": return "image/png"
        case "gif": return "image/gif"
        case "webp": return "image/webp"
        case "svg": return "image/svg+xml"
        case "jpg", "jpeg": return "image/jpeg"
        default: break
        }
        let head = [UInt8](bytes.prefix(4))
        if head.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return "image/png" }
        if head.starts(with: [0xFF, 0xD8]) { return "image/jpeg" }
        if head.starts(with: [0x47, 0x49, 0x46]) { return "image/gif" }
        return ""
    }
}
