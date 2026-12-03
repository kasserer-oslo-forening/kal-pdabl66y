import Foundation
import WebKit
import WidgetKit

/// Jobb kan deles med kolleger (Tor 30.11.2026). Alt sensitivt – telefonlisten, TPO-kopien med hvem som er på jobb,
/// innlogginger og informasjonskapslene fra jobbsidene – lagres bare på denne telefonen:
/// - Filene ligger i Application Support, er tatt ut av iCloud-sikkerhetskopien og er kryptert av iOS når
///   telefonen er låst (filbeskyttelse «complete unless open»).
/// - Innlogginger ligger i nøkkelringen med «bare denne enheten» (synkes ikke med iCloud-nøkkelringen).
/// - Widgeten «Neste tog» får tognummer, tider og stasjoner via den delte nøkkelringen (bare denne enheten).
/// - Ingenting sendes til Tors server eller andre steder enn jobbsidene selv, bortsett fra anonyme krasjrapporter (felles/Sources/Felles/Krasjrapport.swift).
/// «Slett alt på denne telefonen» i Innstillinger fjerner alt.
enum Personvern {
    /// Tar fila ut av iCloud-sikkerhetskopien og krypterer den når telefonen er låst
    static func beskytt(_ url: URL) {
        var u = url
        var v = URLResourceValues(); v.isExcludedFromBackup = true
        try? u.setResourceValues(v)
        try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUnlessOpen], ofItemAtPath: url.path)
    }

    /// Sletter alt appen har lagret: telefonliste, TPO-kopi, innlogginger, innstillinger og informasjonskapsler.
    @MainActor
    static func slettAlt() async {
        Phonebook.clear()
        TPOStore.clear()
        Oppsett.skjema = ""; Oppsett.spOmrade = ""; Oppsett.voMappe = ""
        for host in Innlogginger.alle() { Innlogginger.slett(host) }
        JobbWidgetLager.slett()                 // «Neste tog»-widgeten
        WidgetCenter.shared.reloadAllTimelines()
        if let id = Bundle.main.bundleIdentifier { UserDefaults.standard.removePersistentDomain(forName: id) }
        let typer = WKWebsiteDataStore.allWebsiteDataTypes()
        await WKWebsiteDataStore.default().removeData(ofTypes: typer, modifiedSince: .distantPast)
    }
}
