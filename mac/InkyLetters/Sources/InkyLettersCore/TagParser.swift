import Foundation

/// One tag and how many live notes carry it, for the Tags tab.
public struct TagCount: Identifiable, Hashable, Sendable {
    public let tag: String
    public let count: Int
    public var id: String { tag }

    public init(tag: String, count: Int) {
        self.tag = tag
        self.count = count
    }
}

/// Parses `#tag` syntax and frontmatter `tags:` with the same rules as `internal/vault/parse.go`:
/// frontmatter inline or block lists, inline tags outside code fences and inline code, nested `a/b`,
/// lowercase, deduplicated in first-seen order, and never a heading marker, URL fragment or word-glued `#`.
public enum TagParser {
    public static func tags(in content: String) -> [String] {
        let normalized = content
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var out: [String] = []
        var seen = Set<String>()
        func add(_ tag: String) {
            guard !tag.isEmpty, !seen.contains(tag) else { return }
            seen.insert(tag)
            out.append(tag)
        }

        let parts = splitFrontmatter(normalized)
        for tag in parts.frontmatterTags { add(tag) }
        scanBody(parts.body, add: add)
        return out
    }

    /// Counts tags across notes, highest count first and then tag name. Used by the Tags tab.
    public static func counts(from notes: [NoteSummary]) -> [TagCount] {
        var counts: [String: Int] = [:]
        for note in notes {
            for tag in note.tags {
                counts[tag, default: 0] += 1
            }
        }
        return counts
            .map { TagCount(tag: $0.key, count: $0.value) }
            .sorted { lhs, rhs in
                if lhs.count != rhs.count { return lhs.count > rhs.count }
                return lhs.tag.localizedStandardCompare(rhs.tag) == .orderedAscending
            }
    }

    private static func splitFrontmatter(_ content: String) -> (body: String, frontmatterTags: [String]) {
        guard content.hasPrefix("---\n") else { return (content, []) }
        let rest = String(content.dropFirst(4))
        let lines = rest.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        for (index, line) in lines.enumerated() where line == "---" || line == "..." {
            let fm = frontmatterTags(Array(lines.prefix(index)))
            let body = lines.dropFirst(index + 1).joined(separator: "\n")
            return (body, fm)
        }
        return (content, [])
    }

    private static func frontmatterTags(_ lines: [String]) -> [String] {
        var out: [String] = []
        var inTags = false
        for raw in lines {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if inTags {
                if trimmed.hasPrefix("- ") {
                    if let tag = normaliseTag(String(trimmed.dropFirst(2))) { out.append(tag) }
                    continue
                }
                if trimmed.isEmpty { continue }
                inTags = false
            }
            guard let colon = trimmed.firstIndex(of: ":") else { continue }
            let key = trimmed[..<colon].trimmingCharacters(in: .whitespaces)
            guard key.lowercased() == "tags" else { continue }
            var value = trimmed[trimmed.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if value.isEmpty {
                inTags = true
                continue
            }
            if value.hasPrefix("[") { value.removeFirst() }
            if value.hasSuffix("]") { value.removeLast() }
            let items: [String]
            if value.contains(where: { $0 == "," || $0.isWhitespace }) {
                items = value.split { $0 == "," || $0.isWhitespace }.map(String.init)
            } else {
                items = [value]
            }
            for item in items {
                if let tag = normaliseTag(item) { out.append(tag) }
            }
        }
        var seen = Set<String>()
        return out.filter { seen.insert($0).inserted }
    }

    private static func normaliseTag(_ raw: String) -> String? {
        var value = raw.trimmingCharacters(in: .whitespaces)
        while let first = value.first, first == "\"" || first == "'" {
            value.removeFirst()
        }
        while let last = value.last, last == "\"" || last == "'" {
            value.removeLast()
        }
        if value.hasPrefix("#") { value.removeFirst() }
        while let last = value.last, last == "/" || last == "-" { value.removeLast() }
        guard !value.isEmpty else { return nil }
        return value.lowercased()
    }

    private static func scanBody(_ body: String, add: (String) -> Void) {
        var fenceChar: Character = "\0"
        var fenceLen = 0
        for line in body.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
            if let (char, len) = fenceOpen(line) {
                if fenceChar == "\0" {
                    fenceChar = char
                    fenceLen = len
                } else if char == fenceChar && len >= fenceLen {
                    fenceChar = "\0"
                    fenceLen = 0
                }
                continue
            }
            if fenceChar != "\0" { continue }
            scanLine(line, add: add)
        }
    }

    private static func fenceOpen(_ line: String) -> (Character, Int)? {
        let chars = Array(line)
        var index = 0
        while index < chars.count, chars[index] == " " { index += 1 }
        guard index <= 3, index < chars.count else { return nil }
        let c = chars[index]
        guard c == "`" || c == "~" else { return nil }
        var count = 0
        while index + count < chars.count, chars[index + count] == c { count += 1 }
        guard count >= 3 else { return nil }
        return (c, count)
    }

    private static func scanLine(_ line: String, add: (String) -> Void) {
        let chars = Array(line)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if c == "`" {
                var run = 1
                while i + run < chars.count, chars[i + run] == "`" { run += 1 }
                if let end = findCodeSpanEnd(chars, from: i + run, run: run) {
                    i = end
                    continue
                }
                i += run
            } else if c == "[", i + 1 < chars.count, chars[i + 1] == "[" {
                if let end = findClosing(chars, from: i + 2, pair: "]]") {
                    i = end
                    continue
                }
                i += 2
            } else if c == "[" {
                let (_, end, ok) = mdlinkTarget(chars, from: i + 1)
                if end > 0 && ok {
                    i = end
                    continue
                }
                i += 1
            } else if c == "]", i + 2 < chars.count, chars[i + 1] == "(" {
                if let end = findClosing(chars, from: i + 2, pair: ")") {
                    i = end
                    continue
                }
                i += 1
            } else if c == "#" {
                if let (tag, end) = tagAt(chars, at: i) {
                    add(tag)
                    i = end
                    continue
                }
                i += 1
            } else {
                i += 1
            }
        }
    }

    private static func findCodeSpanEnd(_ chars: [Character], from: Int, run: Int) -> Int? {
        var i = from
        while i < chars.count {
            if chars[i] != "`" { i += 1; continue }
            var count = 0
            while i + count < chars.count, chars[i + count] == "`" { count += 1 }
            if count == run { return i + count }
            i += count
        }
        return nil
    }

    /// Reads a markdown link destination after `[text](...)` the way Go's `mdlinkTarget` does. Internal
    /// vault targets return ok = true so the whole link (including visible text) is skipped; external,
    /// anchor and mailto links return ok = false so their visible text is still scanned for tags.
    private static func mdlinkTarget(_ chars: [Character], from: Int) -> (dest: String, end: Int, ok: Bool) {
        guard from < chars.count,
              let closeText = chars[from...].firstIndex(of: "]") else {
            return ("", 0, false)
        }
        let afterText = closeText + 1
        guard afterText < chars.count, chars[afterText] == "(",
              let closeParen = chars[(afterText + 1)...].firstIndex(of: ")") else {
            return ("", 0, false)
        }
        let inner = String(chars[(afterText + 1)..<closeParen]).trimmingCharacters(in: .whitespaces)
        var dest = ""
        if inner.hasPrefix("<") {
            if let gt = inner.firstIndex(of: ">"), gt > inner.startIndex {
                dest = String(inner[inner.index(after: inner.startIndex)..<gt])
            }
        } else if let whitespace = inner.firstIndex(where: { $0 == " " || $0 == "\t" }) {
            dest = String(inner[..<whitespace])
        } else {
            dest = inner
        }
        let next = closeParen + 1
        if dest.isEmpty || dest.hasPrefix("#") || dest.contains("://") || dest.hasPrefix("mailto:") {
            return (dest, next, false)
        }
        return (dest, next, true)
    }

    private static func findClosing(_ chars: [Character], from: Int, pair: String) -> Int? {
        let target = Array(pair)
        var i = from
        while i + target.count <= chars.count {
            if Array(chars[i..<(i + target.count)]) == target { return i + target.count }
            i += 1
        }
        return nil
    }

    private static func tagAt(_ chars: [Character], at index: Int) -> (String, Int)? {
        if index > 0 {
            let prev = chars[index - 1]
            if prev.isLetter || prev.isNumber || prev == "_" || prev == "-" || prev == "/" || prev == "#" {
                return nil
            }
        }
        var j = index + 1
        guard j < chars.count else { return nil }
        let first = chars[j]
        guard first.isLetter || first == "_" else { return nil }
        while j < chars.count {
            let c = chars[j]
            if c.isLetter || c.isNumber || c == "_" || c == "-" || c == "/" {
                j += 1
            } else {
                break
            }
        }
        var tag = String(chars[(index + 1)..<j]).lowercased()
        while let last = tag.last, last == "/" || last == "-" { tag.removeLast() }
        guard !tag.isEmpty else { return nil }
        return (tag, j)
    }
}
