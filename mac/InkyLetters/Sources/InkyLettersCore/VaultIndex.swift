import Foundation

/// The note list, kept between scans and between launches. A scan stats every note and parses only the
/// ones whose stamp changed. Safe to call from any thread; scans run one at a time.
public final class VaultIndex: @unchecked Sendable {
    public let root: URL
    private let cacheURL: URL?
    /// The vault and the app build a cache belongs to, so new parser rules never meet old results.
    private let cacheKey: String
    private let lock = NSLock()
    /// The last scan in display order. Guarded by `lock`.
    private var entries: [CachedNote] = []
    private var loaded = false

    public init(root: URL, cacheURL: URL? = nil, build: String = "") {
        self.cacheKey = root.standardizedFileURL.path + "\n" + build
        self.root = root
        self.cacheURL = cacheURL
    }

    /// `~/Library/Caches/place.grove.inky-letters/`, one file per vault path.
    public static func defaultCacheURL(for root: URL) -> URL? {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            return nil
        }
        // FNV-1a: stable across launches, unlike `hashValue`.
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in root.standardizedFileURL.path.utf8 {
            hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3
        }
        return caches
            .appendingPathComponent("place.grove.inky-letters", isDirectory: true)
            .appendingPathComponent("notes-\(String(hash, radix: 16)).bin")
    }

    /// Changes with every rebuild of the running executable.
    public static var currentBuild: String {
        guard let path = Bundle.main.executablePath,
              let date = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
        else { return "" }
        return String(date.timeIntervalSince1970)
    }

    /// The list as of the last scan, without looking at the vault. Empty before the first ever scan.
    public func snapshot() -> [NoteSummary] {
        lock.lock()
        defer { lock.unlock() }
        loadOnce()
        return entries.map(\.note)
    }

    /// The list as the vault is now, sorted by vault path.
    public func scan() -> [NoteSummary] {
        lock.lock()
        defer { lock.unlock() }
        loadOnce()
        let found = VaultWalk.markdownFiles(under: root)
        let known = Dictionary(entries.map { ($0.note.path, $0) }, uniquingKeysWith: { first, _ in first })
        var fresh: [CachedNote] = []
        fresh.reserveCapacity(found.count)
        var stale: [VaultWalk.File] = []
        for file in found {
            if let hit = known[file.path], hit.stamp == file.stamp {
                fresh.append(hit)
            } else {
                stale.append(file)
            }
        }
        if stale.isEmpty && fresh.count == entries.count { return entries.map(\.note) }

        let root = self.root
        fresh += Parallel.map(stale) { VaultIndex.parse($0, under: root) }
        entries = fresh.sorted { $0.note.path.localizedStandardCompare($1.note.path) == .orderedAscending }
        save()
        return entries.map(\.note)
    }

    private func loadOnce() {
        guard !loaded else { return }
        loaded = true
        guard let cacheURL, let data = try? Data(contentsOf: cacheURL) else { return }
        entries = NoteCache.decode(data, key: cacheKey) ?? []
    }

    /// Best effort: a cache that cannot be written only costs the next launch a full parse.
    private func save() {
        guard let cacheURL else { return }
        let data = NoteCache.encode(entries, key: cacheKey)
        let folder = cacheURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard (try? data.write(to: cacheURL, options: .atomic)) != nil else { return }
        // It names notes, tags and link targets, so it is for this user only.
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: cacheURL.path)
    }

    private static func parse(_ file: VaultWalk.File, under root: URL) -> CachedNote {
        var tags: [String] = []
        var parsed = LinkParse(links: [], aliases: [])
        var stamp = file.stamp
        if let data = try? Data(contentsOf: root.appendingPathComponent(file.path)),
           let text = String(data: data, encoding: .utf8) {
            tags = TagParser.tags(in: text)
            parsed = VaultLinks.parse(text)
        } else {
            // Unreadable right now: list it, and never match this stamp so the next scan retries.
            stamp = FileStamp(seconds: stamp.seconds, nanoseconds: stamp.nanoseconds, size: -1, inode: stamp.inode)
        }
        return CachedNote(stamp: stamp, note: NoteSummary(
            path: file.path,
            title: VaultReader.title(for: file.path),
            folder: VaultReader.folder(for: file.path),
            modifiedAt: stamp.modifiedAt,
            tags: tags,
            aliases: parsed.aliases,
            links: parsed.links
        ))
    }
}
