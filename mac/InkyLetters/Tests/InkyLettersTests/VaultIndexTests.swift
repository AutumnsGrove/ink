import Foundation
import Testing

@testable import InkyLettersCore

private struct Fixture {
    let root: URL
    let cache: URL

    init() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("ink-index-\(UUID().uuidString)")
        root = base.appendingPathComponent("vault", isDirectory: true)
        cache = base.appendingPathComponent("cache/notes.bin")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    func write(_ path: String, _ text: String) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url, options: .atomic)
    }

    func index() -> VaultIndex { VaultIndex(root: root, cacheURL: cache) }
}

@Suite struct VaultIndexTests {
    @Test func happyServesTheLastScanBeforeTouchingTheVault() throws {
        let fx = try Fixture()
        try fx.write("A/one.md", "---\naliases: [Uno]\n---\n#tag [[two]] ![[pic.png]] [m](three.md)")
        try fx.write("two.md", "plain")
        let scanned = fx.index().scan()

        try FileManager.default.removeItem(at: fx.root)
        #expect(fx.index().snapshot() == scanned)
        #expect(scanned.map(\.path) == ["A/one.md", "two.md"])
        #expect(scanned[0].aliases == ["Uno"])
    }

    @Test func happyPicksUpEditsAddsAndRemovals() throws {
        let fx = try Fixture()
        try fx.write("a.md", "#old")
        try fx.write("b.md", "#gone")
        _ = fx.index().scan()

        try fx.write("a.md", "#new")
        try fx.write("c.md", "#added")
        try FileManager.default.removeItem(at: fx.root.appendingPathComponent("b.md"))

        let next = fx.index()
        _ = next.snapshot()
        #expect(next.scan().map(\.tags) == [["new"], ["added"]])
        #expect(fx.index().snapshot().map(\.path) == ["a.md", "c.md"])
    }

    @Test func happyReparsesAReplacedFileWithTheSameSizeAndTime() throws {
        let fx = try Fixture()
        let url = fx.root.appendingPathComponent("a.md")
        let stamp = Date(timeIntervalSince1970: 1_700_000_000)
        try fx.write("a.md", "#aaa")
        try FileManager.default.setAttributes([.modificationDate: stamp], ofItemAtPath: url.path)
        let index = fx.index()
        _ = index.scan()

        try fx.write("a.md", "#bbb")
        try FileManager.default.setAttributes([.modificationDate: stamp], ofItemAtPath: url.path)
        #expect(index.scan().map(\.tags) == [["bbb"]])
    }

    @Test func badSkipsHiddenInkAndSymlinkedEntries() throws {
        let fx = try Fixture()
        try fx.write("keep.MD", "x")
        try fx.write(".hidden.md", "x")
        try fx.write(".git/no.md", "x")
        try fx.write("_ink/settings.md", "x")
        try fx.write("deep/_ink/kept.md", "x")
        try fx.write("image.png", "x")
        try FileManager.default.createSymbolicLink(
            at: fx.root.appendingPathComponent("link.md"),
            withDestinationURL: fx.root.appendingPathComponent("keep.MD")
        )
        #expect(fx.index().scan().map(\.path) == ["deep/_ink/kept.md", "keep.MD"])
    }

    @Test func sadRebuildsFromAMissingOrDamagedCache() throws {
        let fx = try Fixture()
        try fx.write("a.md", "#a [[b]]")
        #expect(fx.index().snapshot().isEmpty)
        let good = fx.index().scan()
        try Data("not a cache".utf8).write(to: fx.cache)
        #expect(fx.index().snapshot().isEmpty)
        #expect(fx.index().scan() == good)
    }

    @Test func sadIgnoresACacheWrittenForAnotherVault() throws {
        let fx = try Fixture()
        try fx.write("a.md", "x")
        _ = fx.index().scan()
        let other = VaultIndex(root: fx.root.appendingPathComponent("elsewhere"), cacheURL: fx.cache)
        #expect(other.snapshot().isEmpty)
    }

    @Test func sadIgnoresACacheWrittenByAnotherBuild() throws {
        let fx = try Fixture()
        try fx.write("a.md", "x")
        _ = VaultIndex(root: fx.root, cacheURL: fx.cache, build: "1").scan()
        #expect(VaultIndex(root: fx.root, cacheURL: fx.cache, build: "1").snapshot().count == 1)
        #expect(VaultIndex(root: fx.root, cacheURL: fx.cache, build: "2").snapshot().isEmpty)
    }

    @Test func sadDecodingSurvivesTruncationAndRandomDamage() throws {
        let fx = try Fixture()
        try fx.write("a.md", "---\naliases: [x]\n---\n#tag [[b]]")
        try fx.write("b.md", "#other")
        _ = fx.index().scan()
        let good = try Data(contentsOf: fx.cache)
        let key = fx.root.standardizedFileURL.path + "\n"
        #expect(NoteCache.decode(good, key: key)?.count == 2)

        for length in 0..<good.count {
            #expect(NoteCache.decode(good.prefix(length), key: key) == nil)
        }
        var random = SystemRandomNumberGenerator()
        for _ in 0..<3_000 {
            var damaged = good
            for _ in 0..<Int.random(in: 1...6, using: &random) {
                damaged[Int.random(in: 0..<damaged.count, using: &random)] = .random(in: 0...255, using: &random)
            }
            _ = NoteCache.decode(damaged, key: key)
        }
    }
}
