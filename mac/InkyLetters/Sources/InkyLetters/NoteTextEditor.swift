import AppKit
import InkyLettersCore
import SwiftUI

/// What the editor's `[[` picker asks of the model (D89, D129): ranked options for a query and the create
/// action for the Create note row.
struct LinkPickerHandlers {
    let options: (String) -> [LinkPickerOption]
    let create: (String) -> String?
}

/// The native writing surface (D109, D125, D129): a transparent `NSTextView` in the same serif 17 pt /
/// 6 pt line spacing column as Reading, with the markdown bytes visible and the accent caret. Typing `[[`
/// opens the link picker under the caret. Undo, standard text keys and selection behave like a Mac text
/// view.
struct NoteTextEditor: NSViewRepresentable {
    @Binding var text: String
    var fontSize: CGFloat = 17
    var autoFocus = true
    var picker: LinkPickerHandlers?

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
        context.coordinator.textView = textView
        textView.keyInterceptor = { [weak coordinator = context.coordinator] event in
            coordinator?.handleKey(event) ?? false
        }
        textView.onResignFirstResponder = { [weak coordinator = context.coordinator] in
            coordinator?.closePicker()
        }
        scroll.documentView = textView
        return scroll
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.textView = scrollView.documentView as? NSTextView
        guard let textView = scrollView.documentView as? NSTextView else { return }
        if textView.string != text {
            style(textView, text: text)
            textView.undoManager?.removeAllActions()
            context.coordinator.closePicker()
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
        weak var textView: NSTextView?
        private var pickerTrigger: LinkTrigger?
        private var options: [LinkPickerOption] = []
        private var selected = 0
        private var overlay: LinkPickerOverlay?

        init(_ parent: NoteTextEditor) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            if parent.text != textView.string {
                parent.text = textView.string
            }
            syncPicker(textView, allowOpen: true)
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            syncPicker(textView, allowOpen: false)
        }

        // MARK: Link picker (D89, D129)

        private func syncPicker(_ textView: NSTextView, allowOpen: Bool) {
            guard parent.picker != nil else { return }
            let caret = textView.selectedRange().location
            guard let trigger = LinkTriggerFinder.trigger(in: textView.string, caretUtf16: caret),
                  !trigger.embed else {
                closePicker()
                return
            }
            if !allowOpen && pickerTrigger == nil { return }
            let fresh = parent.picker?.options(trigger.query) ?? []
            guard !fresh.isEmpty else {
                closePicker()
                return
            }
            let oldAnchor = pickerTrigger.map { "\($0.start)|\($0.end)" }
            let newAnchor = "\(trigger.start)|\(trigger.end)"
            pickerTrigger = trigger
            options = fresh
            if oldAnchor != newAnchor || selected >= fresh.count {
                selected = 0
            }
            showOverlay(on: textView)
        }

        func closePicker() {
            pickerTrigger = nil
            options = []
            selected = 0
            overlay?.removeFromSuperview()
            overlay = nil
        }

        private func showOverlay(on textView: NSTextView) {
            let view = overlay ?? LinkPickerOverlay()
            if overlay == nil {
                view.onPick = { [weak self] index in self?.accept(index) }
                overlay = view
            }
            view.selected = selected
            view.options = options
            view.frame = NSRect(
                x: 0,
                y: 0,
                width: LinkPickerOverlay.width,
                height: view.preferredHeight
            )
            if let anchor = anchorRect(textView) {
                let maxX = max(8, textView.bounds.width - LinkPickerOverlay.width - 8)
                let x = max(8, min(anchor.minX, maxX))
                view.frame.origin = NSPoint(x: x, y: anchor.maxY + 4)
            } else {
                view.frame.origin = NSPoint(x: 8, y: 24)
            }
            if view.superview !== textView {
                textView.addSubview(view)
            }
            view.needsDisplay = true
        }

        private func anchorRect(_ textView: NSTextView) -> NSRect? {
            guard let trigger = pickerTrigger,
                  let layout = textView.layoutManager,
                  let container = textView.textContainer else { return nil }
            let length = (textView.string as NSString).length
            guard length > 0 else { return nil }
            let position = min(max(0, trigger.start), length - 1)
            let glyph = layout.glyphIndexForCharacter(at: position)
            var rect = layout.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container)
            rect.origin.x += textView.textContainerOrigin.x
            rect.origin.y += textView.textContainerOrigin.y
            return rect
        }

        func handleKey(_ event: NSEvent) -> Bool {
            guard pickerTrigger != nil, let textView else { return false }
            switch event.keyCode {
            case 53: // Escape closes the picker, the typed text stays literal.
                closePicker()
                return true
            case 126: // Up
                selected = max(0, selected - 1)
                overlay?.selected = selected
                return true
            case 125: // Down
                selected = min(max(0, options.count - 1), selected + 1)
                overlay?.selected = selected
                return true
            case 36, 76, 48: // Return, Enter, Tab
                accept(selected)
                return true
            default:
                if event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
                   event.charactersIgnoringModifiers == "|" {
                    closePicker()
                }
                return false
            }
        }

        private func accept(_ index: Int) {
            guard let textView, let trigger = pickerTrigger, options.indices.contains(index) else {
                closePicker()
                return
            }
            let option = options[index]
            var insertText = option.insert
            if option.kind == .create {
                guard let made = parent.picker?.create(option.insert) else {
                    closePicker()
                    return
                }
                insertText = made
            }
            let ns = textView.string as NSString
            let end = min(trigger.end, ns.length)
            let start = min(trigger.start, end)
            let tail = ns.length - end >= 2 ? ns.substring(with: NSRange(location: end, length: 2)) : ""
            let replacement = LinkPicker.insertion(
                trigger: trigger,
                insert: insertText,
                alreadyClosed: tail == "]]"
            )
            closePicker()
            let range = NSRange(location: start, length: end - start)
            guard textView.shouldChangeText(in: range, replacementString: replacement) else { return }
            textView.textStorage?.replaceCharacters(in: range, with: replacement)
            textView.didChangeText()
            let caret = start + (replacement as NSString).length
            textView.setSelectedRange(NSRange(location: caret, length: 0))
        }
    }
}

/// Focuses once when the editor appears (entering Editing), intercepts picker keys, and closes the picker
/// when focus leaves.
private final class NoteEditingTextView: NSTextView {
    var wantsFirstResponder = false
    var keyInterceptor: ((NSEvent) -> Bool)?
    var onResignFirstResponder: (() -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard wantsFirstResponder, let window else { return }
        wantsFirstResponder = false
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            window.makeFirstResponder(self)
        }
    }

    override func keyDown(with event: NSEvent) {
        if let keyInterceptor, keyInterceptor(event) { return }
        super.keyDown(with: event)
    }

    override func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        if ok { onResignFirstResponder?() }
        return ok
    }
}

/// The `[[` link picker drawn under the caret (D129 frame 4): a small raised panel with note rows and a
/// hint line; the text view keeps focus and routes arrows, Enter and Escape here.
private final class LinkPickerOverlay: NSView {
    static let width: CGFloat = 330
    static let rowHeight: CGFloat = 30
    static let hintHeight: CGFloat = 24

    var options: [LinkPickerOption] = [] {
        didSet { needsDisplay = true }
    }
    var selected: Int = 0 {
        didSet { needsDisplay = true }
    }
    var onPick: ((Int) -> Void)?

    var preferredHeight: CGFloat {
        CGFloat(max(1, options.count)) * Self.rowHeight + Self.hintHeight + 2
    }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 12, yRadius: 12)
        NSColor(Color.inkRaised).setFill()
        shape.fill()
        NSColor(Color.inkRuleStrong).setStroke()
        shape.lineWidth = 1
        shape.stroke()

        for (index, option) in options.enumerated() {
            let row = NSRect(
                x: 2,
                y: 1 + CGFloat(index) * Self.rowHeight,
                width: bounds.width - 4,
                height: Self.rowHeight
            )
            if index == selected {
                NSColor(Color.inkAccentSoft).setFill()
                NSBezierPath(roundedRect: row.insetBy(dx: 2, dy: 1), xRadius: 8, yRadius: 8).fill()
            }
            let titleAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 13, weight: .medium),
                .foregroundColor: index == selected ? NSColor(Color.inkAccent) : NSColor(Color.inkText),
            ]
            let title = option.title as NSString
            let titleSize = title.size(withAttributes: titleAttrs)
            title.draw(
                at: NSPoint(x: row.minX + 10, y: row.midY - titleSize.height / 2),
                withAttributes: titleAttrs
            )
            if option.kind == .note {
                let folder = option.folder.isEmpty ? topLevelFolderName : option.folder
                let metaAttrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: 11),
                    .foregroundColor: NSColor(Color.inkFaint),
                ]
                let meta = folder as NSString
                let metaSize = meta.size(withAttributes: metaAttrs)
                meta.draw(
                    at: NSPoint(x: row.maxX - metaSize.width - 10, y: row.midY - metaSize.height / 2),
                    withAttributes: metaAttrs
                )
            }
        }

        let hintY = 1 + CGFloat(options.count) * Self.rowHeight
        NSColor(Color.inkRule).setFill()
        NSRect(x: 0, y: hintY, width: bounds.width, height: 1).fill()
        let hintAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11),
            .foregroundColor: NSColor(Color.inkFaint),
        ]
        let hint = "↑↓ move · ↩ insert · esc closes, the text stays" as NSString
        let hintSize = hint.size(withAttributes: hintAttrs)
        hint.draw(
            at: NSPoint(x: 12, y: hintY + (Self.hintHeight - hintSize.height) / 2),
            withAttributes: hintAttrs
        )
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let index = Int((point.y - 1) / Self.rowHeight)
        if index >= 0, index < options.count {
            onPick?(index)
        }
    }
}
