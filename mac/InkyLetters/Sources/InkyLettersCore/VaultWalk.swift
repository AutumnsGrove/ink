import Darwin
import Foundation

/// Finds the vault's markdown files with `fts`, which returns each file's stat with the directory walk.
enum VaultWalk {
    struct File: Sendable {
        let path: String
        let stamp: FileStamp
    }

    /// Regular `.md` files, skipping dot names and the root `_ink/` folder. Symlinks are not followed
    /// below the root.
    static func markdownFiles(under root: URL) -> [File] {
        guard let start = strdup(root.standardizedFileURL.path) else { return [] }
        defer { free(start) }
        var argv: [UnsafeMutablePointer<CChar>?] = [start, nil]
        guard let tree = fts_open(&argv, FTS_PHYSICAL | FTS_COMFOLLOW | FTS_NOCHDIR, nil) else { return [] }
        defer { fts_close(tree) }

        var files: [File] = []
        var prefix = 0
        while let entry = fts_read(tree) {
            let level = entry.pointee.fts_level
            let info = Int32(entry.pointee.fts_info)
            if level == 0 {
                prefix = Int(entry.pointee.fts_pathlen) + 1
                continue
            }
            let full = String(cString: entry.pointee.fts_path)
            let path = String(decoding: full.utf8.dropFirst(prefix), as: UTF8.self)
            let name = path.split(separator: "/").last ?? ""
            if name.hasPrefix(".") || (level == 1 && name == "_ink") {
                if info == FTS_D { fts_set(tree, entry, FTS_SKIP) }
                continue
            }
            guard info == FTS_F, path.lowercased().hasSuffix(".md"), let stat = entry.pointee.fts_statp else {
                continue
            }
            files.append(File(path: path, stamp: FileStamp(
                seconds: Int64(stat.pointee.st_mtimespec.tv_sec),
                nanoseconds: Int64(stat.pointee.st_mtimespec.tv_nsec),
                size: Int64(stat.pointee.st_size),
                inode: UInt64(stat.pointee.st_ino)
            )))
        }
        return files
    }
}
