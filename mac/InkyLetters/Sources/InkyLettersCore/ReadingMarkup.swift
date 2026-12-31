import Foundation

/// Turns a note's markdown into the text the Reading view renders (D89, D129): `[[wikilinks]]` (and note
/// embeds) become standard markdown links to an `inknote://open?target=…` URL so the inline markdown
/// parser styles them and the view can route clicks; everything inside frontmatter, fenced code and
/// inline code is left alone. Attachment embeds stay literal until the attachments slice.
public enum ReadingMarkup {
    public static func markdown(_ content: String) -> String {
        let ns = content as NSString
        guard ns.length > 0 else { return "" }
        var out = ""
        var fence: (Character, Int)?
        var inFrontmatter = false
        let closedFrontmatter = hasClosedFrontmatter(ns)
        var lineIndex = 0
        var pos = 0
        while pos < ns.length {
            let lineRange = ns.lineRange(for: NSRange(location: pos, length: 0))
            let rawLine = ns.substring(with: lineRange)
            let (body, terminator) = splitLineEnding(rawLine)
            defer {
                pos = NSMaxRange(lineRange)
                lineIndex += 1
            }
            if lineIndex == 0 && body == "---" && closedFrontmatter {
                inFrontmatter = true
                out += rawLine
                continue
            }
            if inFrontmatter {
                out += rawLine
                if body == "---" || body == "..." { inFrontmatter = false }
                continue
            }
            if let opened = fenceOpen(body) {
                if let current = fence {
                    if opened.0 == current.0 && opened.1 >= current.1 { fence = nil }
                } else {
                    fence = opened
                }
                out += rawLine
                continue
            }
            if fence != nil {
                out += rawLine
                continue
            }
            out += rewriteLine(body) + terminator
        }
        return out
    }

    /// The link URL the Reading view attaches to a wikilink and decodes back on click.
    public static func noteURL(target: String, heading: String?) -> URL? {
        var components = URLComponents()
        components.scheme = "inknote"
        components.host = "open"
        var items = [URLQueryItem(name: "target", value: target)]
        if let heading, !heading.isEmpty {
            items.append(URLQueryItem(name: "heading", value: heading))
        }
        components.queryItems = items
        return components.url
    }

    public static func parseNoteURL(_ url: URL) -> (target: String, heading: String?)? {
        guard url.scheme == "inknote" else { return nil }
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        guard let items = components?.queryItems,
              let target = items.first(where: { $0.name == "target" })?.value,
              !target.isEmpty else { return nil }
        let heading = items.first(where: { $0.name == "heading" })?.value
        return (target, heading)
    }

    // MARK: - Rewriting

    private static let attachmentExtensions: Set<String> = [
        "png", "jpg", "jpeg", "webp", "gif", "svg", "m4a",
    ]

    private static func rewriteLine(_ line: String) -> String {
        let chars = Array(line)
        var out = ""
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if c == "`" {
                let run = runLen(chars, i, "`")
                if let end = codeSpanEnd(chars, from: i + run, run: run) {
                    out += String(chars[i..<end])
                    i = end
                    continue
                }
                out += String(chars[i..<min(i + run, chars.count)])
                i += run
                continue
            }
            if c == "!" && startsWith(chars, i, "![[") {
                if let hit = wikiToken(chars, from: i + 3, embed: true) {
                    out += hit.rendered
                    i = hit.end
                    continue
                }
            }
            if c == "[" && startsWith(chars, i, "[[") {
                if let hit = wikiToken(chars, from: i + 2, embed: false) {
                    out += hit.rendered
                    i = hit.end
                    continue
                }
            }
            out.append(c)
            i += 1
        }
        return out
    }

    private static func wikiToken(_ chars: [Character], from: Int, embed: Bool) -> (rendered: String, end: Int)? {
        guard from <= chars.count else { return nil }
        var closeIndex: Int?
        var j = from
        while j + 1 < chars.count {
            if chars[j] == "]" && chars[j + 1] == "]" {
                closeIndex = j
                break
            }
            j += 1
        }
        guard let close = closeIndex else { return nil }
        let inner = String(chars[from..<close])
        let end = close + 2
        let rawToken = (embed ? "![[" : "[[") + inner + "]]"
        var head = inner
        var alias: String?
        if let bar = inner.firstIndex(of: "|") {
            head = String(inner[..<bar])
            alias = String(inner[inner.index(after: bar)...]).trimmingCharacters(in: .whitespaces)
        }
        head = head.trimmingCharacters(in: .whitespaces)
        var target = head
        var heading: String?
        if let hash = head.firstIndex(of: "#") {
            target = String(head[..<hash]).trimmingCharacters(in: .whitespaces)
            heading = String(head[head.index(after: hash)...]).trimmingCharacters(in: .whitespaces)
        } else if let caret = head.firstIndex(of: "^"), caret != head.startIndex {
            target = String(head[..<caret]).trimmingCharacters(in: .whitespaces)
        }
        guard !target.isEmpty else { return (rawToken, end) }
        if embed {
            let ext = (target as NSString).pathExtension.lowercased()
            if attachmentExtensions.contains(ext) { return (rawToken, end) }
        }
        guard let url = noteURL(target: target, heading: heading) else { return (rawToken, end) }
        let display = (alias?.isEmpty == false ? alias : nil) ?? target
        let escaped = escapeLabel(display)
        // Parentheses are legal in a URL but structural in a markdown link destination; encode them so an
        // unbalanced `[[Smile :)]]` still parses as one link.
        let destination = url.absoluteString
            .replacingOccurrences(of: "(", with: "%28")
            .replacingOccurrences(of: ")", with: "%29")
        return ("[\(escaped)](\(destination))", end)
    }

    /// True when the content starts with a `---` line and a closing `---`/`...` fence follows; an unclosed
    /// block is body text, matching `VaultLinks.parse` and Go's `splitFrontmatter` (docs/BUILD.md §3).
    private static func hasClosedFrontmatter(_ ns: NSString) -> Bool {
        guard ns.hasPrefix("---\n") || ns.hasPrefix("---\r\n") else { return false }
        guard let firstNewline = ns.range(of: "\n").location as Int?, firstNewline != NSNotFound else {
            return false
        }
        var pos = firstNewline + 1
        while pos < ns.length {
            let range = ns.lineRange(for: NSRange(location: pos, length: 0))
            if range.length == 0 { break }
            let body = splitLineEnding(ns.substring(with: range)).body
            if body == "---" || body == "..." { return true }
            let next = NSMaxRange(range)
            if next <= pos { break }
            pos = next
        }
        return false
    }

    private static func escapeLabel(_ text: String) -> String {
        var out = ""
        for ch in text {
            if "\\[]*_`<>()".contains(ch) { out.append("\\") }
            out.append(ch)
        }
        return out
    }

    private static func startsWith(_ chars: [Character], _ at: Int, _ token: String) -> Bool {
        let t = Array(token)
        guard at >= 0, at + t.count <= chars.count else { return false }
        for k in 0..<t.count where chars[at + k] != t[k] { return false }
        return true
    }

    private static func runLen(_ chars: [Character], _ at: Int, _ c: Character) -> Int {
        var n = 0
        while at + n < chars.count && chars[at + n] == c { n += 1 }
        return n
    }

    private static func codeSpanEnd(_ chars: [Character], from: Int, run: Int) -> Int? {
        var i = from
        while i < chars.count {
            if chars[i] != "`" {
                i += 1
                continue
            }
            let n = runLen(chars, i, "`")
            if n == run { return i + n }
            i += n
        }
        return nil
    }

    private static func fenceOpen(_ line: String) -> (Character, Int)? {
        let chars = Array(line)
        var spaces = 0
        while spaces < chars.count && chars[spaces] == " " { spaces += 1 }
        if spaces > 3 || spaces >= chars.count { return nil }
        let c = chars[spaces]
        guard c == "`" || c == "~" else { return nil }
        var n = 0
        while spaces + n < chars.count && chars[spaces + n] == c { n += 1 }
        guard n >= 3 else { return nil }
        return (c, n)
    }

    private static func splitLineEnding(_ line: String) -> (body: String, terminator: String) {
        // A CRLF is one Character in Swift, so dropLast removes the whole terminator.
        if line.hasSuffix("\r\n") || line.hasSuffix("\n") || line.hasSuffix("\r") {
            let index = line.index(line.endIndex, offsetBy: -1)
            return (String(line[..<index]), String(line[index...]))
        }
        return (line, "")
    }
}
