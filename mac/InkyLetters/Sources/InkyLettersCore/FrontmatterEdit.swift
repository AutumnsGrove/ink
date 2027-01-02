import Foundation

/// The D35-safe frontmatter tag edit, mirroring `web/src/lib/frontmatter.ts` (`parseFrontmatter`,
/// `setProperty`, `quoteScalar`) and `web/src/lib/app/tags.ts` (`addTag`): only the `tags` property's
/// lines change (or the block is created), and every other frontmatter line and the body stay
/// byte-for-byte. Used by Send to slip box (D75, D137).
public enum FrontmatterEdit {
    private struct Property {
        let key: String
        let value: String
        let isList: Bool
        let items: [String]
        let inlineList: Bool
        let startLine: Int
        let endLine: Int
    }

    private struct Parsed {
        let bodyStart: Int
        let insertAt: Int?
        let properties: [Property]
    }

    /// Adds a tag to the frontmatter `tags` list, creating the block when needed; a no-op when present.
    public static func addTag(_ content: String, _ tag: String) -> String {
        let want = normalizeTag(tag)
        if want.isEmpty { return content }
        var have = frontmatterTags(content)
        if have.contains(want) { return content }
        have.append(want)
        return setProperty(content, key: "tags", values: have)
    }

    static func normalizeTag(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("#") { text.removeFirst() }
        while let last = text.last, last == "-" || last == "/" { text.removeLast() }
        return text.lowercased()
    }

    // MARK: - Frontmatter (web/src/lib/frontmatter.ts)

    static func frontmatterTags(_ content: String) -> [String] {
        let fm = parseFrontmatter(normalize(content))
        guard let prop = fm.properties.first(where: { $0.key == "tags" }) else { return [] }
        let items = prop.isList ? prop.items : [prop.value]
        return items.map(normalizeTag).filter { !$0.isEmpty }
    }

    private static func normalize(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n")
    }

    private static func unquote(_ raw: String) -> String {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let chars = Array(s)
        guard chars.count >= 2 else { return s }
        if (chars[0] == "\"" && chars[chars.count - 1] == "\"")
            || (chars[0] == "'" && chars[chars.count - 1] == "'") {
            return String(chars[1..<(chars.count - 1)])
        }
        return s
    }

    /// Quotes a scalar only when YAML would otherwise misread it (web `quoteScalar`).
    static func quoteScalar(_ value: String) -> String {
        if value.isEmpty { return "\"\"" }
        let chars = Array(value)
        let leadingSpace = chars.first.map { $0 == " " || $0 == "\t" || $0 == "\n" } ?? false
        let trailingSpace = chars.last.map { $0 == " " || $0 == "\t" || $0 == "\n" } ?? false
        let colonSpace = value.contains(": ") || value.hasSuffix(":") || value.contains(" #")
        let starters: Set<Character> = ["-", "?", "[", "]", "{", "}", "&", "*", "!", "|", ">", "'", "\"", "%", "@", "`"]
        let startsYAML = chars.first.map { starters.contains($0) } ?? false
        let needs = leadingSpace || trailingSpace || colonSpace || startsYAML || value.contains("\n")
        if !needs { return value }
        if let data = try? JSONEncoder().encode(value), let quoted = String(data: data, encoding: .utf8) {
            return quoted
        }
        return value
    }

    private static func parseInlineList(_ raw: String) -> [String]? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard s.hasPrefix("["), s.hasSuffix("]") else { return nil }
        let inner = String(s.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        if inner.isEmpty { return [] }
        return inner.split(separator: ",", omittingEmptySubsequences: false).map { unquote(String($0)) }
    }

    private static func parseFrontmatter(_ text: String) -> Parsed {
        let empty = Parsed(bodyStart: 0, insertAt: nil, properties: [])
        guard text.hasPrefix("---") else { return empty }
        let lines = text.components(separatedBy: "\n")
        guard let first = lines.first, first.trimmingCharacters(in: CharacterSet(charactersIn: "\r")).trimmingCharacters(in: .whitespaces) == "---" else {
            return empty
        }
        var close = -1
        for i in 1..<lines.count {
            let line = lines[i].trimmingCharacters(in: CharacterSet(charactersIn: "\r"))
            if line.trimmingCharacters(in: .whitespaces) == "---" {
                close = i
                break
            }
        }
        if close < 0 { return empty }

        var props: [Property] = []
        var i = 1
        while i < close {
            let startLine = i
            let line = lines[i].trimmingCharacters(in: CharacterSet(charactersIn: "\r"))
            guard let match = keyMatch(line) else {
                i += 1
                continue
            }
            let key = match.key
            let rest = match.rest.trimmingCharacters(in: .whitespacesAndNewlines)
            var endLine = i
            var value = unquote(rest)
            var isList = false
            var items: [String] = []
            var inlineList = false
            if rest.isEmpty {
                var collected: [String] = []
                var j = i + 1
                while j < close, let item = blockItem(lines[j]) {
                    collected.append(unquote(item))
                    j += 1
                }
                if !collected.isEmpty {
                    isList = true
                    items = collected
                    value = collected.joined(separator: "\n")
                    endLine = j - 1
                    i = endLine
                }
            } else if let inline = parseInlineList(rest) {
                isList = true
                inlineList = true
                items = inline
                value = inline.joined(separator: "\n")
            } else {
                items = [value]
            }
            props.append(Property(
                key: key,
                value: value,
                isList: isList,
                items: items,
                inlineList: inlineList,
                startLine: startLine,
                endLine: endLine
            ))
            i += 1
        }
        return Parsed(bodyStart: close + 1, insertAt: close, properties: props)
    }

    /// `^([A-Za-z0-9_-]+)\s*:(.*)$` from the web parser.
    private static func keyMatch(_ line: String) -> (key: String, rest: String)? {
        var key = ""
        var i = line.startIndex
        while i < line.endIndex {
            let c = line[i]
            if c.isASCII, c.isLetter || c.isNumber || c == "_" || c == "-" {
                key.append(c)
                i = line.index(after: i)
            } else {
                break
            }
        }
        if key.isEmpty { return nil }
        while i < line.endIndex, line[i] == " " || line[i] == "\t" { i = line.index(after: i) }
        guard i < line.endIndex, line[i] == ":" else { return nil }
        return (key, String(line[line.index(after: i)...]))
    }

    /// `^\s*-\s+` block-list lines, returning the item text after the marker.
    private static func blockItem(_ raw: String) -> String? {
        let line = raw.hasSuffix("\r") ? String(raw.dropLast()) : raw
        var i = line.startIndex
        while i < line.endIndex, line[i] == " " || line[i] == "\t" || line[i] == "\r" {
            i = line.index(after: i)
        }
        guard i < line.endIndex, line[i] == "-" else { return nil }
        i = line.index(after: i)
        guard i < line.endIndex, line[i] == " " || line[i] == "\t" else { return nil }
        while i < line.endIndex, line[i] == " " || line[i] == "\t" { i = line.index(after: i) }
        return String(line[i...])
    }

    private static func formatProperty(_ key: String, values: [String]) -> String {
        if values.isEmpty { return "\(key):" }
        let lines = values.map { "  - \(quoteScalar($0))" }
        return "\(key):\n" + lines.joined(separator: "\n")
    }

    /// Sets one property's lines; every other byte of the document is kept (web `setProperty`).
    static func setProperty(_ text: String, key: String, values: [String]) -> String {
        let crlf = text.contains("\r\n")
        let t = normalize(text)
        let fm = parseFrontmatter(t)
        let next = formatProperty(key, values: values)
        var lines = t.components(separatedBy: "\n")
        if let existing = fm.properties.first(where: { $0.key == key }) {
            lines.replaceSubrange(existing.startLine...existing.endLine, with: next.components(separatedBy: "\n"))
        } else if let insertAt = fm.insertAt {
            lines.insert(contentsOf: next.components(separatedBy: "\n"), at: insertAt)
        } else {
            lines = (["---"] + next.components(separatedBy: "\n") + ["---"] + lines)
        }
        let out = lines.joined(separator: "\n")
        return crlf ? out.replacingOccurrences(of: "\n", with: "\r\n") : out
    }
}
