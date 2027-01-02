import Foundation
import Testing
@testable import InkyLettersCore

private func repoRoot() -> URL {
    URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
}

@Suite struct LinkRewriteTests {
    private struct Fixture: Decodable { let rewrite: [RewriteCase] }
    private struct RewriteCase: Decodable {
        let name: String
        let src: String
        let post_src: String?
        let old: String
        let new: String
        let files: [File]
        let content: String
        let want: String

        struct File: Decodable {
            let path: String
            let kind: String?
            let aliases: [String]?
        }
    }

    private func rewrite(_ testCase: RewriteCase) -> String {
        let preFiles = testCase.files.map {
            LinkTargetFile(
                path: $0.path,
                kind: LinkTargetKind(rawValue: $0.kind ?? "note") ?? .note,
                aliases: $0.aliases ?? []
            )
        }
        var postFiles: [LinkTargetFile] = []
        for var target in preFiles {
            if target.path == testCase.old {
                target = LinkTargetFile(path: testCase.new, kind: target.kind, aliases: target.aliases)
            } else if target.path == testCase.new {
                continue
            }
            postFiles.append(target)
        }
        return LinkRewrite.rewriteMovedLinksFrom(
            testCase.content,
            preSrcPath: testCase.src,
            postSrcPath: testCase.post_src ?? testCase.src,
            oldPath: testCase.old,
            newPath: testCase.new,
            pre: LinkResolver(files: preFiles),
            post: LinkResolver(files: postFiles)
        )
    }

    @Test func matchesTheSharedConformanceFixture() throws {
        let fixture = repoRoot().appendingPathComponent("internal/vault/testdata/conformance.json")
        let parsed = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: fixture))
        #expect(!parsed.rewrite.isEmpty)
        for testCase in parsed.rewrite {
            #expect(rewrite(testCase) == testCase.want, "rewrite conformance: \(testCase.name)")
        }
    }

    @Test func keepsTheNoteIdenticalWhenNothingMovedIntoIt() {
        let files = [
            LinkTargetFile(path: "Notes/A.md"),
            LinkTargetFile(path: "Notes/Old.md"),
        ]
        let pre = LinkResolver(files: files)
        let post = LinkResolver(files: [
            LinkTargetFile(path: "Notes/A.md"),
            LinkTargetFile(path: "Notes/New.md"),
        ])
        let same = "Plain words, no links at all.\n"
        #expect(
            LinkRewrite.rewriteMovedLinks(
                same, srcPath: "Notes/A.md", oldPath: "Notes/Old.md", newPath: "Notes/New.md", pre: pre, post: post
            ) == same
        )
        #expect(
            LinkRewrite.rewriteMovedLinks(
                "[[Old]]", srcPath: "Notes/A.md", oldPath: "Notes/Old.md", newPath: "Notes/Old.md", pre: pre, post: post
            ) == "[[Old]]"
        )
    }

    @Test func escapesLikeGoPathEscape() {
        #expect(LinkRewrite.goPathEscape("a b.md") == "a%20b.md")
        #expect(LinkRewrite.goPathEscape("a+b.md") == "a+b.md")
        #expect(LinkRewrite.goPathEscape("a(b).md") == "a%28b%29.md")
        #expect(LinkRewrite.goPathEscape("a:b.md") == "a:b.md")
        #expect(LinkRewrite.goPathEscape("café.md") == "caf%C3%A9.md")
        #expect(LinkRewrite.encodeLinkPath("Notes/New Note.md") == "Notes/New%20Note.md")
    }

    @Test func unescapesOnlyValidPercentEscapes() {
        #expect(LinkRewrite.pathUnescape(Array("Notes/My%20Note.md".utf8)) == "Notes/My Note.md")
        #expect(LinkRewrite.pathUnescape(Array("a+b.md".utf8)) == "a+b.md")
        #expect(LinkRewrite.pathUnescape(Array("bad%2.md".utf8)) == nil)
    }
}

@Suite struct NoteRenameTests {
    @Test func keepsTheWebsTargetRules() {
        #expect(
            NoteRename.target(path: "Notes/On small tools.md", rawTitle: "  The quiet tools  ")
                == .ok(path: "Notes/The quiet tools.md", title: "The quiet tools")
        )
        #expect(
            NoteRename.target(path: "Top.md", rawTitle: "Other.md")
                == .ok(path: "Other.md", title: "Other")
        )
        #expect(NoteRename.target(path: "Top.md", rawTitle: "Cafe\u{301}") == .ok(path: "Café.md", title: "Café"))
        #expect(NoteRename.target(path: "Top.md", rawTitle: "   ") == .failed("A note needs a title."))
        #expect(NoteRename.target(path: "Top.md", rawTitle: ".") == .failed("That is not a note title."))
        #expect(NoteRename.target(path: "Top.md", rawTitle: "..") == .failed("That is not a note title."))
        #expect(
            NoteRename.target(path: "Top.md", rawTitle: "a/b")
                == .failed("A title cannot contain / or \\.")
        )
        #expect(
            NoteRename.target(path: "Top.md", rawTitle: "a\\b")
                == .failed("A title cannot contain / or \\.")
        )
        #expect(
            NoteRename.target(path: "Top.md", rawTitle: "a\u{07}b")
                == .failed("A title cannot contain control characters.")
        )
        let long = String(repeating: "a", count: 510)
        #expect(NoteRename.target(path: "Top.md", rawTitle: long) == .failed("That title is too long."))
    }

    private func summary(_ path: String, aliases: [String] = []) -> NoteSummary {
        NoteSummary(
            path: path,
            title: VaultReader.title(for: path),
            folder: VaultReader.folder(for: path),
            modifiedAt: .distantPast,
            aliases: aliases
        )
    }

    @Test func plansRewritesForLinksAndSelfLinks() {
        let notes = [
            summary("Notes/A.md"),
            summary("Notes/On small tools.md"),
            summary("Notes/Other.md"),
        ]
        let contents = [
            "Notes/A.md": "See [[On small tools]] and [here](Notes/On%20small%20tools.md).",
            "Notes/On small tools.md": "Self [[On small tools]].",
            "Notes/Other.md": "Nothing to change.",
        ]
        let plan = NoteRename.planRewrites(
            notes: notes,
            oldPath: "Notes/On small tools.md",
            newPath: "Notes/The quiet tools.md",
            read: { contents[$0] }
        )
        #expect(plan.others == [
            NoteRename.Rewrite(
                path: "Notes/A.md",
                content: "See [[The quiet tools]] and [here](Notes/The%20quiet%20tools.md)."
            ),
        ])
        #expect(plan.selfContent == "Self [[The quiet tools]].")
    }

    @Test func skipsAReplacementThatWouldResolveToAnotherNote() {
        let notes = [
            summary("Notes/A.md"),
            summary("Notes/Old.md"),
            summary("Notes/New.md"),
        ]
        let contents = [
            "Notes/A.md": "Still [[Old]] here.",
            "Notes/Old.md": "Own words.",
            "Notes/New.md": "Other words.",
        ]
        let plan = NoteRename.planRewrites(
            notes: notes,
            oldPath: "Notes/Old.md",
            newPath: "Inbox/New.md",
            read: { contents[$0] }
        )
        #expect(plan.others.isEmpty)
        #expect(plan.selfContent == nil)
    }

    @Test func carriesAliasesThroughTheMove() {
        let notes = [
            summary("Notes/A.md"),
            summary("Notes/Old.md", aliases: ["Calm"]),
        ]
        let contents = [
            "Notes/A.md": "See [[Calm]] and [[Old]].",
            "Notes/Old.md": "Body.",
        ]
        let plan = NoteRename.planRewrites(
            notes: notes,
            oldPath: "Notes/Old.md",
            newPath: "Notes/New.md",
            read: { contents[$0] }
        )
        #expect(plan.others == [
            NoteRename.Rewrite(path: "Notes/A.md", content: "See [[Calm]] and [[New]]."),
        ])
    }

    @Test func renamesThePathInRecentsAndDropsDuplicates() {
        let list = [
            NoteRecent(path: "Notes/Old.md", at: 30),
            NoteRecent(path: "Other.md", at: 20),
            NoteRecent(path: "Notes/New.md", at: 10),
        ]
        #expect(NoteRecents.rename(list, from: "Notes/Old.md", to: "Notes/New.md") == [
            NoteRecent(path: "Notes/New.md", at: 30),
            NoteRecent(path: "Other.md", at: 20),
        ])
        #expect(NoteRecents.rename(list, from: "Notes/Old.md", to: "Notes/Old.md") == list)
    }
}

@Suite struct NoteRenameApplyTests {
    private func makeVault() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ink-rename-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func summary(_ path: String) -> NoteSummary {
        NoteSummary(
            path: path,
            title: VaultReader.title(for: path),
            folder: VaultReader.folder(for: path),
            modifiedAt: .distantPast
        )
    }

    @Test func movesTheFileThenRewritesTheLinks() throws {
        let root = try makeVault()
        defer { try? FileManager.default.removeItem(at: root) }
        let writer = VaultWriter(root: root)
        try writer.create(path: "Notes/Old.md", content: "Self [[Old]].\n")
        try writer.create(path: "Notes/A.md", content: "See [[Old]].\n")
        let notes = [summary("Notes/A.md"), summary("Notes/Old.md")]
        let plan = NoteRename.planRewrites(notes: notes, oldPath: "Notes/Old.md", newPath: "Notes/New.md") {
            try? VaultReader(root: root).readNote(path: $0)
        }
        try NoteRename.apply(plan, oldPath: "Notes/Old.md", newPath: "Notes/New.md", writer: writer)
        let reader = VaultReader(root: root)
        #expect(try reader.readNote(path: "Notes/New.md") == "Self [[New]].\n")
        #expect(try reader.readNote(path: "Notes/A.md") == "See [[New]].\n")
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("Notes/Old.md").path))
    }

    @Test func rollsBackTheMoveAndRewritesWhenALaterWriteFails() throws {
        let root = try makeVault()
        defer { try? FileManager.default.removeItem(at: root) }
        let writer = VaultWriter(root: root)
        try writer.create(path: "Notes/Old.md", content: "Self [[Old]].\n")
        try writer.create(path: "Notes/A.md", content: "See [[Old]].\n")
        // A directory where the second rewrite wants to write makes that write fail after the move and
        // after the first note was already rewritten.
        let blocked = root.appendingPathComponent("Notes/B.md", isDirectory: true)
        try FileManager.default.createDirectory(at: blocked, withIntermediateDirectories: true)
        try "x".write(to: blocked.appendingPathComponent("inner"), atomically: true, encoding: .utf8)
        let plan = NoteRename.Plan(
            others: [
                NoteRename.Rewrite(path: "Notes/A.md", content: "See [[New]].\n"),
                NoteRename.Rewrite(path: "Notes/B.md", content: "See [[New]].\n"),
            ],
            selfContent: "Self [[New]].\n"
        )
        #expect(throws: (any Error).self) {
            try NoteRename.apply(plan, oldPath: "Notes/Old.md", newPath: "Notes/New.md", writer: writer)
        }
        let reader = VaultReader(root: root)
        #expect(try reader.readNote(path: "Notes/Old.md") == "Self [[Old]].\n")
        #expect(try reader.readNote(path: "Notes/A.md") == "See [[Old]].\n")
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("Notes/New.md").path))
    }
}
