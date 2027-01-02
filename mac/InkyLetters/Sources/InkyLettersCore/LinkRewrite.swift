import Foundation

/// Byte-preserving Swift port of the server's move rewriter (`internal/vault/rewrite.go`, D89–D91): every
/// wikilink, embed and internal markdown link that resolved to the old path before a move is rewritten so
/// it resolves to the new path after it, and every other byte is kept, including aliases, headings, embed
/// widths, markdown link titles and CR/LF endings. Frontmatter, fenced code and inline code are skipped.
/// Held to the shared conformance fixture in `internal/vault/testdata/conformance.json` (`rewrite`).
public enum LinkRewrite {
    /// Rewrites the links in a note that itself did not move (`srcPath` is its old and new path).
    public static func rewriteMovedLinks(
        _ content: String,
        srcPath: String,
        oldPath: String,
        newPath: String,
        pre: LinkResolver,
        post: LinkResolver
    ) -> String {
        rewriteMovedLinksFrom(
            content,
            preSrcPath: srcPath,
            postSrcPath: srcPath,
            oldPath: oldPath,
            newPath: newPath,
            pre: pre,
            post: post
        )
    }

    /// The same for a note that itself moved: its links resolved from `preSrcPath` before the move and are
    /// checked from `postSrcPath` afterwards (the moved note's own self-links, D91).
    public static func rewriteMovedLinksFrom(
        _ content: String,
        preSrcPath: String,
        postSrcPath: String,
        oldPath: String,
        newPath: String,
        pre: LinkResolver,
        post: LinkResolver
    ) -> String {
        if content.isEmpty || oldPath == newPath { return content }
        let bytes = Array(content.utf8)
        let offset = frontmatterEnd(bytes)
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count + 16)
        out.append(contentsOf: bytes[0..<offset])

        var fenceChar: UInt8 = 0
        var fenceLen = 0
        var i = offset
        while i < bytes.count {
            var rawEnd = bytes.count
            if let nl = bytes[i...].firstIndex(of: 0x0A) { rawEnd = nl + 1 }
            let raw = Array(bytes[i..<rawEnd])
            let (text, eol) = splitEOL(raw)
            if let found = fenceOpen(text) {
                if fenceChar == 0 {
                    fenceChar = found.0
                    fenceLen = found.1
                } else if found.0 == fenceChar && found.1 >= fenceLen {
                    fenceChar = 0
                    fenceLen = 0
                }
                out.append(contentsOf: raw)
                i = rawEnd
                continue
            }
            if fenceChar != 0 {
                out.append(contentsOf: raw)
                i = rawEnd
                continue
            }
            out.append(contentsOf: rewriteMovedLine(
                text,
                preSrcPath: preSrcPath,
                postSrcPath: postSrcPath,
                oldPath: oldPath,
                newPath: newPath,
                pre: pre,
                post: post
            ))
            out.append(contentsOf: eol)
            i = rawEnd
        }
        return String(decoding: out, as: UTF8.self)
    }

    // MARK: - Lines and fences (rewrite.go, parse.go)

    private static func splitEOL(_ raw: [UInt8]) -> (text: [UInt8], eol: [UInt8]) {
        if raw.count >= 2, raw[raw.count - 2] == 0x0D, raw[raw.count - 1] == 0x0A {
            return (Array(raw[0..<(raw.count - 2)]), [0x0D, 0x0A])
        }
        if let last = raw.last, last == 0x0A || last == 0x0D {
            return (Array(raw[0..<(raw.count - 1)]), [last])
        }
        return (raw, [])
    }

    private static func fenceOpen(_ line: [UInt8]) -> (UInt8, Int)? {
        var i = 0
        while i < line.count, line[i] == 0x20 { i += 1 }
        guard i <= 3, i < line.count else { return nil }
        let c = line[i]
        guard c == 0x60 || c == 0x7E else { return nil }
        var n = 0
        while i + n < line.count, line[i + n] == c { n += 1 }
        return n >= 3 ? (c, n) : nil
    }

    private static func runLen(_ bytes: [UInt8], _ at: Int, _ c: UInt8) -> Int {
        var n = 0
        while at + n < bytes.count, bytes[at + n] == c { n += 1 }
        return n
    }

    private static func findCodeSpanEnd(_ bytes: [UInt8], from: Int, run: Int) -> Int? {
        var i = from
        while i < bytes.count {
            if bytes[i] != 0x60 {
                i += 1
                continue
            }
            let n = runLen(bytes, i, 0x60)
            if n == run { return i + n }
            i += n
        }
        return nil
    }

    /// Byte offset where the body starts: 0 without a closed leading YAML block, else just past its closing
    /// delimiter's line, matching `frontmatterEnd` in rewrite.go (accepts `---` and `...`).
    private static func frontmatterEnd(_ content: [UInt8]) -> Int {
        let dash: [UInt8] = [0x2D, 0x2D, 0x2D]
        func hasPrefix(_ at: Int, _ prefix: [UInt8]) -> Bool {
            guard at + prefix.count <= content.count else { return false }
            for k in 0..<prefix.count where content[at + k] != prefix[k] { return false }
            return true
        }
        guard hasPrefix(0, dash + [0x0A]) || hasPrefix(0, dash + [0x0D, 0x0A]) else { return 0 }
        var pos = 0
        while pos < content.count, content[pos] != 0x0A { pos += 1 }
        pos += 1
        while pos < content.count {
            var rawEnd = content.count
            if let nl = content[pos...].firstIndex(of: 0x0A) { rawEnd = nl + 1 }
            let raw = Array(content[pos..<rawEnd])
            let line = String(decoding: raw, as: UTF8.self)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\n\r"))
            if line == "---" || line == "..." { return rawEnd }
            pos = rawEnd
        }
        return 0
    }

    // MARK: - One line (rewriteMovedLine)

    private static func startsWith(_ bytes: [UInt8], _ at: Int, _ token: [UInt8]) -> Bool {
        guard at >= 0, at + token.count <= bytes.count else { return false }
        for k in 0..<token.count where bytes[at + k] != token[k] { return false }
        return true
    }

    private static func indexOf(_ bytes: [UInt8], _ token: [UInt8], from: Int) -> Int? {
        guard !token.isEmpty, from <= bytes.count - token.count else { return nil }
        var i = max(0, from)
        while i + token.count <= bytes.count {
            var match = true
            for k in 0..<token.count where bytes[i + k] != token[k] {
                match = false
                break
            }
            if match { return i }
            i += 1
        }
        return nil
    }

    private static func rewriteMovedLine(
        _ line: [UInt8],
        preSrcPath: String,
        postSrcPath: String,
        oldPath: String,
        newPath: String,
        pre: LinkResolver,
        post: LinkResolver
    ) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(line.count)
        var i = 0
        while i < line.count {
            if line[i] == 0x60 {
                let run = runLen(line, i, 0x60)
                if let end = findCodeSpanEnd(line, from: i + run, run: run) {
                    out.append(contentsOf: line[i..<end])
                    i = end
                    continue
                }
                out.append(contentsOf: line[i..<(i + run)])
                i += run
                continue
            }
            if startsWith(line, i, Array("![[".utf8)) {
                if let hit = bracketInner(line, from: i + 3) {
                    let (next, changed) = rewriteWikiTarget(
                        hit.inner,
                        preSrcPath: preSrcPath,
                        postSrcPath: postSrcPath,
                        oldPath: oldPath,
                        newPath: newPath,
                        pre: pre,
                        post: post
                    )
                    if changed {
                        out.append(contentsOf: Array("![[".utf8))
                        out.append(contentsOf: next)
                        out.append(contentsOf: Array("]]".utf8))
                    } else {
                        out.append(contentsOf: line[i..<hit.end])
                    }
                    i = hit.end
                    continue
                }
                out.append(contentsOf: Array("![[".utf8))
                i += 3
                continue
            }
            if startsWith(line, i, Array("[[".utf8)) {
                if let hit = bracketInner(line, from: i + 2) {
                    let (next, changed) = rewriteWikiTarget(
                        hit.inner,
                        preSrcPath: preSrcPath,
                        postSrcPath: postSrcPath,
                        oldPath: oldPath,
                        newPath: newPath,
                        pre: pre,
                        post: post
                    )
                    if changed {
                        out.append(contentsOf: Array("[[".utf8))
                        out.append(contentsOf: next)
                        out.append(contentsOf: Array("]]".utf8))
                    } else {
                        out.append(contentsOf: line[i..<hit.end])
                    }
                    i = hit.end
                    continue
                }
                out.append(contentsOf: Array("[[".utf8))
                i += 2
                continue
            }
            if line[i] == 0x5B {
                if let rep = rewriteMarkdownLink(
                    line,
                    at: i,
                    preSrcPath: preSrcPath,
                    postSrcPath: postSrcPath,
                    oldPath: oldPath,
                    newPath: newPath,
                    pre: pre,
                    post: post
                ) {
                    out.append(contentsOf: rep.segment)
                    i = rep.end
                    continue
                }
                out.append(line[i])
                i += 1
                continue
            }
            out.append(line[i])
            i += 1
        }
        return out
    }

    private static func bracketInner(_ line: [UInt8], from: Int) -> (inner: [UInt8], end: Int)? {
        guard let close = indexOf(line, Array("]]".utf8), from: from) else { return nil }
        return (Array(line[from..<close]), close + 2)
    }

    // MARK: - Targets (rewriteWikiTarget, movedLinkTarget)

    private static func rewriteWikiTarget(
        _ inner: [UInt8],
        preSrcPath: String,
        postSrcPath: String,
        oldPath: String,
        newPath: String,
        pre: LinkResolver,
        post: LinkResolver
    ) -> ([UInt8], Bool) {
        var cut = inner.count
        for (i, b) in inner.enumerated() where b == 0x7C || b == 0x23 || b == 0x5E {
            cut = i
            break
        }
        let head = Array(inner[0..<cut])
        let tail = Array(inner[cut...])
        let trimmed = String(decoding: head, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return (inner, false) }
        guard pre.resolve(sourcePath: preSrcPath, raw: trimmed) == oldPath else { return (inner, false) }
        let (candidate, changed) = movedLinkTarget(
            raw: trimmed,
            postSrcPath: postSrcPath,
            oldPath: oldPath,
            newPath: newPath,
            post: post
        )
        if !changed || candidate == trimmed { return (inner, false) }
        let trimmedBytes = Array(trimmed.utf8)
        guard let at = indexOf(head, trimmedBytes, from: 0) else { return (inner, false) }
        var out: [UInt8] = []
        out.append(contentsOf: head[0..<at])
        out.append(contentsOf: Array(candidate.utf8))
        out.append(contentsOf: head[(at + trimmedBytes.count)...])
        out.append(contentsOf: tail)
        return (out, true)
    }

    private static func title(_ path: String) -> String {
        var base = path
        if let slash = base.lastIndex(of: "/") { base = String(base[base.index(after: slash)...]) }
        if base.hasSuffix(".md") { base = String(base.dropLast(3)) }
        return base
    }

    private static func dropMDSuffix(_ path: String) -> String {
        path.hasSuffix(".md") ? String(path.dropLast(3)) : path
    }

    private static func movedLinkTarget(
        raw: String,
        postSrcPath: String,
        oldPath: String,
        newPath: String,
        post: LinkResolver
    ) -> (String, Bool) {
        let oldTitle = title(oldPath)
        let newTitle = title(newPath)
        var suffix = ""
        if raw.lowercased().hasSuffix(".md") { suffix = String(raw.suffix(3)) }
        if raw.contains("/") {
            let candidate = dropMDSuffix(newPath) + suffix
            if post.resolve(sourcePath: postSrcPath, raw: candidate) != newPath { return (raw, false) }
            return (candidate, candidate != raw)
        }
        if oldTitle == newTitle {
            if post.resolve(sourcePath: postSrcPath, raw: raw) == newPath { return (raw, false) }
            let candidate = dropMDSuffix(newPath) + suffix
            if post.resolve(sourcePath: postSrcPath, raw: candidate) != newPath { return (raw, false) }
            return (candidate, candidate != raw)
        }
        let rawTitle = suffix.isEmpty ? raw : String(raw.dropLast(3))
        if rawTitle.lowercased() != oldTitle.lowercased(),
           post.resolve(sourcePath: postSrcPath, raw: raw) == newPath {
            return (raw, false)
        }
        let candidate = newTitle + suffix
        if post.resolve(sourcePath: postSrcPath, raw: candidate) != newPath { return (raw, false) }
        return (candidate, candidate != raw)
    }

    // MARK: - Markdown links (rewriteMdAt)

    private static func rewriteMarkdownLink(
        _ line: [UInt8],
        at i: Int,
        preSrcPath: String,
        postSrcPath: String,
        oldPath: String,
        newPath: String,
        pre: LinkResolver,
        post: LinkResolver
    ) -> (segment: [UInt8], end: Int)? {
        guard let closeTextRel = line[(i + 1)...].firstIndex(of: 0x5D) else { return nil }
        let afterText = closeTextRel + 1
        guard afterText < line.count, line[afterText] == 0x28 else { return nil }
        guard let closeParen = line[(afterText + 1)...].firstIndex(of: 0x29) else { return nil }
        let innerStart = afterText + 1
        let innerEnd = closeParen
        let end = innerEnd + 1
        let inner = Array(line[innerStart..<innerEnd])
        var lead = 0
        while lead < inner.count, inner[lead] == 0x20 || inner[lead] == 0x09 { lead += 1 }
        if lead == inner.count { return (Array(line[i..<end]), end) }
        let rest = Array(inner[lead...])
        var destRaw: [UInt8]
        var destStart: Int
        var destEnd: Int
        var angle = false
        if rest[0] == 0x3C {
            guard let closeAngle = rest.firstIndex(of: 0x3E), closeAngle > 0 else {
                return (Array(line[i..<end]), end)
            }
            destRaw = Array(rest[1..<closeAngle])
            destStart = lead + 1
            destEnd = lead + closeAngle
            angle = true
        } else {
            var destEndRel = rest.count
            if let space = rest.firstIndex(where: { $0 == 0x20 || $0 == 0x09 }) { destEndRel = space }
            destRaw = Array(rest[0..<destEndRel])
            destStart = lead
            destEnd = lead + destEndRel
        }
        if destRaw.isEmpty { return (Array(line[i..<end]), end) }
        let destString = String(decoding: destRaw, as: UTF8.self)
        if destString.hasPrefix("#") || destString.contains("://") || destString.hasPrefix("mailto:") {
            return (Array(line[i..<end]), end)
        }
        var decoded = destString
        if let unescaped = pathUnescape(destRaw), !hasControl(unescaped) { decoded = unescaped }
        guard pre.resolve(sourcePath: preSrcPath, raw: decoded) == oldPath else {
            return (Array(line[i..<end]), end)
        }
        let (candidate, changed) = movedLinkTarget(
            raw: decoded,
            postSrcPath: postSrcPath,
            oldPath: oldPath,
            newPath: newPath,
            post: post
        )
        if !changed || candidate == decoded { return (Array(line[i..<end]), end) }
        var outDest = candidate
        if !angle && (candidate.contains(" ") || candidate.contains("\t") || destString.contains("%")) {
            outDest = encodeLinkPath(candidate)
        }
        var newInner: [UInt8] = []
        newInner.append(contentsOf: inner[0..<destStart])
        newInner.append(contentsOf: Array(outDest.utf8))
        newInner.append(contentsOf: inner[destEnd...])
        var segment: [UInt8] = []
        segment.append(contentsOf: line[i..<innerStart])
        segment.append(contentsOf: newInner)
        segment.append(contentsOf: line[innerEnd..<end])
        return (segment, end)
    }

    private static func hasControl(_ text: String) -> Bool {
        text.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7F }
    }

    /// Go's `url.PathUnescape` for a link destination: `%XX` becomes a byte, `+` stays literal, and an
    /// invalid escape returns nil (the caller keeps the raw spelling).
    static func pathUnescape(_ bytes: [UInt8]) -> String? {
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count)
        var i = 0
        func hex(_ b: UInt8) -> UInt8? {
            switch b {
            case 0x30...0x39: return b - 0x30
            case 0x41...0x46: return b - 0x41 + 10
            case 0x61...0x66: return b - 0x61 + 10
            default: return nil
            }
        }
        while i < bytes.count {
            if bytes[i] == 0x25 {
                guard i + 2 < bytes.count, let hi = hex(bytes[i + 1]), let lo = hex(bytes[i + 2]) else {
                    return nil
                }
                out.append(hi << 4 | lo)
                i += 3
            } else {
                out.append(bytes[i])
                i += 1
            }
        }
        return String(decoding: out, as: UTF8.self)
    }

    /// Go's `encodeLinkPath`: percent-encode each path segment with `url.PathEscape`, keeping `/`
    /// separators. Go keeps `A-Za-z0-9-_.~:@&=+$` unescaped and escapes the rest.
    static func encodeLinkPath(_ path: String) -> String {
        path.split(separator: "/", omittingEmptySubsequences: false)
            .map { goPathEscape(String($0)) }
            .joined(separator: "/")
    }

    static func goPathEscape(_ segment: String) -> String {
        let hex = Array("0123456789ABCDEF".utf8)
        var out: [UInt8] = []
        for b in segment.utf8 {
            let keep: Bool
            switch b {
            case 0x41...0x5A, 0x61...0x7A, 0x30...0x39,
                 0x2D, 0x5F, 0x2E, 0x7E, // - _ . ~
                 0x3A, 0x40, 0x26, 0x3D, 0x2B, 0x24: // : @ & = + $
                keep = true
            default:
                keep = false
            }
            if keep {
                out.append(b)
            } else {
                out.append(0x25)
                out.append(hex[Int(b >> 4)])
                out.append(hex[Int(b & 0x0F)])
            }
        }
        return String(decoding: out, as: UTF8.self)
    }
}
