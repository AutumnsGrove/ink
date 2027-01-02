import Darwin
import Foundation

/// Errors writing to the vault.
public enum WriterError: Error, LocalizedError, Equatable {
    case exists(String)
    case invalidPath(String)
    case io(String)

    public var errorDescription: String? {
        switch self {
        case .exists(let path):
            return "A note already exists at \(path)."
        case .invalidPath(let path):
            return "Not a valid vault path: \(path)"
        case .io(let detail):
            return "Could not write the note: \(detail)"
        }
    }
}

/// Writes notes to the local mirror folder the way the server writes its vault (invariant 4, D112, D109):
/// a temp file beside the destination, fsynced, renamed into place, then the folder fsynced. A reader sees
/// the old bytes or the new bytes, never half of either, and a failure leaves no temp file behind. The Go
/// agent picks the new files up and uploads them as ordinary sync ops.
public struct VaultWriter: Sendable {
    public let root: URL

    private static let tempPrefix = ".ink-tmp-"
    private static let maxPathBytes = 512

    public init(root: URL) {
        self.root = root
    }

    /// Writes `content` to a vault-relative path atomically, creating folders as needed.
    public func writeAtomic(path: String, content: String) throws {
        try validate(path)
        let fileManager = FileManager.default
        let destURL = root.appendingPathComponent(path)
        let parentURL = destURL.deletingLastPathComponent()
        if !fileManager.fileExists(atPath: parentURL.path) {
            try fileManager.createDirectory(
                at: parentURL,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o750]
            )
        }
        let token = UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(16)
        let tempURL = parentURL.appendingPathComponent(Self.tempPrefix + token)
        let bytes = Array(content.utf8)
        let fd = open(tempURL.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard fd >= 0 else {
            throw WriterError.io("could not create the temp file beside \(path)")
        }
        var failed = false
        var written = 0
        while written < bytes.count {
            let n = bytes[written...].withUnsafeBytes { buffer in
                write(fd, buffer.baseAddress, buffer.count)
            }
            if n < 0 {
                if errno == EINTR { continue }
                failed = true
                break
            }
            written += n
        }
        if !failed && fchmod(fd, 0o644) != 0 {
            failed = true
        }
        if !failed && fsync(fd) != 0 {
            failed = true
        }
        if close(fd) != 0 {
            failed = true
        }
        if failed {
            _ = unlink(tempURL.path)
            throw WriterError.io("could not write \(path)")
        }
        if rename(tempURL.path, destURL.path) != 0 {
            _ = unlink(tempURL.path)
            throw WriterError.io("could not rename the temp file into \(path)")
        }
        let dirFD = open(parentURL.path, O_RDONLY)
        if dirFD >= 0 {
            _ = fsync(dirFD)
            _ = close(dirFD)
        }
    }

    /// Moves a note to another vault path (rename and slip box, D137): creates the destination folder,
    /// refuses to overwrite an existing note (the same file under a case-only rename is allowed), and
    /// fsyncs both folders so the move is durable.
    public func move(from: String, to: String) throws {
        try validate(from)
        try validate(to)
        if from == to { return }
        let source = root.appendingPathComponent(from)
        guard FileManager.default.fileExists(atPath: source.path) else {
            throw WriterError.io("the note is not there to move: \(from)")
        }
        let caseOnly = from.precomposedStringWithCanonicalMapping.lowercased()
            == to.precomposedStringWithCanonicalMapping.lowercased()
        try VaultWriter.moveFile(
            from: source,
            to: root.appendingPathComponent(to),
            fromLabel: from,
            toLabel: to,
            caseOnly: caseOnly
        )
    }

    /// The POSIX move both the vault and the app trash use: parent folders, no-clobber (`RENAME_EXCL`),
    /// a plain rename for a case-only path change on a case-insensitive volume, and both folders fsynced.
    static func moveFile(
        from source: URL,
        to destination: URL,
        fromLabel: String,
        toLabel: String,
        caseOnly: Bool = false
    ) throws {
        let fileManager = FileManager.default
        let parent = destination.deletingLastPathComponent()
        if !fileManager.fileExists(atPath: parent.path) {
            try fileManager.createDirectory(
                at: parent,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o750]
            )
        }
        if !caseOnly && fileManager.fileExists(atPath: destination.path) {
            throw WriterError.exists(toLabel)
        }
        if caseOnly {
            if rename(source.path, destination.path) != 0 {
                throw WriterError.io("could not move \(fromLabel) to \(toLabel)")
            }
        } else if renameatx_np(AT_FDCWD, source.path, AT_FDCWD, destination.path, UInt32(RENAME_EXCL)) != 0 {
            if errno == EEXIST { throw WriterError.exists(toLabel) }
            throw WriterError.io("could not move \(fromLabel) to \(toLabel)")
        }
        fsyncDirectory(source.deletingLastPathComponent())
        if parent.path != source.deletingLastPathComponent().path {
            fsyncDirectory(parent)
        }
    }

    private static func fsyncDirectory(_ url: URL) {
        let fd = open(url.path, O_RDONLY)
        if fd >= 0 {
            _ = fsync(fd)
            _ = close(fd)
        }
    }

    /// Appends a capture block to a note, creating it (and its folders) when it does not exist yet.
    /// Returns the full new content.
    @discardableResult
    public func append(path: String, entry: String) throws -> String {
        try validate(path)
        let existing: String?
        let destURL = root.appendingPathComponent(path)
        if FileManager.default.fileExists(atPath: destURL.path) {
            existing = try VaultReader(root: root).readNote(path: path)
        } else {
            existing = nil
        }
        let block = Capture.appendBlock(existing: existing, entry: entry)
        let updated = (existing ?? "") + block
        try writeAtomic(path: path, content: updated)
        return updated
    }

    /// Creates a brand-new note; refuses to overwrite one that already exists.
    public func create(path: String, content: String) throws {
        try validate(path)
        let destURL = root.appendingPathComponent(path)
        if FileManager.default.fileExists(atPath: destURL.path) {
            throw WriterError.exists(path)
        }
        try writeAtomic(path: path, content: content)
    }

    /// The server's vault path rules for a note (D62): relative, NFC, no traversal, `.md`, within the limit.
    private func validate(_ path: String) throws {
        let invalid = WriterError.invalidPath(path)
        guard !path.isEmpty, path.utf8.count <= Self.maxPathBytes else { throw invalid }
        // Swift's String `==` compares canonically, so compare scalar sequences to reject a decomposed path.
        let normalized = path.precomposedStringWithCanonicalMapping
        guard path.unicodeScalars.elementsEqual(normalized.unicodeScalars) else { throw invalid }
        guard !path.unicodeScalars.contains(where: { $0.value == 0 }) else { throw invalid }
        guard !path.contains("\\") else { throw invalid }
        guard !path.hasPrefix("/"), !path.hasSuffix("/"), !path.contains("//") else { throw invalid }
        let segments = path.split(separator: "/", omittingEmptySubsequences: false)
        guard !segments.contains(where: { $0 == "." || $0 == ".." }) else { throw invalid }
        guard path.hasSuffix(".md"), path != ".md", !path.hasSuffix("/.md") else { throw invalid }
    }
}
