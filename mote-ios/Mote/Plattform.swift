import SwiftUI

// Små tilpasninger så de samme skjermene kan brukes både på iPhone og i Mac-appen (mote-mac, se mote-mac/README.md).
// På iPhone gir de nøyaktig det samme som før.

extension ToolbarItemPlacement {
    /// Øverst til høyre på iPhone (havner i søylen til høyre på Duo), i verktøylinja på Mac.
    static var oppe: ToolbarItemPlacement {
        #if os(iOS)
        .topBarTrailing
        #else
        .primaryAction
        #endif
    }

    /// Nederst på iPhone (nederst i søylen på Duo), i verktøylinja på Mac.
    static var nede: ToolbarItemPlacement {
        #if os(iOS)
        .bottomBar
        #else
        .automatic
        #endif
    }
}

extension View {
    /// Liten tittel i navigasjonslinja på iPhone. Mac har ikke store titler.
    @ViewBuilder func innebygdTittel() -> some View {
        #if os(iOS)
        navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }

    /// Ark (sheet) på Mac trenger en fornuftig størrelse; på iPhone gjør det ingenting.
    @ViewBuilder func macArk() -> some View {
        #if os(macOS)
        frame(minWidth: 520, idealWidth: 600, minHeight: 460, idealHeight: 640)
        #else
        self
        #endif
    }

    /// E-postfelt: riktig tastatur og ingen stor forbokstav på iPhone.
    @ViewBuilder func epostFelt() -> some View {
        #if os(iOS)
        textContentType(.emailAddress)
            .keyboardType(.emailAddress)
            .textInputAutocapitalization(.never)
        #else
        textContentType(.username)
        #endif
    }
}

extension Notification.Name {
    /// Mac-menyen: bytt fane («moter», «stilling», «spor», «sok»).
    static let visFane = Notification.Name("mote.visFane")
    /// Mac-menyen: Nytt møte (⌘N).
    static let nyttMote = Notification.Name("mote.nyttMote")
}
