import SwiftUI
import UIKit

/// Teksten i skrivevinduet som ekte UITextView (Tor 2.12.2026). SwiftUI sin TextEditor hoppet nedover
/// ved hvert tegn når markøren sto øverst over sitatet. UIKit holder markøren synlig og gir luft under teksten.
struct BodyTextView: UIViewRepresentable {
    @Binding var text: String
    @Binding var isFocused: Bool
    /// Markøren øverst første gang (svar og videresending)
    var cursorAtStart: Bool
    /// Ruller du i teksten (fingeren drar), kalles denne – toppen foldes da sammen
    var onUserScroll: () -> Void = {}
    /// Formatert tekst: fet, kursiv, understreket (av som standard, Tor 2.12.2026)
    var rich = false
    /// HTML-utgaven av teksten når formatering er på
    var onRichHTML: (String) -> Void = { _ in }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.delegate = context.coordinator
        view.font = UIFont.preferredFont(forTextStyle: .body)
        view.adjustsFontForContentSizeCategory = true
        view.backgroundColor = .clear
        view.textColor = .label
        // Luft under siste linje, så du kan rulle teksten et stykke opp (som Spark). Lufta ligger i selve
        // teksten (textContainerInset), ikke i contentInset: UIKit regner contentInset som skjult område, og
        // med tastaturet oppe på den ytre skjermen var det nesten ikke plass igjen til markøren – teksten ble
        // rullet opp og ut av syne for hvert tegn (Tor 2.12.2026).
        view.textContainerInset = UIEdgeInsets(top: 8, left: 12, bottom: 240, right: 12)
        view.keyboardDismissMode = .interactive
        view.alwaysBounceVertical = true
        view.autocapitalizationType = .sentences
        view.dataDetectorTypes = []
        view.text = text
        context.coordinator.textView = view
        apply(rich: rich, to: view, context.coordinator)
        return view
    }

    private func apply(rich: Bool, to view: UITextView, _ c: Coordinator) {
        guard view.allowsEditingTextAttributes != rich || (rich && view.inputAccessoryView == nil) else { return }
        view.allowsEditingTextAttributes = rich
        view.inputAccessoryView = rich ? c.formatBar() : nil
        if view.isFirstResponder { view.reloadInputViews() }
        if rich { c.changed(view) }
    }

    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.parent = self
        apply(rich: rich, to: view, context.coordinator)
        if view.text != text {
            let selected = view.selectedRange
            view.text = text
            let length = (text as NSString).length
            view.selectedRange = NSRange(location: min(selected.location, length), length: 0)
        }
        if isFocused && !view.isFirstResponder {
            Task { @MainActor in
                view.becomeFirstResponder()
                if cursorAtStart && !context.coordinator.placedCursor {
                    context.coordinator.placedCursor = true
                    view.selectedRange = NSRange(location: 0, length: 0)
                    view.setContentOffset(CGPoint(x: 0, y: -view.adjustedContentInset.top), animated: false)
                }
            }
        } else if !isFocused && view.isFirstResponder {
            view.resignFirstResponder()
        }
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: BodyTextView
        var placedCursor = false
        weak var textView: UITextView?
        init(_ parent: BodyTextView) { self.parent = parent }

        func textViewDidChange(_ textView: UITextView) { changed(textView) }

        func changed(_ textView: UITextView) {
            parent.text = textView.text
            if parent.rich { parent.onRichHTML(RikTekst.html(textView.attributedText)) }
        }

        /// Linja over tastaturet når formatering er på: fet, kursiv, understreket og punktliste
        func formatBar() -> UIToolbar {
            let bar = UIToolbar(frame: CGRect(x: 0, y: 0, width: 320, height: 44))
            func knapp(_ symbol: String, _ navn: String, _ gjør: @escaping (UITextView) -> Void) -> UIBarButtonItem {
                let item = UIBarButtonItem(image: UIImage(systemName: symbol), primaryAction: UIAction { [weak self] _ in
                    guard let self, let tv = self.textView else { return }
                    gjør(tv)
                    self.changed(tv)
                })
                item.accessibilityLabel = navn
                return item
            }
            bar.items = [
                knapp("bold", "Fet") { $0.toggleBoldface(nil) },
                knapp("italic", "Kursiv") { $0.toggleItalics(nil) },
                knapp("underline", "Understreket") { $0.toggleUnderline(nil) },
                knapp("list.bullet", "Punktliste") { tv in
                    let ns = tv.text as NSString
                    let start = ns.lineRange(for: NSRange(location: tv.selectedRange.location, length: 0)).location
                    tv.textStorage.insert(NSAttributedString(string: "• ", attributes: tv.typingAttributes), at: start)
                    tv.selectedRange = NSRange(location: tv.selectedRange.location + 2, length: 0)
                },
                .flexibleSpace(),
            ]
            return bar
        }
        func textViewDidBeginEditing(_ textView: UITextView) {
            if !parent.isFocused { parent.isFocused = true }
            if parent.cursorAtStart && !placedCursor {
                placedCursor = true
                textView.selectedRange = NSRange(location: 0, length: 0)
            }
        }
        func textViewDidEndEditing(_ textView: UITextView) { if parent.isFocused { parent.isFocused = false } }
        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) { parent.onUserScroll() }
    }
}
