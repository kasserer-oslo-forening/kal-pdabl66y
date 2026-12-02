import Foundation
import SwiftMail
#if canImport(UIKit)
import UIKit
private typealias Skrift = UIFont
#else
import AppKit
private typealias Skrift = NSFont
#endif

/// Formatert tekst i e-post (Tor 2.12.2026): fet, kursiv, understreket og lenker. Standard er ren tekst;
/// slår du på formatering, sendes e-posten både som ren tekst og som enkel HTML.
enum RikTekst {
    static func html(_ tekst: NSAttributedString) -> String {
        var ut = ""
        let hele = NSRange(location: 0, length: tekst.length)
        tekst.enumerateAttributes(in: hele) { attrs, range, _ in
            var del = escape((tekst.string as NSString).substring(with: range))
            del = del.replacingOccurrences(of: "\n", with: "<br>")
            var fet = false, kursiv = false
            if let font = attrs[.font] as? Skrift {
                #if canImport(UIKit)
                let t = font.fontDescriptor.symbolicTraits
                fet = t.contains(.traitBold); kursiv = t.contains(.traitItalic)
                #else
                let t = font.fontDescriptor.symbolicTraits
                fet = t.contains(.bold); kursiv = t.contains(.italic)
                #endif
            }
            let understrek = ((attrs[.underlineStyle] as? Int) ?? 0) != 0
            if understrek { del = "<u>\(del)</u>" }
            if kursiv { del = "<i>\(del)</i>" }
            if fet { del = "<b>\(del)</b>" }
            if let lenke = (attrs[.link] as? URL)?.absoluteString ?? (attrs[.link] as? String) {
                del = "<a href=\"\(escape(lenke))\">\(del)</a>"
            }
            ut += del
        }
        return "<div style=\"font-family:-apple-system,Helvetica,Arial,sans-serif;font-size:14px;line-height:1.4\">\(ut)</div>"
    }

    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}

/// HTML for å skrive ut eller lagre en e-post som PDF (Tor 2.12.2026)
enum Utskrift {
    static func html(_ item: MailItem, _ message: Message?) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "nb_NO")
        f.dateFormat = "EEEE d. MMMM yyyy 'kl.' HH:mm"
        let til = MailItem.all(item.info.toAddresses).map { NameBook.display($0) }.joined(separator: ", ")
        let kopi = MailItem.all(item.info.ccAddresses).map { NameBook.display($0) }.joined(separator: ", ")
        var hode = "<h2 style=\"margin:0 0 8px\">\(RikTekst.escape(item.subject))</h2>"
        hode += "<div><b>Fra:</b> \(RikTekst.escape(item.senderName)) &lt;\(RikTekst.escape(item.senderAddress))&gt;</div>"
        if !til.isEmpty { hode += "<div><b>Til:</b> \(RikTekst.escape(til))</div>" }
        if !kopi.isEmpty { hode += "<div><b>Kopi:</b> \(RikTekst.escape(kopi))</div>" }
        hode += "<div><b>Dato:</b> \(f.string(from: item.date))</div>"
        let innhold: String
        if let html = message?.htmlBody, !html.isEmpty {
            innhold = html
        } else {
            innhold = "<pre style=\"white-space:pre-wrap;font-family:inherit\">\(RikTekst.escape(message?.textBody ?? item.preview ?? ""))</pre>"
        }
        return """
        <!doctype html><html><head><meta charset="utf-8">
        <style>body{font-family:-apple-system,Helvetica,Arial,sans-serif;font-size:12pt;color:#111;margin:0}
        img{max-width:100%;height:auto} table{max-width:100%} .hode{border-bottom:1px solid #ccc;padding-bottom:10px;margin-bottom:14px}</style>
        </head><body><div class="hode">\(hode)</div>\(innhold)</body></html>
        """
    }
}
