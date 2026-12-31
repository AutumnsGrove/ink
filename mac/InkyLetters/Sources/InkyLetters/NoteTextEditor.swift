import AppKit
import SwiftUI

/// The native writing surface (D109, D125): a transparent `NSTextView` in the same serif 17 pt / 6 pt line
/// spacing column as Reading, with the markdown bytes visible and the accent caret. Undo, standard text
/// keys and selection behave like a Mac text view.
struct NoteTextEditor: NSViewRepresentable {
    @Binding var text: String
    var fontSize: CGFloat = 17
    var autoFocus = true

    static func serifFont(_ size: CGFloat) -> NSFont {
        let base = NSFont.systemFont(ofSize: size)
        if let descriptor = base.fontDescriptor.withDesign(.serif),
           let serif = NSFont(descriptor: descriptor, size: size) {
            return serif
        }
        return base
    }

    static func typingAttributes(fontSize: CGFloat) -> [NSAttributedString.Key: Any] {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 6
        return [
            .font: serifFont(fontSize),
            .foregroundColor: NSColor(Color.inkText),
            .paragraphStyle: style,
        ]
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        let textView = NoteEditingTextView()
        textView.delegate = context.coordinator
        textView.isRichText = false
        textView.allowsUndo = true
        textView.drawsBackground = false
        textView.textColor = NSColor(Color.inkText)
        textView.insertionPointColor = NSColor(Color.inkAccent)
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.usesFontPanel = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainerInset = .zero
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        style(textView, text: text)
        if autoFocus {
            textView.wantsFirstResponder = true
        }
        scroll.documentView = textView
        return scroll
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scrollView.documentView as? NSTextView else { return }
        if textView.string != text {
            style(textView, text: text)
            textView.undoManager?.removeAllActions()
        }
    }

    /// Puts `text` in with the serif attributes; used on make and on external loads (note switch, disk adopt).
    private func style(_ textView: NSTextView, text: String) {
        let attributes = Self.typingAttributes(fontSize: fontSize)
        textView.string = text
        textView.typingAttributes = attributes
        textView.font = attributes[.font] as? NSFont
        if let storage = textView.textStorage {
            storage.setAttributes(attributes, range: NSRange(location: 0, length: (text as NSString).length))
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: NoteTextEditor

        init(_ parent: NoteTextEditor) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            if parent.text != textView.string {
                parent.text = textView.string
            }
        }
    }
}

/// Focuses once when the editor appears (entering Editing), without stealing focus again on every update.
private final class NoteEditingTextView: NSTextView {
    var wantsFirstResponder = false

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard wantsFirstResponder, let window else { return }
        wantsFirstResponder = false
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            window.makeFirstResponder(self)
        }
    }
}
