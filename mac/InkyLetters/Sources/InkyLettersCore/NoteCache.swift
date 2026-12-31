import Foundation

/// What identifies one version of a file without reading it.
struct FileStamp: Equatable, Sendable {
    let seconds: Int64
    let nanoseconds: Int64
    let size: Int64
    /// Atomic writes land as a new file, so this catches a same-size rewrite inside one clock tick.
    let inode: UInt64

    var modifiedAt: Date {
        Date(timeIntervalSinceReferenceDate: Double(seconds - 978_307_200) + Double(nanoseconds) / 1e9)
    }
}

/// One parsed note and the file version it was parsed from.
struct CachedNote: Sendable {
    let stamp: FileStamp
    let note: NoteSummary
}

/// The on-disk form of the last scan. Derived data only: anything unreadable is dropped and rebuilt from
/// the markdown, so decoding never trusts a length or a count.
enum NoteCache {
    /// Change the last byte whenever the layout changes. Parser changes are covered by the build in the key.
    private static let magic = Array("INKNOTE1".utf8)

    static func encode(_ notes: [CachedNote], key: String) -> Data {
        var out = Data(magic)
        func put<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { out.append(contentsOf: $0) }
        }
        func put(_ text: String) {
            put(UInt32(text.utf8.count))
            out.append(contentsOf: text.utf8)
        }
        put(key)
        put(UInt32(notes.count))
        for entry in notes {
            put(entry.stamp.seconds)
            put(entry.stamp.nanoseconds)
            put(entry.stamp.size)
            put(entry.stamp.inode)
            put(entry.note.path)
            put(UInt32(entry.note.tags.count))
            entry.note.tags.forEach { put($0) }
            put(UInt32(entry.note.aliases.count))
            entry.note.aliases.forEach { put($0) }
            put(UInt32(entry.note.links.count))
            for link in entry.note.links {
                put(link.raw)
                put(link.kind.code)
            }
        }
        return out
    }

    /// The cached notes in scan order, or nil when the data is damaged, old, or for another vault or build.
    static func decode(_ data: Data, key: String) -> [CachedNote]? {
        data.withUnsafeBytes { raw -> [CachedNote]? in
            var reader = Reader(bytes: raw)
            guard reader.take(magic.count)?.elementsEqual(magic) == true,
                  reader.string() == key,
                  let count = reader.count() else { return nil }
            var notes: [CachedNote] = []
            for _ in 0..<count {
                guard let seconds: Int64 = reader.integer(),
                      let nanoseconds: Int64 = reader.integer(),
                      let size: Int64 = reader.integer(),
                      let inode: UInt64 = reader.integer(),
                      let path = reader.string(),
                      let tags = reader.list({ $0.string() }),
                      let aliases = reader.list({ $0.string() }),
                      let links = reader.list({ reader -> NoteLink? in
                          guard let target = reader.string(),
                                let code: UInt8 = reader.integer(),
                                let kind = LinkKind(code: code) else { return nil }
                          return NoteLink(raw: target, kind: kind)
                      }) else { return nil }
                let stamp = FileStamp(seconds: seconds, nanoseconds: nanoseconds, size: size, inode: inode)
                notes.append(CachedNote(stamp: stamp, note: NoteSummary(
                    path: path,
                    title: VaultReader.title(for: path),
                    folder: VaultReader.folder(for: path),
                    modifiedAt: stamp.modifiedAt,
                    tags: tags,
                    aliases: aliases,
                    links: links
                )))
            }
            return reader.atEnd ? notes : nil
        }
    }

    private struct Reader {
        let bytes: UnsafeRawBufferPointer
        var offset = 0

        var atEnd: Bool { offset == bytes.count }

        mutating func take(_ length: Int) -> UnsafeRawBufferPointer? {
            guard length >= 0, length <= bytes.count - offset else { return nil }
            defer { offset += length }
            return UnsafeRawBufferPointer(rebasing: bytes[offset..<(offset + length)])
        }

        mutating func integer<T: FixedWidthInteger>() -> T? {
            guard let slice = take(MemoryLayout<T>.size) else { return nil }
            return T(littleEndian: slice.loadUnaligned(as: T.self))
        }

        /// A count can never exceed the bytes left, since every item takes at least one.
        mutating func count() -> Int? {
            guard let value: UInt32 = integer(), Int(value) <= bytes.count - offset else { return nil }
            return Int(value)
        }

        mutating func string() -> String? {
            guard let length = count(), let slice = take(length) else { return nil }
            return String(decoding: slice, as: UTF8.self)
        }

        mutating func list<T>(_ element: (inout Reader) -> T?) -> [T]? {
            guard let length = count() else { return nil }
            var out: [T] = []
            for _ in 0..<length {
                guard let item = element(&self) else { return nil }
                out.append(item)
            }
            return out
        }
    }
}

private extension LinkKind {
    var code: UInt8 {
        switch self {
        case .wikilink: return 0
        case .embed: return 1
        case .mdlink: return 2
        }
    }

    init?(code: UInt8) {
        switch code {
        case 0: self = .wikilink
        case 1: self = .embed
        case 2: self = .mdlink
        default: return nil
        }
    }
}
