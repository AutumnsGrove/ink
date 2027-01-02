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

/// The desktop's own identity as History labels it (D137): the agent's device id and name, read from the
/// agent directory (`INK_AGENT_DIR`, else `~/.config/ink-agent`). Only History opens this.
public struct AgentIdentity: Equatable, Sendable {
    public let id: String
    public let name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

/// Where the Go agent keeps its files, and the little the desktop reads from them.
public enum AgentDirectory {
    public static var defaultURL: URL {
        let env = ProcessInfo.processInfo.environment
        if let override = env["INK_AGENT_DIR"], !override.isEmpty {
            return URL(fileURLWithPath: (override as NSString).expandingTildeInPath, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/ink-agent", isDirectory: true)
    }

    private struct StatusFile: Decodable {
        let server: String?
        let device_name: String?
    }

    private struct ConfigFile: Decodable {
        let server: String?
        let device_name: String?
    }

    private struct StateFile: Decodable {
        let device_id: String?
        let device_name: String?
    }

    private static func load<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    /// The server the agent mirrors with: status.json's `server`, else config.json's `server`.
    public static func serverURL(in dir: URL = defaultURL) -> String? {
        if let status = load(StatusFile.self, from: dir.appendingPathComponent("status.json")),
           let server = status.server, !server.isEmpty {
            return server
        }
        if let config = load(ConfigFile.self, from: dir.appendingPathComponent("config.json")),
           let server = config.server, !server.isEmpty {
            return server
        }
        return nil
    }

    /// The agent's own device id and name for History's device labels.
    public static func identity(in dir: URL = defaultURL) -> AgentIdentity? {
        let status = load(StatusFile.self, from: dir.appendingPathComponent("status.json"))
        let config = load(ConfigFile.self, from: dir.appendingPathComponent("config.json"))
        let state = load(StateFile.self, from: dir.appendingPathComponent("state.json"))
        let id = state?.device_id ?? ""
        let name = state?.device_name ?? status?.device_name ?? config?.device_name ?? ""
        if id.isEmpty && name.isEmpty { return nil }
        return AgentIdentity(id: id, name: name.isEmpty ? "this Mac" : name)
    }
}
