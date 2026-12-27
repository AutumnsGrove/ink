import Foundation

/// The mirror agent's status.json: what the menu bar and the desktop reader show for sync state.
public struct AgentStatus: Decodable, Sendable, Equatable {
    public var state: String?
    public var message: String?
    public var uploading: Int?
    public var downloading: Int?
    public var conflicts: Int?
    public var last_sync_at: Int64?
    public var last_error: String?
    public var paused: Bool?
    public var folder: String?
    public var server: String?
    public var device_name: String?

    public init(
        state: String? = nil,
        message: String? = nil,
        uploading: Int? = nil,
        downloading: Int? = nil,
        conflicts: Int? = nil,
        last_sync_at: Int64? = nil,
        last_error: String? = nil,
        paused: Bool? = nil,
        folder: String? = nil,
        server: String? = nil,
        device_name: String? = nil
    ) {
        self.state = state
        self.message = message
        self.uploading = uploading
        self.downloading = downloading
        self.conflicts = conflicts
        self.last_sync_at = last_sync_at
        self.last_error = last_error
        self.paused = paused
        self.folder = folder
        self.server = server
        self.device_name = device_name
    }

    /// Where the agent keeps status.json (~/.config/ink-agent by default, or INK_AGENT_DIR).
    public static var defaultStatusURL: URL {
        let env = ProcessInfo.processInfo.environment
        let dir: URL
        if let override = env["INK_AGENT_DIR"], !override.isEmpty {
            dir = URL(fileURLWithPath: (override as NSString).expandingTildeInPath, isDirectory: true)
        } else {
            dir = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".config/ink-agent", isDirectory: true)
        }
        return dir.appendingPathComponent("status.json")
    }

    /// Loads status.json, or nil when the agent has not written one yet.
    public static func load(from url: URL) -> AgentStatus? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(AgentStatus.self, from: data)
    }

    /// The short state of the mirror for the header.
    public var summary: String {
        if paused == true { return "Paused" }
        let conflictCount = conflicts ?? 0
        let current = state ?? "starting"
        if conflictCount > 0 && current == "synced" {
            return "\(conflictCount) conflict\(conflictCount == 1 ? "" : "s")"
        }
        switch current {
        case "synced":
            return "Synced"
        case "uploading":
            return "Uploading \(uploading ?? 0)"
        case "downloading":
            return "Downloading \(downloading ?? 0)"
        case "paused":
            return "Paused"
        case "error":
            return "Retrying"
        default:
            return "Syncing"
        }
    }

    /// True when the summary is a problem worth the amber/red dot (conflicts or a sync error).
    public var isWarning: Bool {
        (conflicts ?? 0) > 0 || state == "error"
    }
}
