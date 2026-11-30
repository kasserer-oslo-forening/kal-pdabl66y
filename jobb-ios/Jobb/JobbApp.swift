import SwiftUI

@main
struct JobbApp: App {
    init() {
        Krasjrapport.start(app: "jobb")
        // Filer lagret av eldre versjoner: ta dem ut av iCloud-sikkerhetskopien og krypter dem
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        for navn in ["telefonliste.txt", "tpo.json"] {
            let url = dir.appendingPathComponent(navn)
            if FileManager.default.fileExists(atPath: url.path) { Personvern.beskytt(url) }
        }
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}
