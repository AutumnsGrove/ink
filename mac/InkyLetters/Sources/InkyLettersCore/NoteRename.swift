import Foundation

/// What a rename asks for: the new vault path and title, or a sentence to show beside the field.
public enum RenameTarget: Equatable, Sendable {
    case ok(path: String, title: String)
    case failed(String)
}

/// The note menu's rename rules (D70, D72, D137): the title is the filename, so renaming moves the note in
/// its folder and rewrites the links that resolved to it, mirroring the web's `renameTarget` and the
/// server's move plan (`planLinkRewrites` in `internal/sync/engine.go`).
public enum NoteRename {
    /// The server's note size cap: a rewrite that would exceed it is skipped rather than refusing the
    /// rename (D72).
    public static let maxNoteBytes = 1 << 20

    public struct Rewrite: Equatable, Sendable {
        public let path: String
        public let content: String

        public init(path: String, content: String) {
            self.path = path
            self.content = content
        }
    }

    public struct Plan: Equatable, Sendable {
        /// Other notes whose bytes change, sorted by path.
        public let others: [Rewrite]
        /// The moved note's own rewritten content when its self-links changed.
        public let selfContent: String?

        public init(others: [Rewrite], selfContent: String?) {
            self.others = others
            self.selfContent = selfContent
        }
    }

    /// Mirrors the web's `renameTarget` (`web/src/lib/app/paths.ts`): NFC, trimmed, a typed `.md`
    /// dropped, then refuse empty, dot names, slashes, control characters and paths over 512 bytes.
    public static func target(path: String, rawTitle: String) -> RenameTarget {
        var title = rawTitle.precomposedStringWithCanonicalMapping
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if title.lowercased().hasSuffix(".md") {
            title = String(title.dropLast(3)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if title.isEmpty { return .failed("A note needs a title.") }
        if title == "." || title == ".." { return .failed("That is not a note title.") }
        if title.contains("/") || title.contains("\\") {
            return .failed("A title cannot contain / or \\.")
        }
        if title.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) {
            return .failed("A title cannot contain control characters.")
        }
        let folder = folderOf(path)
        let next = folder.isEmpty ? "\(title).md" : "\(folder)/\(title).md"
        if next.utf8.count > 512 { return .failed("That title is too long.") }
        return .ok(path: next, title: title)
    }

    /// The second half of a rename: which other notes have links that resolved to `oldPath` and what their
    /// rewritten bytes are, plus the moved note's own self-link rewrite. Mirrors the server's
    /// `planLinkRewrites` (D89–D91): the replacement is only written when it resolves back to the moved
    /// note after the move, never to another note.
    public static func planRewrites(
        notes: [NoteSummary],
        oldPath: String,
        newPath: String,
        read: (String) -> String?
    ) -> Plan {
        var preFiles: [LinkTargetFile] = notes.map {
            LinkTargetFile(path: $0.path, kind: .note, aliases: $0.aliases)
        }
        if !preFiles.contains(where: { $0.path == oldPath }) {
            preFiles.append(LinkTargetFile(path: oldPath, kind: .note))
        }
        var postFiles: [LinkTargetFile] = []
        for target in preFiles {
            if target.path == oldPath {
                postFiles.append(LinkTargetFile(path: newPath, kind: .note, aliases: target.aliases))
            } else if target.path == newPath {
                continue
            } else {
                postFiles.append(target)
            }
        }
        let pre = LinkResolver(files: preFiles)
        let post = LinkResolver(files: postFiles)

        let sorted = notes.sorted {
            $0.path.utf8.lexicographicallyPrecedes($1.path.utf8)
        }
        var others: [Rewrite] = []
        for note in sorted where note.path != oldPath && note.path != newPath {
            guard let content = read(note.path) else { continue }
            if !touches(content, srcPath: note.path, target: oldPath, resolver: pre) { continue }
            let next = LinkRewrite.rewriteMovedLinks(
                content,
                srcPath: note.path,
                oldPath: oldPath,
                newPath: newPath,
                pre: pre,
                post: post
            )
            if next == content || next.utf8.count > maxNoteBytes { continue }
            others.append(Rewrite(path: note.path, content: next))
        }

        var selfContent: String?
        if let content = read(oldPath),
           touches(content, srcPath: oldPath, target: oldPath, resolver: pre) {
            let next = LinkRewrite.rewriteMovedLinksFrom(
                content,
                preSrcPath: oldPath,
                postSrcPath: newPath,
                oldPath: oldPath,
                newPath: newPath,
                pre: pre,
                post: post
            )
            if next != content, next.utf8.count <= maxNoteBytes {
                selfContent = next
            }
        }
        return Plan(others: others, selfContent: selfContent)
    }

    /// Applies a planned rename to the vault: moves the file first, then writes the moved note's own
    /// rewrite and the other notes' rewrites. On any failure it puts back what it changed (the rewritten
    /// notes and the moved file) and rethrows, so links never point at a path that does not exist and a
    /// failed rename leaves the vault as it was.
    public static func apply(_ plan: Plan, oldPath: String, newPath: String, writer: VaultWriter) throws {
        let reader = VaultReader(root: writer.root)
        let originalSelf = try? reader.readNote(path: oldPath)
        var originals: [String: String] = [:]
        for rewrite in plan.others {
            if let content = try? reader.readNote(path: rewrite.path) {
                originals[rewrite.path] = content
            }
        }
        var moved = false
        var wroteSelf = false
        var applied: [Rewrite] = []
        do {
            try writer.move(from: oldPath, to: newPath)
            moved = true
            if let selfContent = plan.selfContent {
                try writer.writeAtomic(path: newPath, content: selfContent)
                wroteSelf = true
            }
            for rewrite in plan.others {
                try writer.writeAtomic(path: rewrite.path, content: rewrite.content)
                applied.append(rewrite)
            }
        } catch {
            for rewrite in applied.reversed() {
                if let original = originals[rewrite.path] {
                    try? writer.writeAtomic(path: rewrite.path, content: original)
                }
            }
            if wroteSelf, let originalSelf {
                try? writer.writeAtomic(path: newPath, content: originalSelf)
            }
            if moved {
                try? writer.move(from: newPath, to: oldPath)
            }
            throw error
        }
    }

    /// True when the note carries a wikilink, embed or internal markdown link that resolves to `target`.
    private static func touches(
        _ content: String,
        srcPath: String,
        target: String,
        resolver: LinkResolver
    ) -> Bool {
        for link in VaultLinks.parse(content).links {
            guard link.kind == .wikilink || link.kind == .embed || link.kind == .mdlink else { continue }
            if resolver.resolve(sourcePath: srcPath, raw: link.raw) == target { return true }
        }
        return false
    }

    /// The note's folder: the path without its last segment, "" for a root note.
    public static func folderOf(_ path: String) -> String {
        if let slash = path.lastIndex(of: "/") { return String(path[..<slash]) }
        return ""
    }
}
