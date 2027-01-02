import Darwin
import Foundation

/// The desktop app's own trash (D137): Delete moves a note's file out of the mirror folder into a folder
/// of the app's own outside the vault, so Undo can put the same bytes back at the same path and the copy
/// survives a quit. The vault path keeps its relative shape under the trash root; a second copy of the
/// same path gets a counter (`Name 2.md`). The agent only sees the file leave the vault and syncs the
/// delete; the server keeps its own tombstone.
public struct AppTrash: Sendable {
    public let vault: URL
    public let trash: URL

    public init(vault: URL, trash: URL = AppTrash.defaultTrashURL) {
        self.vault = vault
        self.trash = trash
    }

    /// `~/Library/Application Support/place.grove.inky-letters/Trash`, or `INK_TRASH_DIR` when set.
    public static var defaultTrashURL: URL {
        let env = ProcessInfo.processInfo.environment
        if let override = env["INK_TRASH_DIR"], !override.isEmpty {
            return URL(fileURLWithPath: (override as NSString).expandingTildeInPath, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/place.grove.inky-letters/Trash", isDirectory: true)
    }

    /// Moves a vault note into the trash and returns the trash-relative path of the copy, for `restore`.
    public func move(path: String) throws -> String {
        guard !path.isEmpty, path.hasSuffix(".md"), !path.hasPrefix("/"), !path.contains("\\"),
              path.utf8.count <= 512 else {
            throw WriterError.invalidPath(path)
        }
        let segments = path.split(separator: "/", omittingEmptySubsequences: false)
        guard !segments.contains(where: { $0 == "." || $0 == ".." || $0.isEmpty }) else {
            throw WriterError.invalidPath(path)
        }
        let source = vault.appendingPathComponent(path)
        guard FileManager.default.fileExists(atPath: source.path) else {
            throw WriterError.io("the note is not there to delete: \(path)")
        }
        var candidate = path
        var attempt = 2
        while FileManager.default.fileExists(atPath: trash.appendingPathComponent(candidate).path) {
            candidate = AppTrash.numbered(path, attempt: attempt)
            attempt += 1
            if attempt > 10_000 { throw WriterError.io("could not find a free trash name for \(path)") }
        }
        try VaultWriter.moveFile(
            from: source,
            to: trash.appendingPathComponent(candidate),
            fromLabel: path,
            toLabel: candidate
        )
        return candidate
    }

    /// Puts a trashed copy back at its vault path; refuses when a note already takes that path.
    public func restore(path: String, trashed: String) throws {
        let source = trash.appendingPathComponent(trashed)
        guard FileManager.default.fileExists(atPath: source.path) else {
            throw WriterError.io("the trashed copy is gone: \(trashed)")
        }
        try VaultWriter.moveFile(
            from: source,
            to: vault.appendingPathComponent(path),
            fromLabel: trashed,
            toLabel: path
        )
    }

    /// True when the trash still holds a copy at this trash-relative path.
    public func hasCopy(_ trashed: String) -> Bool {
        FileManager.default.fileExists(atPath: trash.appendingPathComponent(trashed).path)
    }

    /// `Notes/On small tools.md` + 2 → `Notes/On small tools 2.md`.
    static func numbered(_ path: String, attempt: Int) -> String {
        let suffix = " \(attempt).md"
        if path.hasSuffix(".md") {
            return String(path.dropLast(3)) + suffix
        }
        return path + suffix
    }
}
