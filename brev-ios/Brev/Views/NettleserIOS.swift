import SwiftUI
import SafariServices

/// Safari-arket i Brev (Apples egen nettleser i appen): lenker fra e-post åpnes uten å forlate Brev (Tor 3.12.2026)
enum NettleserIOS {
    @MainActor
    static func apne(_ url: URL) {
        guard Nettleser.skalApnesIBrev(url) else { UIApplication.shared.open(url); return }
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive } ?? UIApplication.shared.connectedScenes.first as? UIWindowScene
        guard var top = scene?.keyWindow?.rootViewController else { UIApplication.shared.open(url); return }
        while let p = top.presentedViewController { top = p }
        let config = SFSafariViewController.Configuration()
        config.barCollapsingEnabled = true
        let vc = SFSafariViewController(url: url, configuration: config)
        vc.dismissButtonStyle = .done
        top.present(vc, animated: true)
    }
}
