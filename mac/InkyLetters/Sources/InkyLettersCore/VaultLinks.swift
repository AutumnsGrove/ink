import Foundation

/// The link kinds the vault index and the web store (docs/BUILD.md §3).
public enum LinkKind: String, Sendable, Hashable {
    case wikilink
    case embed
    case mdlink

    public var label: String { rawValue }
}

/// One link found in a note: the target as written and the syntax that wrote it.
public struct NoteLink: Hashable, Sendable {
    public let raw: String
    public let kind: LinkKind

    public init(raw: String, kind: LinkKind) {
        self.raw = raw
        self.kind = kind
    }
}

/// What link parsing reads from one note: its links and its frontmatter aliases.
public struct LinkParse: Equatable, Sendable {
    public let links: [NoteLink]
    public let aliases: [String]

    public init(links: [NoteLink], aliases: [String]) {
        self.links = links
        self.aliases = aliases
    }
}

/// A resolved outgoing link for the Links panel; `target` is nil when dangling.
public struct OutgoingLink: Hashable, Sendable, Identifiable {
    public let raw: String
    public let kind: LinkKind
    public let target: String?

    public var id: String { "\(raw)\u{0}\(kind.rawValue)" }

    public init(raw: String, kind: LinkKind, target: String?) {
        self.raw = raw
        self.kind = kind
        self.target = target
    }
}

/// One note that links to the open note (one row per source note, D90).
public struct Backlink: Hashable, Sendable, Identifiable {
    public let path: String
    public let title: String
    public let kind: LinkKind

    public var id: String { path }

    public init(path: String, title: String, kind: LinkKind) {
        self.path = path
        self.title = title
        self.kind = kind
    }
}

/// The vault's link rules, mirrored from `internal/vault/parse.go`, `resolve.go` and `path.go` so the
/// desktop app reads the same links and aliases as the server (D65, D89). Pure functions, shared
/// conformance fixture in `internal/vault/testdata/conformance.json`.
public enum VaultLinks {
    /// Reads a note's links and frontmatter aliases, skipping frontmatter, fenced code and inline code.
    public static func parse(_ content: String) -> LinkParse {
        let lines = splitLF(normalizeNewlines(content))
        var aliases: [String] = []
        var bodyStart = 0
        if lines.first == "---" {
            if let close = lines.indices.dropFirst().first(where: { lines[$0] == "---" || lines[$0] == "..." }) {
                aliases = frontmatterAliases(Array(lines[1..<close]))
                bodyStart = close + 1
            }
        }
        var links: [NoteLink] = []
        var seen = Set<NoteLink>()
        var fence: (Character, Int)?
        for line in lines[bodyStart...] {
            if let opened = fenceOpen(line) {
                if let current = fence {
                    if opened.0 == current.0 && opened.1 >= current.1 { fence = nil }
                } else {
                    fence = opened
                }
                continue
            }
            if fence != nil { continue }
            scanLine(Array(line)) { link in
                if seen.insert(link).inserted { links.append(link) }
            }
        }
        return LinkParse(links: links, aliases: aliases)
    }

    /// The note's outgoing links resolved against the live notes.
    public static func outgoing(content: String, sourcePath: String, resolver: LinkResolver) -> [OutgoingLink] {
        parse(content).links.map {
            OutgoingLink(raw: $0.raw, kind: $0.kind, target: resolver.resolve(sourcePath: sourcePath, raw: $0.raw))
        }
    }

    /// The notes that link to `target`, one row per source note (D90), sorted by path.
    public static func backlinks(target: String, notes: [NoteSummary], resolver: LinkResolver) -> [Backlink] {
        var seen = Set<String>()
        var out: [Backlink] = []
        for note in notes {
            for link in note.links where resolver.resolve(sourcePath: note.path, raw: link.raw) == target {
                if seen.insert(note.path).inserted {
                    out.append(Backlink(path: note.path, title: note.title, kind: link.kind))
                }
                break
            }
        }
        return out.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    // MARK: - Line scanning (parse.go)

    private static func normalizeNewlines(_ content: String) -> String {
        var out = String.UnicodeScalarView()
        let scalars = Array(content.unicodeScalars)
        var i = 0
        while i < scalars.count {
            let s = scalars[i]
            if s == "\r" {
                out.append("\n")
                if i + 1 < scalars.count && scalars[i + 1] == "\n" { i += 1 }
            } else {
                out.append(s)
            }
            i += 1
        }
        return String(out)
    }

    private static func splitLF(_ text: String) -> [String] {
        var lines: [String] = []
        var current = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            if scalar == "\n" {
                lines.append(String(current))
                current = String.UnicodeScalarView()
            } else {
                current.append(scalar)
            }
        }
        lines.append(String(current))
        return lines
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

    private static func scanLine(_ chars: [Character], add: (NoteLink) -> Void) {
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if c == "`" {
                let run = runLen(chars, i, "`")
                if let end = codeSpanEnd(chars, from: i + run, run: run) {
                    i = end
                    continue
                }
                i += run
                continue
            }
            if c == "!", startsWith(chars, i, "![[") {
                if let hit = wikilinkTarget(chars, from: i + 3) {
                    add(NoteLink(raw: hit.raw, kind: .embed))
                    i = hit.end
                    continue
                }
                i += 3
                continue
            }
            if c == "[", startsWith(chars, i, "[[") {
                if let hit = wikilinkTarget(chars, from: i + 2) {
                    add(NoteLink(raw: hit.raw, kind: .wikilink))
                    i = hit.end
                    continue
                }
                i += 2
                continue
            }
            if c == "[" {
                if let hit = mdlinkTarget(chars, from: i + 1) {
                    if let raw = hit.raw {
                        add(NoteLink(raw: raw, kind: .mdlink))
                        i = hit.end
                        continue
                    }
                    i = hit.end
                    continue
                }
                i += 1
                continue
            }
            if c == "]", i + 1 < chars.count, chars[i + 1] == "(" {
                if let close = chars[(i + 2)...].firstIndex(of: ")") {
                    i = close + 1
                    continue
                }
                i += 1
                continue
            }
            i += 1
        }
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

    private static func wikilinkTarget(_ chars: [Character], from: Int) -> (raw: String, end: Int)? {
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
        var inner = String(chars[from..<close])
        if let bar = inner.firstIndex(of: "|") { inner = String(inner[..<bar]) }
        if let cut = inner.firstIndex(where: { $0 == "#" || $0 == "^" }) { inner = String(inner[..<cut]) }
        let raw = inner.trimmingCharacters(in: .whitespaces)
        guard !raw.isEmpty else { return nil }
        return (raw, close + 2)
    }

    private static func mdlinkTarget(_ chars: [Character], from: Int) -> (raw: String?, end: Int)? {
        guard from <= chars.count else { return nil }
        guard let closeText = chars[from...].firstIndex(of: "]") else { return nil }
        let afterText = closeText + 1
        guard afterText < chars.count, chars[afterText] == "(" else { return nil }
        let restStart = afterText + 1
        guard let endParen = chars[restStart...].firstIndex(of: ")") else { return nil }
        let inner = String(chars[restStart..<endParen]).trimmingCharacters(in: .whitespaces)
        var dest: String
        if inner.hasPrefix("<") {
            let afterBracket = inner.dropFirst()
            guard let gt = afterBracket.firstIndex(of: ">"), gt > inner.startIndex else {
                return (nil, endParen + 1)
            }
            dest = String(afterBracket[..<gt])
        } else if let ws = inner.firstIndex(where: { $0 == " " || $0 == "\t" }) {
            dest = String(inner[..<ws])
        } else {
            dest = inner
        }
        let next = endParen + 1
        if dest.isEmpty || dest.hasPrefix("#") || dest.contains("://") || dest.hasPrefix("mailto:") {
            return (nil, next)
        }
        if let decoded = dest.removingPercentEncoding, !hasControl(decoded) {
            dest = decoded
        }
        guard !dest.isEmpty else { return (nil, next) }
        return (dest, next)
    }

    private static func hasControl(_ text: String) -> Bool {
        text.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7F }
    }

    // MARK: - Frontmatter aliases (parse.go)

    private static func frontmatterAliases(_ lines: [String]) -> [String] {
        var out: [String] = []
        var seen = Set<String>()
        var inAliases = false
        func add(_ raw: String) {
            let value = unquoteYAML(raw.trimmingCharacters(in: .whitespaces))
                .trimmingCharacters(in: .whitespaces)
            if value.isEmpty { return }
            let key = LinkResolver.fold(value)
            if seen.insert(key).inserted { out.append(value) }
        }
        for raw in lines {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if inAliases {
                if trimmed.hasPrefix("- ") {
                    add(String(trimmed.dropFirst(2)))
                    continue
                }
                if trimmed.isEmpty { continue }
                inAliases = false
            }
            guard let colon = trimmed.firstIndex(of: ":") else { continue }
            let key = trimmed[..<colon].trimmingCharacters(in: .whitespaces)
            guard key.lowercased() == "aliases" else { continue }
            let value = trimmed[trimmed.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if value.isEmpty {
                inAliases = true
                continue
            }
            if value.hasPrefix("[") && value.hasSuffix("]") {
                let inner = String(value.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
                if inner.isEmpty { continue }
                for item in inner.split(separator: ",", omittingEmptySubsequences: false) {
                    add(String(item))
                }
            } else {
                add(value)
            }
        }
        return out
    }

    private static func unquoteYAML(_ value: String) -> String {
        let chars = Array(value)
        guard chars.count >= 2 else { return value }
        if (chars[0] == "\"" && chars[chars.count - 1] == "\"")
            || (chars[0] == "'" && chars[chars.count - 1] == "'") {
            return String(chars[1..<(chars.count - 1)])
        }
        return value
    }
}

/// A live vault file a link may point at (Go `vault.FileTarget`): notes and attachments alike.
public enum LinkTargetKind: String, Sendable {
    case note
    case attachment
}

public struct LinkTargetFile: Equatable, Sendable {
    public let path: String
    public let kind: LinkTargetKind
    public let aliases: [String]

    public init(path: String, kind: LinkTargetKind = .note, aliases: [String] = []) {
        self.path = path
        self.kind = kind
        self.aliases = aliases
    }
}

/// Resolves link targets against one snapshot of the live files, mirroring `vault.LinkResolver`
/// (D10, D89): path-qualified exact (with or without `.md`), then basenames, then aliases.
public struct LinkResolver: Sendable {
    private let byPath: [String: String]
    private let byBasename: [String: [String]]
    private let byAlias: [String: [String]]

    public init(files: [LinkTargetFile]) {
        var byPath: [String: String] = [:]
        var byBasename: [String: [String]] = [:]
        var byAlias: [String: [String]] = [:]
        for file in files {
            let folded = Self.fold(file.path)
            if byPath[folded] == nil { byPath[folded] = file.path }
            let base = folded.split(separator: "/", omittingEmptySubsequences: false).last.map(String.init) ?? folded
            Self.appendUnique(&byBasename, base, file.path)
            for alias in file.aliases {
                let key = Self.fold(alias)
                if key.isEmpty { continue }
                Self.appendUnique(&byAlias, key, file.path)
            }
        }
        self.byPath = byPath
        self.byBasename = byBasename
        self.byAlias = byAlias
    }

    public init(notes: [NoteSummary]) {
        self.init(files: notes.map { LinkTargetFile(path: $0.path, kind: .note, aliases: $0.aliases) })
    }

    static func fold(_ text: String) -> String {
        text.precomposedStringWithCanonicalMapping.lowercased()
    }

    /// The live path a raw target resolves to, or nil when dangling.
    public func resolve(sourcePath: String, raw: String) -> String? {
        let target1 = Self.fold(raw.trimmingCharacters(in: .whitespacesAndNewlines))
        if target1.isEmpty { return nil }
        let target2 = target1 + ".md"
        if target1.contains("/") {
            return byPath[target1] ?? byPath[target2]
        }
        let baseMatches = Self.collect(byBasename[target1], byBasename[target2])
        if !baseMatches.isEmpty {
            var best = baseMatches[0]
            for candidate in baseMatches.dropFirst() where Self.betterLinkTarget(
                sourcePath: sourcePath, target1: target1, target2: target2, candidate, best
            ) {
                best = candidate
            }
            return best
        }
        let aliasMatches = Self.collect(byAlias[target1], byAlias[target2])
        if aliasMatches.isEmpty { return nil }
        var best = aliasMatches[0]
        for candidate in aliasMatches.dropFirst() where Self.betterAliasTarget(sourcePath: sourcePath, candidate, best) {
            best = candidate
        }
        return best
    }

    private static func collect(_ a: [String]?, _ b: [String]?) -> [String] {
        guard a != nil || b != nil else { return [] }
        var out: [String] = []
        for path in (a ?? []) + (b ?? []) where !out.contains(path) { out.append(path) }
        return out
    }

    private static func appendUnique(_ map: inout [String: [String]], _ key: String, _ path: String) {
        var list = map[key] ?? []
        if !list.contains(path) {
            list.append(path)
            map[key] = list
        }
    }

    private static func folder(_ path: String) -> String {
        if let slash = path.lastIndex(of: "/") { return String(path[..<slash]) }
        return ""
    }

    /// Exact path first, then same folder as the source, then the shorter path, then lexicographic.
    private static func betterLinkTarget(
        sourcePath: String, target1: String, target2: String, _ a: String, _ b: String
    ) -> Bool {
        func exact(_ path: String) -> Bool {
            let folded = fold(path)
            return folded == target1 || folded == target2
        }
        if exact(a) != exact(b) { return exact(a) }
        if folder(a) != folder(b) { return folder(a) == folder(sourcePath) }
        if a.utf8.count != b.utf8.count { return a.utf8.count < b.utf8.count }
        return a < b
    }

    private static func betterAliasTarget(sourcePath: String, _ a: String, _ b: String) -> Bool {
        if folder(a) != folder(b) { return folder(a) == folder(sourcePath) }
        if a.utf8.count != b.utf8.count { return a.utf8.count < b.utf8.count }
        return a < b
    }
}

/// Where a dangling link's note is created (D89), mirroring the web's `createTargetFromLink`.
public enum LinkCreateTarget: Equatable, Sendable {
    case ok(path: String, title: String, target: String)
    case failed(String)
}

public enum LinkCreate {
    /// A basename-only target creates in the source note's folder; a path-qualified target at that exact
    /// path. Invalid names return a sentence to show and create nothing.
    public static func createTarget(raw: String, sourcePath: String) -> LinkCreateTarget {
        let cleaned = raw.precomposedStringWithCanonicalMapping.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty { return .failed("That link has no note name.") }
        if cleaned.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F || $0 == "\\" }) {
            return .failed("A note name cannot contain control characters or \\.")
        }
        let title: String
        let path: String
        let target: String
        if cleaned.contains("/") {
            let withoutMd = dropMdSuffix(cleaned)
            let parts = withoutMd.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            if parts.contains(where: { part in
                part.isEmpty || part == "." || part == ".." || part.trimmingCharacters(in: .whitespacesAndNewlines) != part
            }) {
                return .failed("That link path is not a valid note path.")
            }
            path = withoutMd + ".md"
            title = parts.last ?? ""
            target = withoutMd
        } else {
            title = dropMdSuffix(cleaned).trimmingCharacters(in: .whitespacesAndNewlines)
            if title.isEmpty || title == "." || title == ".." {
                return .failed("A note needs a name.")
            }
            let folder = LinkCreate.folder(sourcePath)
            path = folder.isEmpty ? "\(title).md" : "\(folder)/\(title).md"
            target = title
        }
        if title.isEmpty { return .failed("A note needs a name.") }
        if path.utf8.count > 512 { return .failed("That note path is too long.") }
        return .ok(path: path, title: title, target: target)
    }

    /// The target text that uniquely points at a file: basename when unique, else the vault path (D89).
    public static func insertTarget(path: String, kind: LinkTargetKind = .note, files: [LinkTargetFile]) -> String {
        let base = basename(path)
        let stripped = kind == .attachment ? base : dropMdSuffix(base)
        let baseFold = LinkResolver.fold(stripped)
        let collisions = files.filter { file in
            guard file.kind == kind else { return false }
            let otherBase = kind == .attachment ? basename(file.path) : dropMdSuffix(basename(file.path))
            return LinkResolver.fold(otherBase) == baseFold && LinkResolver.fold(file.path) != LinkResolver.fold(path)
        }
        if collisions.isEmpty { return stripped }
        return kind == .attachment ? path : dropMdSuffix(path)
    }

    static func dropMdSuffix(_ name: String) -> String {
        if name.lowercased().hasSuffix(".md") { return String(name.dropLast(3)) }
        return name
    }

    static func basename(_ path: String) -> String {
        if let slash = path.lastIndex(of: "/") { return String(path[path.index(after: slash)...]) }
        return path
    }

    static func folder(_ path: String) -> String {
        if let slash = path.lastIndex(of: "/") { return String(path[..<slash]) }
        return ""
    }
}

/// The `[[` trigger under the caret (D89): UTF-16 offsets, matching `NSTextView` ranges.
public struct LinkTrigger: Equatable, Sendable {
    public let start: Int
    public let end: Int
    public let query: String
    public let embed: Bool

    public init(start: Int, end: Int, query: String, embed: Bool) {
        self.start = start
        self.end = end
        self.query = query
        self.embed = embed
    }
}

public enum LinkTriggerFinder {
    /// A link trigger on one line ending at `col` (UTF-16 offsets in the line), outside inline code.
    public static func trigger(inLine line: String, col: Int) -> LinkTrigger? {
        let ns = line as NSString
        guard col >= 0, col <= ns.length else { return nil }
        if inInlineCode(ns, at: col) { return nil }
        var open = -1
        var openEmbed = false
        var i = 0
        while i < col {
            let ch = ns.character(at: i)
            if ch == 96 {
                let run = runLength(ns, i, 96)
                var j = i + run
                var close = -1
                while j < ns.length {
                    if ns.character(at: j) != 96 {
                        j += 1
                        continue
                    }
                    let n = runLength(ns, j, 96)
                    if n == run {
                        close = j + n
                        break
                    }
                    j += n
                }
                if close >= 0 && close <= col {
                    i = close
                    continue
                }
                i += run
                continue
            }
            let hit: Int
            if ch == 33, i + 2 < ns.length, ns.character(at: i + 1) == 91, ns.character(at: i + 2) == 91 {
                hit = 3
            } else if ch == 91, i + 1 < ns.length, ns.character(at: i + 1) == 91 {
                hit = 2
            } else {
                hit = 0
            }
            if hit > 0 {
                let closeRange = ns.range(
                    of: "]]", options: [], range: NSRange(location: i + hit, length: ns.length - (i + hit))
                )
                let closeAt = closeRange.location == NSNotFound ? -1 : closeRange.location
                var nextOpen = -1
                var j = i + hit
                while j < ns.length {
                    let c = ns.character(at: j)
                    if c == 33, j + 2 < ns.length, ns.character(at: j + 1) == 91, ns.character(at: j + 2) == 91 {
                        nextOpen = j
                        break
                    }
                    if c == 91, j + 1 < ns.length, ns.character(at: j + 1) == 91 {
                        nextOpen = j
                        break
                    }
                    j += 1
                }
                let closed = closeAt >= 0 && (nextOpen < 0 || closeAt < nextOpen)
                if closed {
                    if closeAt < col {
                        i = closeAt + 2
                        continue
                    }
                    return nil
                }
                open = hit == 3 ? i + 1 : i
                openEmbed = hit == 3
                break
            }
            i += 1
        }
        guard open >= 0 else { return nil }
        let queryStart = open + 2
        guard queryStart <= col else { return nil }
        let inner = ns.substring(with: NSRange(location: queryStart, length: col - queryStart))
        if inner.rangeOfCharacter(from: CharacterSet(charactersIn: "|#^]")) != nil { return nil }
        return LinkTrigger(
            start: open - (openEmbed ? 1 : 0),
            end: col,
            query: inner,
            embed: openEmbed
        )
    }

    /// A link trigger at the caret in the whole document (UTF-16 offset), outside frontmatter, fenced
    /// code and inline code. Offsets in the result are document offsets.
    public static func trigger(in text: String, caretUtf16: Int) -> LinkTrigger? {
        let ns = text as NSString
        guard caretUtf16 >= 0, caretUtf16 <= ns.length else { return nil }
        let bodyStart = frontmatterEnd(ns) ?? 0
        if caretUtf16 < bodyStart { return nil }
        let caretLineRange = ns.lineRange(for: NSRange(location: caretUtf16, length: 0))
        let lineStart = caretLineRange.location
        var fenceChar: Character = "\0"
        var fenceLen = 0
        var pos = bodyStart
        while pos < lineStart {
            let range = ns.lineRange(for: NSRange(location: pos, length: 0))
            if range.length == 0 { break }
            let raw = ns.substring(with: range)
            if let opened = fenceOpen(trimLineEnding(raw)) {
                if fenceChar == "\0" {
                    fenceChar = opened.0
                    fenceLen = opened.1
                } else if opened.0 == fenceChar && opened.1 >= fenceLen {
                    fenceChar = "\0"
                    fenceLen = 0
                }
            }
            let next = NSMaxRange(range)
            if next <= pos { break }
            pos = next
        }
        let currentRaw = ns.substring(with: caretLineRange)
        let line = trimLineEnding(currentRaw)
        if fenceOpen(line) != nil || fenceChar != "\0" { return nil }
        let col = min(caretUtf16 - lineStart, (line as NSString).length)
        guard let hit = trigger(inLine: line, col: col) else { return nil }
        return LinkTrigger(
            start: lineStart + hit.start,
            end: lineStart + hit.end,
            query: hit.query,
            embed: hit.embed
        )
    }

    private static func runLength(_ ns: NSString, _ at: Int, _ unit: unichar) -> Int {
        var n = 0
        while at + n < ns.length && ns.character(at: at + n) == unit { n += 1 }
        return n
    }

    /// Mirrors `inInlineCode`: true when `at` sits inside a closed backtick run before it on the line.
    private static func inInlineCode(_ ns: NSString, at: Int) -> Bool {
        var i = 0
        while i < at {
            if ns.character(at: i) != 96 {
                i += 1
                continue
            }
            let run = runLength(ns, i, 96)
            var j = i + run
            var close = -1
            while j < ns.length {
                if ns.character(at: j) != 96 {
                    j += 1
                    continue
                }
                let n = runLength(ns, j, 96)
                if n == run {
                    close = j + n
                    break
                }
                j += n
            }
            if close < 0 {
                i += run
                continue
            }
            if at > i && at < close { return true }
            i = close
        }
        return false
    }

    private static func trimLineEnding(_ line: String) -> String {
        var chars = Array(line)
        while let last = chars.last, last == "\n" || last == "\r" { chars.removeLast() }
        // CRLF is one grapheme Character in Swift; strip it too.
        if let last = chars.last, last == "\r\n" { chars.removeLast() }
        return String(chars)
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

    /// UTF-16 offset just after the closing frontmatter fence, or nil when there is no closed block.
    private static func frontmatterEnd(_ ns: NSString) -> Int? {
        guard ns.hasPrefix("---\n") || ns.hasPrefix("---\r\n") else { return nil }
        var pos = (ns.range(of: "\n").location)
        guard pos != NSNotFound else { return nil }
        pos += 1
        while pos < ns.length {
            let range = ns.lineRange(for: NSRange(location: pos, length: 0))
            if range.length == 0 { break }
            let raw = trimLineEnding(ns.substring(with: range))
            let next = NSMaxRange(range)
            if raw == "---" || raw == "..." { return next }
            if next <= pos { break }
            pos = next
        }
        return nil
    }
}

/// One row in the `[[` link picker (D89): a note match or the create-new row.
public struct LinkPickerOption: Equatable, Sendable, Identifiable {
    public enum Kind: String, Sendable {
        case note
        case create
    }

    public let kind: Kind
    public let title: String
    public let path: String?
    public let folder: String
    public let insert: String

    public var id: String { "\(kind.rawValue)|\(path ?? title)" }

    public init(kind: Kind, title: String, path: String?, folder: String, insert: String) {
        self.kind = kind
        self.title = title
        self.path = path
        self.folder = folder
        self.insert = insert
    }
}

public enum LinkPicker {
    public static let limit = 12

    /// Title/path matches (exact title first, then prefix, contains, path contains) capped at 12; an empty
    /// query lists recent notes first; a create row is pinned at the tail only when nothing resolves.
    public static func options(
        query: String,
        notes: [NoteSummary],
        recentPaths: [String],
        sourcePath: String
    ) -> [LinkPickerOption] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let q = LinkResolver.fold(trimmed)
        let files = notes.map { LinkTargetFile(path: $0.path, kind: .note) }
        var ranked: [(note: NoteSummary, score: Int)] = []
        for note in notes {
            if q.isEmpty {
                ranked.append((note, 0))
                continue
            }
            let score = score(query: q, note: note)
            if score > 0 { ranked.append((note, score)) }
        }
        if q.isEmpty {
            var recentIndex: [String: Int] = [:]
            for (index, path) in recentPaths.enumerated() where recentIndex[path] == nil {
                recentIndex[path] = index
            }
            ranked.sort { a, b in
                let ra = recentIndex[a.note.path] ?? Int.max
                let rb = recentIndex[b.note.path] ?? Int.max
                if ra != rb { return ra < rb }
                if a.note.modifiedAt != b.note.modifiedAt { return a.note.modifiedAt > b.note.modifiedAt }
                return a.note.title.localizedStandardCompare(b.note.title) == .orderedAscending
            }
        } else {
            ranked.sort { a, b in
                if a.score != b.score { return a.score < b.score }
                if a.note.modifiedAt != b.note.modifiedAt { return a.note.modifiedAt > b.note.modifiedAt }
                return a.note.title.localizedStandardCompare(b.note.title) == .orderedAscending
            }
        }
        var options: [LinkPickerOption] = ranked.prefix(limit).map { item in
            LinkPickerOption(
                kind: .note,
                title: item.note.title,
                path: item.note.path,
                folder: VaultReader.folder(for: item.note.path) == topLevelFolderName
                    ? ""
                    : VaultReader.folder(for: item.note.path),
                insert: LinkCreate.insertTarget(path: item.note.path, kind: .note, files: files)
            )
        }
        if !trimmed.isEmpty {
            let resolver = LinkResolver(notes: notes)
            if resolver.resolve(sourcePath: sourcePath, raw: trimmed) == nil,
               case .ok(let path, _, let target) = LinkCreate.createTarget(raw: trimmed, sourcePath: sourcePath) {
                let folder = path.contains("/") ? String(path[..<path.lastIndex(of: "/")!]) : ""
                let create = LinkPickerOption(
                    kind: .create,
                    title: "Create note \"\(trimmed)\"",
                    path: path,
                    folder: folder,
                    insert: target
                )
                options = Array(options.prefix(limit - 1)) + [create]
            }
        }
        return options
    }

    private static func score(query q: String, note: NoteSummary) -> Int {
        let title = LinkResolver.fold(note.title)
        let path = LinkResolver.fold(note.path)
        if title == q { return 1 }
        if title.hasPrefix(q) { return 2 }
        if title.contains(q) { return 3 }
        if path.contains(q) { return 4 }
        return 0
    }

    /// The replacement for an accepted row: keeps an existing `]]` when the caret already sits before one.
    public static func insertion(trigger: LinkTrigger, insert: String, alreadyClosed: Bool) -> String {
        let prefix = trigger.embed ? "![[" : "[["
        return prefix + insert + (alreadyClosed ? "" : "]]")
    }
}
