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

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.delegate = context.coordinator
        view.font = UIFont.preferredFont(forTextStyle: .body)
        view.adjustsFontForContentSizeCategory = true
        view.backgroundColor = .clear
        view.textColor = .label
        view.textContainerInset = UIEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
        // Luft under siste linje, så du kan rulle teksten et stykke opp (som Spark)
        view.contentInset.bottom = 240
        view.keyboardDismissMode = .interactive
        view.alwaysBounceVertical = true
        view.autocapitalizationType = .sentences
        view.dataDetectorTypes = []
        view.text = text
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.parent = self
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
        init(_ parent: BodyTextView) { self.parent = parent }

        func textViewDidChange(_ textView: UITextView) { parent.text = textView.text }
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
