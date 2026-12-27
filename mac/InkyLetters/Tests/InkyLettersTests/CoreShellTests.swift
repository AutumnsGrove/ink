import Foundation
import Testing
@testable import InkyLettersCore

private func note(_ path: String, title: String? = nil, tags: [String] = []) -> NoteSummary {
    NoteSummary(
        path: path,
        title: title ?? VaultReader.title(for: path),
        folder: VaultReader.folder(for: path),
        modifiedAt: .distantPast,
        tags: tags
    )
}

@Suite struct TagParserTests {
    @Test func parsesInlineAndFrontmatterTags() {
        let content = """
        ---
        tags: [writing, Ideas]
        aliases: [A note]
        ---
        # Heading
        A line with #project/ink and #writing again, plus #nested/tag/.
        """
        #expect(TagParser.tags(in: content) == ["writing", "ideas", "project/ink", "nested/tag"])
    }

    @Test func parsesFrontmatterBlockList() {
        let content = """
        ---
        tags:
          - one
          - Two
        ---
        body #three
        """
        #expect(TagParser.tags(in: content) == ["one", "two", "three"])
    }

    @Test func ignoresCodeFencesInlineCodeUrlsAndWordGluedHashes() {
        let content = """
        `#inline` and [link](#fragment) and word#glued and a#b
        ```
        #in-fence
        ```
        ~~~
        #also-fenced
        ~~~
        [[Note#heading]] #real
        """
        #expect(TagParser.tags(in: content) == ["real"])
    }

    @Test func matchesSharedConformanceFixtureTags() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let fixture = repoRoot.appendingPathComponent("internal/vault/testdata/conformance.json")
        struct Fixture: Decodable { let parse: [Case] }
        struct Case: Decodable {
            let name: String
            let content: String
            let tags: [String]
        }
        let parsed = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: fixture))
        for testCase in parsed.parse {
            #expect(
                TagParser.tags(in: testCase.content) == testCase.tags,
                "conformance case: \(testCase.name)"
            )
        }
    }

    @Test func countsTagsHighestFirstThenName() {
        let notes = [
            note("a.md", tags: ["b", "a"]),
            note("b.md", tags: ["a", "c"]),
            note("c.md", tags: ["a"]),
        ]
        let counts = TagParser.counts(from: notes)
        #expect(counts.map(\.tag) == ["a", "b", "c"])
        #expect(counts.map(\.count) == [3, 1, 1])
    }
}

@Suite struct FolderTreeTests {
    @Test func buildsNestedTreeWithBranchCountsAndRootSeparate() {
        let notes = [
            note("Journal/2026/a.md"),
            note("Journal/2026/b.md"),
            note("Journal/notes.md"),
            note("Inbox/c.md"),
            note("top.md"),
        ]
        let tree = FolderTree.build(notes: notes)
        #expect(tree.map(\.path) == ["", "Inbox", "Journal"])
        let root = tree[0]
        #expect(root.name == "(top level)")
        #expect(root.count == 1)
        #expect(root.notes.map(\.path) == ["top.md"])
        let journal = tree[2]
        #expect(journal.name == "Journal")
        #expect(journal.count == 3)
        #expect(journal.notes.map(\.path) == ["Journal/notes.md"])
        #expect(journal.children.map(\.path) == ["Journal/2026"])
        #expect(journal.children[0].count == 2)
        #expect(journal.children[0].depth == 1)
    }

    @Test func startsClosedAndRevealsChildrenThenNotesWhenOpen() {
        let notes = [
            note("Journal/2026/a.md"),
            note("Journal/notes.md"),
            note("Inbox/c.md"),
        ]
        let tree = FolderTree.build(notes: notes)
        let closed = FolderTree.rows(tree: tree, open: [])
        #expect(closed.map(\.id) == ["f:Inbox", "f:Journal"])
        let openJournal = FolderTree.rows(tree: tree, open: ["Journal"])
        #expect(openJournal.map(\.id) == [
            "f:Inbox", "f:Journal", "f:Journal/2026", "n:Journal/notes.md",
        ])
        let openBoth = FolderTree.rows(tree: tree, open: ["Journal", "Journal/2026"])
        #expect(openBoth.map(\.id) == [
            "f:Inbox", "f:Journal", "f:Journal/2026", "n:Journal/2026/a.md", "n:Journal/notes.md",
        ])
    }

    @Test func ancestorFolderWithoutNotesGetsOwnRow() {
        let nodes = FolderTree.build(notes: [note("Journal/2026/Deep/a.md")])
        #expect(nodes.map(\.path) == ["Journal"])
        #expect(nodes[0].count == 1)
        #expect(nodes[0].notes.isEmpty)
        #expect(nodes[0].children.map(\.path) == ["Journal/2026"])
    }
}

@Suite struct RecentsTests {
    @Test func pushMovesToFrontWithoutRepeatsAndKeepsLimit() {
        var list: [NoteRecent] = []
        for i in 0..<205 {
            list = NoteRecents.push(list, path: "n\(i).md", at: Int64(i))
        }
        #expect(list.count == 200)
        #expect(list.first?.path == "n204.md")
        list = NoteRecents.push(list, path: "n100.md", at: 999)
        #expect(list.first == NoteRecent(path: "n100.md", at: 999))
        #expect(list.filter { $0.path == "n100.md" }.count == 1)
    }

    @Test func liveFiltersMissingAndAppFolder() {
        let notes = [note("a.md"), note("_ink/settings.md"), note("b.md")]
        let list = [
            NoteRecent(path: "gone.md", at: 1),
            NoteRecent(path: "_ink/settings.md", at: 2),
            NoteRecent(path: "b.md", at: 3),
            NoteRecent(path: "a.md", at: 4),
        ]
        #expect(NoteRecents.live(list, notes: notes).map(\.path) == ["b.md", "a.md"])
    }

    @Test func pagesFifteenAtATime() {
        let list = (0..<20).map { NoteRecent(path: "n\($0).md", at: Int64($0)) }
        let first = NoteRecents.page(list, shown: 15)
        #expect(first.rows.count == 15)
        #expect(first.more == 5)
        let second = NoteRecents.page(list, shown: 30)
        #expect(second.rows.count == 20)
        #expect(second.more == 0)
    }

    @Test func relativeAges() {
        let now: Int64 = 1_800_000_000_000
        #expect(NoteRecents.age(at: now - 10_000, now: now) == "just now")
        #expect(NoteRecents.age(at: now - 5 * 60_000, now: now) == "5m ago")
        #expect(NoteRecents.age(at: now - 3 * 3_600_000, now: now) == "3h ago")
        #expect(NoteRecents.age(at: now - 27 * 3_600_000, now: now) == "yesterday")
        #expect(NoteRecents.age(at: now - 4 * 86_400_000, now: now) == "4d ago")
        let old = now - 30 * 86_400_000
        let formatted = NoteRecents.age(at: old, now: now)
        #expect(!formatted.isEmpty && !formatted.hasSuffix("ago"))
    }

    @Test func encodesAndDecodesRecents() {
        let list = [NoteRecent(path: "a.md", at: 123)]
        let data = NoteRecents.encode(list)
        #expect(NoteRecents.decode(data) == list)
        #expect(NoteRecents.decode(nil).isEmpty)
        #expect(NoteRecents.decode(Data("not json".utf8)).isEmpty)
    }
}
