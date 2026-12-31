import AppKit
import InkyLettersCore
import SwiftUI

/// The Reading pane (D125, D129): a selectable, non-editable `NSTextView` so wikilinks can be real styled
/// links (accent underline when they resolve, dim dashed underline when dangling) and clicks route to the
/// model. The same 680 pt serif 17 pt / 6 pt line-spacing column as the editor.
struct NoteReadingView: NSViewRepresentable {
    let content: String
    let sourcePath: String
    let revision: Int
    let resolve: (String) -> String?
    let onOpen: (String, String?) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        let textView = NSTextView()
        textView.delegate = context.coordinator
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = true
        textView.drawsBackground = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainerInset = .zero
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        textView.linkTextAttributes = [:]
        textView.isAutomaticLinkDetectionEnabled = false
        scroll.documentView = textView
        context.coordinator.rendered = fingerprint()
        context.coordinator.apply(to: textView)
        return scroll
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scrollView.documentView as? NSTextView else { return }
        let print = fingerprint()
        if context.coordinator.rendered != print {
            context.coordinator.rendered = print
            context.coordinator.apply(to: textView)
        }
    }

    private func fingerprint() -> String {
        "\(sourcePath)\u{0}\(revision)\u{0}\(content)"
    }

    static func render(content: String, resolve: (String) -> String?) -> NSAttributedString {
        let rewritten = ReadingMarkup.markdown(content)
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        let parsed = (try? AttributedString(markdown: rewritten, options: options)) ?? AttributedString(rewritten)
        let out = NSMutableAttributedString()
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 6
        for run in parsed.runs {
            let text = String(parsed[run.range].characters)
            if text.isEmpty { continue }
            var attrs: [NSAttributedString.Key: Any] = [
                .font: NoteTextEditor.serifFont(17),
                .foregroundColor: NSColor(Color.inkText),
                .paragraphStyle: paragraph,
            ]
            if let intent = run.inlinePresentationIntent {
                if intent.contains(.code) {
                    attrs[.font] = NSFont.monospacedSystemFont(ofSize: 14.5, weight: .regular)
                    attrs[.foregroundColor] = NSColor(Color.inkDim)
                } else {
                    let bold = intent.contains(.stronglyEmphasized)
                    let italic = intent.contains(.emphasized)
                    if bold || italic {
                        attrs[.font] = stylisedSerif(size: 17, bold: bold, italic: italic)
                    }
                }
            }
            if let url = run.link {
                if let note = ReadingMarkup.parseNoteURL(url) {
                    if resolve(note.target) != nil {
                        attrs[.foregroundColor] = NSColor(Color.inkAccent)
                        attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
                        attrs[.underlineColor] = NSColor(Color.inkAccentLine)
                    } else {
                        attrs[.foregroundColor] = NSColor(Color.inkDim)
                        attrs[.underlineStyle] = NSUnderlineStyle([.single, .patternDash]).rawValue
                        attrs[.underlineColor] = NSColor(Color.inkDim)
                    }
                } else {
                    attrs[.foregroundColor] = NSColor(Color.inkAccent)
                    attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
                    attrs[.underlineColor] = NSColor(Color.inkAccentLine)
                }
                attrs[.link] = url
            }
            out.append(NSAttributedString(string: text, attributes: attrs))
        }
        return out
    }

    private static func stylisedSerif(size: CGFloat, bold: Bool, italic: Bool) -> NSFont {
        let base = NoteTextEditor.serifFont(size)
        var descriptor = base.fontDescriptor
        var traits: NSFontDescriptor.SymbolicTraits = []
        if bold { traits.insert(.bold) }
        if italic { traits.insert(.italic) }
        descriptor = descriptor.withSymbolicTraits(traits)
        return NSFont(descriptor: descriptor, size: size) ?? base
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: NoteReadingView
        var rendered: String?

        init(_ parent: NoteReadingView) {
            self.parent = parent
        }

        func apply(to textView: NSTextView) {
            let attributed = NoteReadingView.render(content: parent.content, resolve: parent.resolve)
            textView.textStorage?.setAttributedString(attributed)
        }

        func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
            let url: URL?
            if let direct = link as? URL {
                url = direct
            } else if let string = link as? String {
                url = URL(string: string)
            } else {
                url = nil
            }
            guard let url else { return true }
            if let note = ReadingMarkup.parseNoteURL(url) {
                parent.onOpen(note.target, note.heading)
                return true
            }
            if let scheme = url.scheme?.lowercased(), ["http", "https", "mailto"].contains(scheme) {
                NSWorkspace.shared.open(url)
                return true
            }
            if url.scheme == nil || url.scheme?.isEmpty == true {
                parent.onOpen(url.path, nil)
                return true
            }
            // Consume unknown schemes (file:, javascript:, other custom ones) rather than letting AppKit's
            // default link handling open them (pi-review).
            return true
        }
    }
}
