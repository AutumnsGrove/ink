import Foundation

/// One note-open entry in device-local Recents history (D105).
public struct NoteRecent: Codable, Equatable, Sendable {
    public let path: String
    public let at: Int64

    public init(path: String, at: Int64) {
        self.path = path
        self.at = at
    }
}

/// Recents rules from the web's `web/src/lib/app/recents.ts` (D105).
public enum NoteRecents {
    public static let kept = 200
    public static let page = 15

    /// Moves a path to the front with a fresh time, no repeats, keeping at most `limit`.
    public static func push(_ list: [NoteRecent], path: String, at: Int64, limit: Int = kept) -> [NoteRecent] {
        let rest = list.filter { $0.path != path }
        return Array(([NoteRecent(path: path, at: at)] + rest).prefix(limit))
    }

    /// Keeps a renamed or moved note's place in history under its new path (web parity, D94).
    public static func rename(_ list: [NoteRecent], from: String, to: String) -> [NoteRecent] {
        guard from != to else { return list }
        var seen = Set<String>()
        var out: [NoteRecent] = []
        for item in list {
            let path = item.path == from ? to : item.path
            if seen.insert(path).inserted {
                out.append(NoteRecent(path: path, at: item.at))
            }
        }
        return Array(out.prefix(kept))
    }

    /// Recents that still name a live note (tombstoned, renamed-away and `_ink/` paths drop out).
    public static func live(_ list: [NoteRecent], notes: [NoteSummary]) -> [NoteRecent] {
        let livePaths = Set(notes.map(\.path).filter { !$0.hasPrefix("_ink/") })
        return list.filter { livePaths.contains($0.path) }
    }

    /// The page of recents to show and how many rows remain after it.
    public static func page<T>(_ list: [T], shown: Int) -> (rows: [T], more: Int) {
        let rows = Array(list.prefix(max(0, shown)))
        return (rows, max(0, list.count - rows.count))
    }

    /// A quiet relative age: just now, 5m ago, 3h ago, yesterday, 4d ago, then "Jan 4".
    public static func age(at: Int64, now: Int64) -> String {
        let seconds = max(0, (now - at) / 1000)
        if seconds < 60 { return "just now" }
        let minutes = seconds / 60
        if minutes < 60 { return "\(minutes)m ago" }
        let hours = minutes / 60
        if hours < 24 { return "\(hours)h ago" }
        let days = hours / 24
        if days == 1 { return "yesterday" }
        if days < 7 { return "\(days)d ago" }
        let date = Date(timeIntervalSince1970: Double(at) / 1000)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "MMM d"
        return formatter.string(from: date)
    }

    public static func encode(_ list: [NoteRecent]) -> Data? {
        try? JSONEncoder().encode(list)
    }

    public static func decode(_ data: Data?) -> [NoteRecent] {
        guard let data else { return [] }
        guard let parsed = try? JSONDecoder().decode([NoteRecent].self, from: data) else { return [] }
        return Array(parsed.filter { !$0.path.isEmpty }.prefix(kept))
    }
}
