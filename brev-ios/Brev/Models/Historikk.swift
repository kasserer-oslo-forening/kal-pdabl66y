import Foundation

/// Den siterte historikken under et svar i HTML-e-post (Tor 4.12.2026).
/// Samtalen viser allerede de tidligere e-postene som egne bobler, så historikken skjules der.
/// Delt mellom iPhone og Mac (ligger i Models fordi den mappen er delt).
enum Historikk {
    /// CSS som skjuler historikken. Gmail, Apple Mail, Thunderbird, Outlook på nett/PC
    /// (`#appendonsend`, `#divRplyFwdMsg`), Outlook på mobil (`#mail-editor-reference-message-container`),
    /// Spark (`messageReplySection`) og Yahoo.
    static let skjulCSS = """
    .gmail_quote, .gmail_extra, blockquote[type=cite], .moz-cite-prefix, blockquote,
    #appendonsend, #appendonsend ~ *:not(.brev-svar), #divRplyFwdMsg, #divRplyFwdMsg ~ *:not(.brev-svar),
    #mail-editor-reference-message-container, [name=messageReplySection], .yahoo_quoted
    { display: none !important; }
    """

    /// Har e-posten historikk som `skjulCSS` skjuler? (Da vises «Vis historikk».)
    static func finnes(i html: String) -> Bool {
        let lower = html.lowercased()
        return ["gmail_quote", "type=\"cite\"", "type=cite", "divrplyfwdmsg", "<blockquote", "appendonsend",
                "mail-editor-reference-message-container", "messagereplysection", "yahoo_quoted"]
            .contains { lower.contains($0) }
    }

    /// Måler hvor høy e-posten faktisk er. `document.documentElement.scrollHeight` kan ikke brukes:
    /// den blir aldri lavere enn vinduet, så når historikken skjules (eller bildene blir mindre)
    /// sto det igjen et stort tomt felt under teksten (Tor 4.12.2026). Måler bunnen av `body` i stedet,
    /// også når brede nyhetsbrev er skalert ned med `zoom`.
    static let målJS = """
    (function () {
      var b = document.body; if (!b) return 0;
      var z = parseFloat(b.style.zoom) || 1;
      var r = b.getBoundingClientRect();
      var bunn = r.bottom + (window.scrollY || 0);
      if (z < 1 && r.width > window.innerWidth * 1.05) bunn = bunn * z;
      var marg = parseFloat(getComputedStyle(b).marginBottom) || 0;
      return Math.ceil(bunn + marg * z);
    })()
    """
}
