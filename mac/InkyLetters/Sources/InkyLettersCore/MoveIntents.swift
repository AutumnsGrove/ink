import Foundation

/// One local move handed to the Go agent (D137): the desktop writes it in `moves/` inside the agent
/// directory before moving the file, so the agent can turn the rename into one server `note.move` instead
/// of delete + create. The agent only acts once `from` is gone and `to` is present on disk.
public struct MoveIntent: Codable, Equatable, Sendable {
    public let from: String
    public let to: String
    public let at: Int64

    public init(from: String, to: String, at: Int64) {
        self.from = from
        self.to = to
        self.at = at
    }
}

/// The desktop half of the move-intent contract (D137): one JSON file per move under
/// `<agent dir>/moves/`, named `<epochMillis>-<rand>.json`, written atomically and removed if the local
/// move fails.
public enum MoveIntents {
    public static let folderName = "moves"

    public static func movesDirectory(agentDir: URL = AgentDirectory.defaultURL) -> URL {
        agentDir.appendingPathComponent(folderName, isDirectory: true)
    }

    /// Writes one intent and returns its file URL.
    @discardableResult
    public static func write(
        from: String,
        to: String,
        agentDir: URL = AgentDirectory.defaultURL,
        at: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) throws -> URL {
        let dir = movesDirectory(agentDir: agentDir)
        try FileManager.default.createDirectory(
            at: dir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        var token = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        token = String(token.prefix(8))
        let url = dir.appendingPathComponent("\(at)-\(token).json")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(MoveIntent(from: from, to: to, at: at))
        try data.write(to: url, options: .atomic)
        return url
    }

    /// Removes an intent (when the local move failed, or after the agent consumed it).
    public static func remove(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }
}
