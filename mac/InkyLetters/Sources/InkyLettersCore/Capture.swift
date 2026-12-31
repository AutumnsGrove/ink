import Foundation

/// The capture sheet's destinations on the desktop (D112, D125), in the web's pill order: New note,
/// Fleeting (Inbox) and Today.
public enum CaptureDestination: String, CaseIterable, Hashable, Sendable {
    case note
    case fleeting
    case today

    public var label: String {
        switch self {
        case .note: return "New note"
        case .fleeting: return "Fleeting"
        case .today: return "Today"
        }
    }
}

/// One captured thought as the Today screen reads it back.
public struct CaptureEntry: Equatable, Sendable {
    public let time: String
    public let text: String

    public init(time: String, text: String) {
        self.time = time
        self.text = text
    }
}

/// The result of working out a new note's vault path and title.
public enum CaptureTargetResult: Equatable, Sendable {
    case ok(path: String, title: String)
    case failed(String)
}

/// The capture sheet's pure half (D22, D74, D75, D112): the paths and titles a capture produces, the
/// `- HH:MM` lines it appends, and reading those lines back for the Today screen. Mirrors the web's
/// `web/src/lib/app/capture.ts` so both clients write the same bytes.
public enum Capture {
    public static let fleetingFolder = "Inbox"
    public static let fleetingTag = "fleeting"

    /// One captured thought as a journal line: `- HH:MM first`, continuation lines indented two spaces.
    public static func captureEntry(_ text: String, time: String) -> String {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let first = (lines.first ?? "").trimmingCharacters(in: .whitespaces)
        var out = ["- \(time) \(first)"]
        for line in lines.dropFirst() {
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                out.append("")
            } else {
                out.append("  \(trimEnd(line))")
            }
        }
        return out.joined(separator: "\n") + "\n"
    }

    /// The also-log line for a new or fleeting note (D22, D75).
    public static func logEntry(title: String, time: String) -> String {
        "- \(time) Captured [[\(title)]]\n"
    }

    /// The separator rule for appends: a leading newline only when the existing head is non-empty and does
    /// not already end with one.
    public static func appendBlock(existing: String?, entry: String) -> String {
        if let existing, !existing.isEmpty, !existing.hasSuffix("\n") {
            return "\n\(entry)"
        }
        return entry
    }

    /// A new note's body from the capture text.
    public static func captureBody(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
    }

    /// A fleeting note's body: frontmatter with the `fleeting` tag above the words.
    public static func fleetingBody(_ text: String) -> String {
        "---\ntags:\n  - \(fleetingTag)\n---\n\n" + captureBody(text)
    }

    /// Pull the `- HH:MM text` entries back out of a daily note for the Captured today card.
    public static func parseCaptureEntries(_ content: String) -> [CaptureEntry] {
        let body = bodyAfterFrontmatter(content).replacingOccurrences(of: "\r\n", with: "\n")
        var out: [CaptureEntry] = []
        var currentTime: String?
        var parts: [String] = []
        var pendingBlank = false

        func flush() {
            if let time = currentTime {
                out.append(CaptureEntry(time: time, text: parts.joined(separator: " ")))
            }
            currentTime = nil
            parts = []
            pendingBlank = false
        }

        for line in body.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
            if let (time, text) = parseCaptureLine(line) {
                flush()
                currentTime = time
                parts = [text]
                continue
            }
            if currentTime != nil && line.isEmpty {
                pendingBlank = true
                continue
            }
            if currentTime != nil && line.hasPrefix("  ") {
                if pendingBlank {
                    parts.append("")
                    pendingBlank = false
                }
                parts.append(line.trimmingCharacters(in: .whitespaces))
                continue
            }
            flush()
        }
        flush()
        return out
    }

    /// Everything up to and including the closing fence line of a leading frontmatter block, or the empty
    /// string when there is none (or the block never closes). `prefix + bodyAfterFrontmatter` is `content`.
    public static func frontmatterPrefix(_ content: String) -> String {
        guard let end = frontmatterEnd(content) else { return "" }
        return String(content[..<end])
    }

    /// The note body after a leading frontmatter block, or the whole content when there is none.
    public static func bodyAfterFrontmatter(_ content: String) -> String {
        guard let end = frontmatterEnd(content) else { return content }
        return String(content[end...])
    }

    /// The index just after the closing fence line, scanned by unicode scalar so CRLF (one grapheme in
    /// Swift) is still two bytes and an unclosed block returns nil.
    private static func frontmatterEnd(_ content: String) -> String.Index? {
        let scalars = content.unicodeScalars
        guard content.hasPrefix("---\n") || content.hasPrefix("---\r\n") else { return nil }
        guard let firstNewline = scalars.firstIndex(of: "\n") else { return nil }
        var lineStart = scalars.index(after: firstNewline)
        let end = scalars.endIndex
        while lineStart <= end {
            var lineEnd = lineStart
            while lineEnd < end && scalars[lineEnd] != "\n" {
                lineEnd = scalars.index(after: lineEnd)
            }
            var closeEnd = lineEnd
            if closeEnd > lineStart && scalars[scalars.index(before: closeEnd)] == "\r" {
                closeEnd = scalars.index(before: closeEnd)
            }
            let line = String(scalars[lineStart..<closeEnd])
            if line == "---" || line == "..." {
                if lineEnd < end {
                    return scalars.index(after: lineEnd)
                }
                return end
            }
            if lineEnd >= end { return nil }
            lineStart = scalars.index(after: lineEnd)
        }
        return nil
    }

    /// The title a capture gets when the title field is blank: the first line with markdown markers and any
    /// list prefix stripped, first six words, slashes turned into dashes, "Untitled" when nothing is left.
    public static func deriveTitle(_ text: String) -> String {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        let first = normalized.split(separator: "\n", omittingEmptySubsequences: false).first.map(String.init) ?? ""
        var line = first.trimmingCharacters(in: .whitespacesAndNewlines)
        line = replacing(#"^[-*+]\s+(?:\[[ xX]\]\s*)?"#, in: line)
        line = replacing(#"^#{1,6}\s+"#, in: line)
        line = replacing(#"^>\s*"#, in: line)
        let strip: Set<Character> = ["#", "*", ">", "[", "]", "`", "=", "^"]
        line = String(line.filter { !strip.contains($0) })
        line = line.replacingOccurrences(of: "\\", with: "-").replacingOccurrences(of: "/", with: "-")
        line = line.unicodeScalars.map { scalar -> String in
            let value = scalar.value
            if value <= 0x1F || value == 0x7F {
                return " "
            }
            return String(scalar)
        }.joined()
        line = line.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        let words = line.split(separator: " ").map(String.init).prefix(6).joined(separator: " ")
        let shortened = String(words.prefix(120)).trimmingCharacters(in: .whitespaces)
        if shortened.isEmpty || shortened == "." || shortened == ".." || !hasLetterOrNumber(shortened) {
            return "Untitled"
        }
        return shortened
    }

    /// The vault path and title for a capture (D74, D75, D112). A typed title containing `/` is a folder
    /// path and overrides the picker folder; a blank title is derived from the text inside the picker
    /// folder. A path already in use gets ` 2`, ` 3` appended to the title.
    public static func captureTarget(
        titleInput: String,
        text: String,
        folder: String,
        existingPaths: [String]
    ) -> CaptureTargetResult {
        let raw = titleInput.precomposedStringWithCanonicalMapping
            .trimmingCharacters(in: .whitespacesAndNewlines)
        var folder = folder.precomposedStringWithCanonicalMapping
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        var title: String
        if !raw.isEmpty {
            var t = raw
            if t.lowercased().hasSuffix(".md") {
                t = String(t.dropLast(3)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            let segs = t.split(separator: "/", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            if segs.contains(where: { $0.isEmpty }) {
                return .failed("A note needs a title.")
            }
            if segs.count > 1 {
                folder = segs.dropLast().joined(separator: "/")
                title = segs[segs.count - 1]
            } else {
                title = segs[0]
            }
        } else {
            title = deriveTitle(text)
        }
        // A derived title can carry decomposed Unicode from pasted text; the vault path must be NFC.
        title = title.precomposedStringWithCanonicalMapping
        let folderSegs = folder.isEmpty
            ? []
            : folder.split(separator: "/", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        if folderSegs.contains(where: { segmentProblem($0) }) {
            return .failed("That title cannot be used.")
        }
        if title.isEmpty || title == "." || title == ".." || hasBadTitleCharacter(title) || title.contains("/") {
            return .failed("That title cannot be used.")
        }
        let taken = Set(existingPaths.map(foldPath))
        let prefix = folder.isEmpty ? "" : "\(folder)/"
        var candidateTitle = title
        var candidatePath = "\(prefix)\(candidateTitle).md"
        var n = 1
        while taken.contains(foldPath(candidatePath)) {
            n += 1
            if n > 1000 {
                return .failed("That title is too long.")
            }
            candidateTitle = "\(title) \(n)"
            candidatePath = "\(prefix)\(candidateTitle).md"
        }
        if candidatePath.utf8.count > 512 {
            return .failed("That title is too long.")
        }
        return .ok(path: candidatePath, title: candidateTitle)
    }

    private static func parseCaptureLine(_ line: String) -> (time: String, text: String)? {
        let chars = Array(line)
        guard chars.count >= 8, chars[0] == "-", chars[1] == " ", chars[4] == ":", chars[7] == " " else {
            return nil
        }
        guard isASCIIDigit(chars[2]), isASCIIDigit(chars[3]), isASCIIDigit(chars[5]), isASCIIDigit(chars[6]) else {
            return nil
        }
        let time = String(chars[2...6])
        let text = String(chars[8...]).trimmingCharacters(in: .whitespaces)
        return (time, text)
    }

    private static func isASCIIDigit(_ character: Character) -> Bool {
        guard character.isASCII, let value = character.asciiValue else { return false }
        return value >= 48 && value <= 57
    }

    private static func trimEnd(_ text: String) -> String {
        var chars = Array(text)
        while let last = chars.last, last.isWhitespace {
            chars.removeLast()
        }
        return String(chars)
    }

    private static func replacing(_ pattern: String, in text: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        let range = NSRange(text.startIndex..., in: text)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: "")
    }

    private static func hasLetterOrNumber(_ text: String) -> Bool {
        for scalar in text.unicodeScalars {
            switch scalar.properties.generalCategory {
            case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
                 .decimalNumber, .letterNumber, .otherNumber:
                return true
            default:
                continue
            }
        }
        return false
    }

    private static func segmentProblem(_ segment: String) -> Bool {
        segment.isEmpty || segment == "." || segment == ".." || hasBadTitleCharacter(segment)
    }

    private static func hasBadTitleCharacter(_ text: String) -> Bool {
        for scalar in text.unicodeScalars {
            let value = scalar.value
            if value <= 0x1F || value == 0x7F || scalar == "\\" {
                return true
            }
        }
        return false
    }

    /// The comparison key two paths must not share (server: folder-equivalent, D62).
    private static func foldPath(_ path: String) -> String {
        path.precomposedStringWithCanonicalMapping.lowercased()
    }
}
