import Foundation

/// One markdown note in the mirrored vault.
public struct NoteSummary: Identifiable, Hashable, Sendable {
    public let path: String
    public let title: String
    public let folder: String
    public let modifiedAt: Date
    public let tags: [String]
    public let aliases: [String]
    public let links: [NoteLink]

    public var id: String { path }

    public init(
        path: String,
        title: String,
        folder: String,
        modifiedAt: Date,
        tags: [String] = [],
        aliases: [String] = [],
        links: [NoteLink] = []
    ) {
        self.path = path
        self.title = title
        self.folder = folder
        self.modifiedAt = modifiedAt
        self.tags = tags
        self.aliases = aliases
        self.links = links
    }
}

/// Errors reading a note from the vault.
public enum VaultError: Error, LocalizedError, Equatable {
    case invalidPath(String)
    case notFound(String)
    case notUTF8(String)

    public var errorDescription: String? {
        switch self {
        case .invalidPath(let path):
            return "Not a valid vault path: \(path)"
        case .notFound(let path):
            return "Note not found: \(path)"
        case .notUTF8(let path):
            return "Note is not valid UTF-8: \(path)"
        }
    }
}

/// Reads notes from the local mirror folder (~/InkVault by default, or INK_VAULT).
public struct VaultReader: Sendable {
    public let root: URL

    public init(root: URL) {
        self.root = root
    }

    public static var defaultRoot: URL {
        let env = ProcessInfo.processInfo.environment
        if let override = env["INK_VAULT"], !override.isEmpty {
            return URL(fileURLWithPath: (override as NSString).expandingTildeInPath, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("InkVault", isDirectory: true)
    }

    /// Lists live markdown notes under the vault root, skipping hidden paths and `_ink/` (the app's own
    /// settings folder, hidden from the note list everywhere else). Sorted by vault path.
    public func listNotes() throws -> [NoteSummary] {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: root.path) else { return [] }
        let keys: [URLResourceKey] = [.isDirectoryKey, .isRegularFileKey, .contentModificationDateKey]
        guard let enumerator = fileManager.enumerator(
            at: root,
            includingPropertiesForKeys: keys,
            options: []
        ) else {
            return []
        }
        var notes: [NoteSummary] = []
        for case let url as URL in enumerator {
            let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            let relative = relativePath(of: url)
            let components = relative.split(separator: "/")
            let hidden = components.contains { $0.hasPrefix(".") } || components.first == "_ink"
            if hidden {
                if isDirectory { enumerator.skipDescendants() }
                continue
            }
            if isDirectory { continue }
            guard url.pathExtension.lowercased() == "md" else { continue }
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey])
            guard values?.isRegularFile == true else { continue }
            var tags: [String] = []
            var aliases: [String] = []
            var links: [NoteLink] = []
            if let data = try? Data(contentsOf: url), let text = String(data: data, encoding: .utf8) {
                tags = TagParser.tags(in: text)
                let parsed = VaultLinks.parse(text)
                aliases = parsed.aliases
                links = parsed.links
            }
            notes.append(NoteSummary(
                path: relative,
                title: VaultReader.title(for: relative),
                folder: VaultReader.folder(for: relative),
                modifiedAt: values?.contentModificationDate ?? .distantPast,
                tags: tags,
                aliases: aliases,
                links: links
            ))
        }
        return notes.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    /// Reads one note's exact text from the vault.
    public func readNote(path: String) throws -> String {
        try validate(path)
        let url = root.appendingPathComponent(path)
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw VaultError.notFound(path)
        }
        guard let text = String(data: data, encoding: .utf8) else {
            throw VaultError.notUTF8(path)
        }
        return text
    }

    /// The note's title: its filename without the .md suffix.
    public static func title(for path: String) -> String {
        let name = path.split(separator: "/").last.map(String.init) ?? path
        if name.lowercased().hasSuffix(".md") {
            return String(name.dropLast(3))
        }
        return name
    }

    /// The note's folder for display, with root-level notes labelled "(top level)" like the app.
    public static func folder(for path: String) -> String {
        let parts = path.split(separator: "/")
        guard parts.count > 1 else { return "(top level)" }
        return parts.dropLast().joined(separator: "/")
    }

    /// Filters notes by title or path, case- and diacritic-insensitively.
    public static func filter(_ notes: [NoteSummary], query: String) -> [NoteSummary] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return notes }
        return notes.filter {
            $0.title.range(of: trimmed, options: [.caseInsensitive, .diacriticInsensitive]) != nil
                || $0.path.range(of: trimmed, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
    }

    private func validate(_ path: String) throws {
        guard !path.hasPrefix("/"), !path.contains("\\") else {
            throw VaultError.invalidPath(path)
        }
        let parts = path.split(separator: "/")
        guard !parts.isEmpty, !parts.contains(".."), !parts.contains(".") else {
            throw VaultError.invalidPath(path)
        }
    }

    private func relativePath(of url: URL) -> String {
        let rootPath = root.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        if path.hasPrefix(prefix) {
            return String(path.dropFirst(prefix.count))
        }
        return url.lastPathComponent
    }
}
