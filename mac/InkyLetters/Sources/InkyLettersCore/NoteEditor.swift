import Foundation

/// The note editor's save rules (D125): what to do with the draft when the bytes on disk may have moved
/// under it (the Go agent pulling a remote update, or another tool writing the file).
public enum NoteEditor {
    public enum Decision: Equatable, Sendable {
        /// Disk still matches the base: write the draft atomically.
        case save(String)
        /// The draft is clean: adopt the disk bytes (nil means the file is missing).
        case clean(String?)
        /// Both sides moved: never overwrite; keep both (nil means the file is missing).
        case conflict(String?)
    }

    /// Decides a debounced save. `base` is what the editor loaded or last wrote, `draft` what the person
    /// is typing, and `disk` the bytes on disk now (nil when the file is missing). A draft that matches
    /// the base is never written, so a stale poll cannot touch a file for nothing.
    public static func decide(base: String, draft: String, disk: String?) -> Decision {
        if draft == base { return .clean(disk) }
        if let disk, disk == base { return .save(draft) }
        if disk == nil && base.isEmpty { return .save(draft) }
        return .conflict(disk)
    }

    /// The sibling path for a conflict copy, matching the Go agent's `conflictCopyPath` (files.go):
    /// `Note (conflict YYYY-MM-DD HHMMSS).md` in the same folder, a counter on collisions, the stem trimmed
    /// by runes to stay within the 512 byte vault path limit.
    public static func conflictCopyPath(_ original: String, stamp: String, attempt: Int = 0) -> String {
        let dir: String
        let base: String
        if let idx = original.lastIndex(of: "/") {
            dir = String(original[..<original.index(after: idx)])
            base = String(original[original.index(after: idx)...])
        } else {
            dir = ""
            base = original
        }
        var stem = base.hasSuffix(".md") ? String(base.dropLast(3)) : base
        var suffix = " (conflict " + stamp
        if attempt > 0 {
            suffix += " \(attempt)"
        }
        suffix += ").md"
        let budget = max(1, 512 - dir.utf8.count - suffix.utf8.count)
        if stem.utf8.count > budget {
            var runes = Array(stem)
            while runes.count > 0 && String(runes).utf8.count > budget {
                runes.removeLast()
            }
            stem = String(runes)
        }
        return dir + stem + suffix
    }
}
