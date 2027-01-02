import Foundation

/// One version row from `GET /api/versions/{path}`, matching the web's `VersionRow`.
public struct VersionRow: Decodable, Equatable, Sendable {
    public let id: Int
    public let hash: String
    public let size: Int
    public let ts: Int64
    public let device: String
    public let kind: String
    public let parentHash: String?

    enum CodingKeys: String, CodingKey {
        case id, hash, size, ts, device, kind
        case parentHash = "parent_hash"
    }

    public init(
        id: Int,
        hash: String,
        size: Int,
        ts: Int64,
        device: String,
        kind: String,
        parentHash: String? = nil
    ) {
        self.id = id
        self.hash = hash
        self.size = size
        self.ts = ts
        self.device = device
        self.kind = kind
        self.parentHash = parentHash
    }
}

public enum HistoryError: Error, LocalizedError, Equatable {
    case badURL
    case badResponse(Int)
    case decode

    public var errorDescription: String? {
        switch self {
        case .badURL: return "The server address is not usable."
        case .badResponse(let status): return "The server answered \(status)."
        case .decode: return "The server's answer could not be read."
        }
    }
}

/// The two read-only server routes History uses (D137), on the server the agent's status.json names.
public enum HistoryEndpoint {
    /// Mirrors the web `noteHref`: each path segment is `encodeURIComponent`-escaped, slashes kept.
    public static func noteHref(_ path: String) -> String {
        path.split(separator: "/", omittingEmptySubsequences: false)
            .map { encodeURIComponent(String($0)) }
            .joined(separator: "/")
    }

    static func encodeURIComponent(_ text: String) -> String {
        var out = ""
        for b in text.utf8 {
            let keep: Bool
            switch b {
            case 0x41...0x5A, 0x61...0x7A, 0x30...0x39,
                 0x2D, 0x5F, 0x2E, 0x21, 0x7E, 0x2A, 0x27, 0x28, 0x29: // - _ . ! ~ * ' ( )
                keep = true
            default:
                keep = false
            }
            if keep {
                out.unicodeScalars.append(UnicodeScalar(b))
            } else {
                out += String(format: "%%%02X", b)
            }
        }
        return out
    }

    public static func versionsURL(server: String, path: String) -> URL? {
        URL(string: base(server) + "/api/versions/" + noteHref(path))
    }

    public static func contentURL(server: String, hash: String) -> URL? {
        URL(string: base(server) + "/api/contents/" + hash)
    }

    private static func base(_ server: String) -> String {
        var s = server.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        return s
    }
}

/// The read-only History client: versions of one note, and one version's bytes. Only the server the Go
/// agent already mirrors with is used; the app never writes through it (D2).
public struct HistoryClient: Sendable {
    public let server: String
    private let session: URLSession

    public init(server: String, session: URLSession = .shared) {
        self.server = server
        self.session = session
    }

    private func fetch(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw HistoryError.badURL
        }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw HistoryError.badResponse(http.statusCode)
        }
        return data
    }

    public func versions(path: String) async throws -> [VersionRow] {
        guard let url = HistoryEndpoint.versionsURL(server: server, path: path) else {
            throw HistoryError.badURL
        }
        let data = try await fetch(url)
        struct Wrapper: Decodable { let versions: [VersionRow] }
        guard let parsed = try? JSONDecoder().decode(Wrapper.self, from: data) else {
            throw HistoryError.decode
        }
        return parsed.versions
    }

    public func content(hash: String) async throws -> String {
        guard let url = HistoryEndpoint.contentURL(server: server, hash: hash) else {
            throw HistoryError.badURL
        }
        let data = try await fetch(url)
        return String(decoding: data, as: UTF8.self)
    }
}

/// The History restore rule (D138): restoring writes an old version over the note's current file, so
/// today's bytes must be kept first when they are not already in the versions list (the web's outbox
/// makes today's save a version before the restore lands; the desktop's agent may not have pushed yet).
public enum NoteRestore {
    /// True when the local bytes must be kept as a conflict copy before the restored version is written:
    /// they differ from the restored bytes and cannot be shown to be the server's current head.
    public static func mustPreserveLocalCopy(
        currentLocal: String,
        serverHead: String?,
        restored: String
    ) -> Bool {
        if currentLocal == restored { return false }
        if let serverHead, currentLocal == serverHead { return false }
        return true
    }
}

/// The History panel's pure rules, mirroring `web/src/lib/app/history.ts` (S8b, G3) and the diff in
/// `web/src/lib/sync/merge3.ts`, so the desktop shows the same rows, labels and line diffs as the web.
public enum VersionHistory {
    public enum DiffMark: String, Sendable {
        case add = "+"
        case del = "-"
        case eq = "="
        case gap = "…"
    }

    public struct DiffLine: Equatable, Sendable {
        public let mark: DiffMark
        public let text: String

        public init(mark: DiffMark, text: String) {
            self.mark = mark
            self.text = text
        }
    }

    public struct Hunk: Equatable, Sendable {
        public var start: Int
        public var end: Int
        public var lines: [String]
    }

    // MARK: - Diff

    /// Splits text into lines that keep their newlines, so a join is the exact original bytes.
    static func splitLines(_ text: String) -> [String] {
        if text.isEmpty { return [] }
        var out: [String] = []
        var current: [Character] = []
        for ch in text {
            current.append(ch)
            if ch == "\n" {
                out.append(String(current))
                current = []
            }
        }
        if !current.isEmpty { out.append(String(current)) }
        return out
    }

    private enum EditOp {
        case equal
        case delete
        case insert
    }

    /// Myers O(ND) diff over two line arrays (port of merge3.ts `myers`).
    private static func myers(_ a: [String], _ b: [String]) -> [EditOp] {
        let n = a.count
        let m = b.count
        if n == 0 { return Array(repeating: .insert, count: m) }
        if m == 0 { return Array(repeating: .delete, count: n) }
        let max = n + m
        let offset = max
        var v = [Int](repeating: 0, count: 2 * max + 1)
        var trace: [[Int]] = []
        var found = false
        for d in 0...max {
            trace.append(v)
            var k = -d
            while k <= d {
                let ki = k + offset
                let x: Int
                if k == -d || (k != d && v[ki - 1] < v[ki + 1]) {
                    x = v[ki + 1]
                } else {
                    x = v[ki - 1] + 1
                }
                var xx = x
                var y = xx - k
                while xx < n && y < m && a[xx] == b[y] {
                    xx += 1
                    y += 1
                }
                v[ki] = xx
                if xx >= n && y >= m {
                    found = true
                    break
                }
                k += 2
            }
            if found { break }
        }
        var ops: [EditOp] = []
        var x = n
        var y = m
        var d = trace.count - 1
        while d > 0 {
            let prev = trace[d]
            let k = x - y
            let ki = k + offset
            let prevK: Int
            if k == -d || (k != d && prev[ki - 1] < prev[ki + 1]) {
                prevK = k + 1
            } else {
                prevK = k - 1
            }
            let prevX = prev[prevK + offset]
            let prevY = prevX - prevK
            while x > prevX && y > prevY {
                ops.append(.equal)
                x -= 1
                y -= 1
            }
            if x == prevX {
                ops.append(.insert)
                y -= 1
            } else {
                ops.append(.delete)
                x -= 1
            }
            d -= 1
        }
        while x > 0 && y > 0 {
            ops.append(.equal)
            x -= 1
            y -= 1
        }
        while x > 0 {
            ops.append(.delete)
            x -= 1
        }
        while y > 0 {
            ops.append(.insert)
            y -= 1
        }
        ops.reverse()
        return ops
    }

    /// Hunks that replace base[start:end) with `lines` (port of merge3.ts `diffLines`).
    static func diffLines(base: [String], other: [String]) -> [Hunk] {
        var prefix = 0
        while prefix < base.count, prefix < other.count, base[prefix] == other[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < base.count - prefix, suffix < other.count - prefix,
              base[base.count - 1 - suffix] == other[other.count - 1 - suffix] {
            suffix += 1
        }
        let a = Array(base[prefix..<(base.count - suffix)])
        let b = Array(other[prefix..<(other.count - suffix)])
        let edits = myers(a, b)
        var hunks: [Hunk] = []
        var ai = 0
        var bi = 0
        var current: Hunk?
        func flush() {
            if var cur = current {
                cur.start += prefix
                cur.end += prefix
                hunks.append(cur)
                current = nil
            }
        }
        for op in edits {
            switch op {
            case .equal:
                flush()
                ai += 1
                bi += 1
            case .delete:
                if current == nil { current = Hunk(start: ai, end: ai, lines: []) }
                ai += 1
                current?.end = ai
            case .insert:
                if current == nil { current = Hunk(start: ai, end: ai, lines: []) }
                current?.lines.append(b[bi])
                bi += 1
            }
        }
        flush()
        return hunks
    }

    /// The line diff between a version and the one before it; `previous` nil means the first version.
    public static func diff(previous: String?, current: String, context: Int = 3) -> [DiffLine] {
        let cur = splitLines(current)
        if previous == nil {
            return cur.map { DiffLine(mark: .add, text: stripNl($0)) }
        }
        let base = splitLines(previous ?? "")
        let hunks = diffLines(base: base, other: cur)
        if hunks.isEmpty { return [] }
        var lines: [DiffLine] = []
        var at = 0
        for hunk in hunks {
            if hunk.start > at {
                for i in at..<hunk.start {
                    lines.append(DiffLine(mark: .eq, text: stripNl(base[i])))
                }
            }
            if hunk.end > hunk.start {
                for i in hunk.start..<hunk.end {
                    lines.append(DiffLine(mark: .del, text: stripNl(base[i])))
                }
            }
            for line in hunk.lines {
                lines.append(DiffLine(mark: .add, text: stripNl(line)))
            }
            at = hunk.end
        }
        if at < base.count {
            for i in at..<base.count {
                lines.append(DiffLine(mark: .eq, text: stripNl(base[i])))
            }
        }
        return trimContext(lines, context: context)
    }

    private static func stripNl(_ line: String) -> String {
        line.hasSuffix("\n") ? String(line.dropLast()) : line
    }

    private static func trimContext(_ lines: [DiffLine], context: Int) -> [DiffLine] {
        var out: [DiffLine] = []
        var i = 0
        while i < lines.count {
            if lines[i].mark != .eq {
                out.append(lines[i])
                i += 1
                continue
            }
            var j = i
            while j < lines.count, lines[j].mark == .eq { j += 1 }
            let run = Array(lines[i..<j])
            if run.count <= context * 2 + 1 {
                out.append(contentsOf: run)
            } else {
                out.append(contentsOf: run.prefix(context))
                out.append(DiffLine(mark: .gap, text: ""))
                out.append(contentsOf: run.suffix(context))
            }
            i = j
        }
        return out
    }

    public static func diffCounts(_ diff: [DiffLine]) -> (added: Int, removed: Int) {
        var added = 0
        var removed = 0
        for line in diff {
            if line.mark == .add { added += 1 }
            if line.mark == .del { removed += 1 }
        }
        return (added, removed)
    }

    // MARK: - Labels (web/src/lib/app/history.ts)

    public static func kindLabel(_ kind: String) -> String {
        switch kind {
        case "create": return "Created"
        case "update": return "Edited"
        case "restore": return "Restored"
        case "move": return "Moved"
        case "delete": return "Deleted"
        case "append": return "Captured"
        default: return kind
        }
    }

    public static func summary(kind: String, added: Int, removed: Int) -> String {
        if kind == "create" { return "First version" }
        if kind == "move" { return "Moved in the vault" }
        if added == 0 && removed == 0 { return "No line changes" }
        var bits: [String] = []
        if added > 0 { bits.append("+\(added)") }
        if removed > 0 { bits.append("−\(removed)") }
        return bits.joined(separator: " ") + " lines"
    }

    public static func deviceLabel(_ device: String, selfId: String, selfName: String) -> String {
        if device.isEmpty { return "Unknown device" }
        if device == selfId { return selfName }
        switch device {
        case "fs": return "Changed on disk"
        case "import": return "Imported"
        case "rename": return "Renamed links"
        case "reindex": return "Reindexed"
        default: return "Another device"
        }
    }

    private static let months = [
        "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec",
    ]

    /// A short date for history rows: "Today 09:41", "Yesterday 18:02", "Dec 2" (with the year when it
    /// is another year). Uses the device's local calendar day.
    public static func formatWhen(
        tsMs: Int64,
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) -> String {
        let date = Date(timeIntervalSince1970: Double(tsMs) / 1000)
        let now = Date(timeIntervalSince1970: Double(nowMs) / 1000)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone.current
        let hour = calendar.component(.hour, from: date)
        let minute = calendar.component(.minute, from: date)
        let hhmm = String(format: "%02d:%02d", hour, minute)
        let startDate = calendar.startOfDay(for: date)
        let startNow = calendar.startOfDay(for: now)
        let days = calendar.dateComponents([.day], from: startDate, to: startNow).day ?? 0
        if days == 0 { return "Today \(hhmm)" }
        if days == 1 { return "Yesterday \(hhmm)" }
        let month = calendar.component(.month, from: date)
        let day = calendar.component(.day, from: date)
        let base = "\(months[max(0, min(11, month - 1))]) \(day)"
        if calendar.component(.year, from: date) == calendar.component(.year, from: now) { return base }
        return "\(base), \(calendar.component(.year, from: date))"
    }
}
