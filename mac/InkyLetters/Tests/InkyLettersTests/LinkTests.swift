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

private func summary(
    _ path: String,
    aliases: [String] = [],
    links: [NoteLink] = [],
    modifiedAt: Date = .distantPast
) -> NoteSummary {
    NoteSummary(
        path: path,
        title: VaultReader.title(for: path),
        folder: VaultReader.folder(for: path),
        modifiedAt: modifiedAt,
        tags: [],
        aliases: aliases,
        links: links
    )
}

private func note(_ path: String) -> NoteSummary {
    summary(path)
}

@Suite struct VaultLinkParseTests {
    @Test func matchesTheSharedConformanceFixture() throws {
        let fixture = repoRoot().appendingPathComponent("internal/vault/testdata/conformance.json")
        struct Fixture: Decodable { let parse: [Case] }
        struct Case: Decodable {
            let name: String
            let content: String
            let links: [FixtureLink]
            let aliases: [String]
        }
        struct FixtureLink: Decodable {
            let dst_raw: String
            let kind: String
        }
        let parsed = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: fixture))
        for testCase in parsed.parse {
            let got = VaultLinks.parse(testCase.content)
            #expect(
                got.links == testCase.links.map { NoteLink(raw: $0.dst_raw, kind: LinkKind(rawValue: $0.kind) ?? .wikilink) },
                "links conformance: \(testCase.name)"
            )
            #expect(got.aliases == testCase.aliases, "aliases conformance: \(testCase.name)")
        }
    }

    @Test func parsesAliasesFromFrontmatter() {
        let parse = VaultLinks.parse("---\naliases:\n  - First Alias\n  - Second\n  - first alias\ntags: x\n---\nBody [[Note|shown]]")
        #expect(parse.aliases == ["First Alias", "Second"])
        #expect(parse.links == [NoteLink(raw: "Note", kind: .wikilink)])
    }
}

@Suite struct LinkResolverTests {
    private func resolve(_ testCase: ResolveCase) -> String {
        let files = testCase.files.map {
            LinkTargetFile(path: $0.path, kind: LinkTargetKind(rawValue: $0.kind ?? "note") ?? .note, aliases: $0.aliases ?? [])
        }
        return LinkResolver(files: files).resolve(sourcePath: testCase.src, raw: testCase.raw) ?? ""
    }

    private struct ResolveCase: Decodable {
        let name: String
        let src: String
        let raw: String
        let files: [File]
        let want: String
    }

    private struct File: Decodable {
        let path: String
        let kind: String?
        let aliases: [String]?
    }

    @Test func matchesTheSharedConformanceFixture() throws {
        let fixture = repoRoot().appendingPathComponent("internal/vault/testdata/conformance.json")
        struct Fixture: Decodable { let resolve: [ResolveCase] }
        let parsed = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: fixture))
        for testCase in parsed.resolve {
            #expect(resolve(testCase) == testCase.want, "resolve conformance: \(testCase.name)")
        }
    }

    @Test func resolvesFromNoteSummariesWithAliases() {
        let notes = [
            summary("Projects/Slow.md", aliases: ["Calm software"]),
            summary("Notes/A.md"),
        ]
        let resolver = LinkResolver(notes: notes)
        #expect(resolver.resolve(sourcePath: "Notes/A.md", raw: "Calm Software") == "Projects/Slow.md")
        #expect(resolver.resolve(sourcePath: "Notes/A.md", raw: "A") == "Notes/A.md")
        #expect(resolver.resolve(sourcePath: "Notes/A.md", raw: "Missing") == nil)
    }
}

@Suite struct VaultLinkIndexTests {
    @Test func computesBacklinksOneRowPerSourceAndOutgoingTargets() {
        let notes = [
            summary(
                "Notes/A.md",
                links: [NoteLink(raw: "B", kind: .wikilink), NoteLink(raw: "B", kind: .embed), NoteLink(raw: "Nope", kind: .wikilink)]
            ),
            summary("Notes/B.md"),
            summary("Inbox/C.md", links: [NoteLink(raw: "B.md", kind: .mdlink)]),
        ]
        let resolver = LinkResolver(notes: notes)
        let back = VaultLinks.backlinks(target: "Notes/B.md", notes: notes, resolver: resolver)
        #expect(back.map(\.path) == ["Inbox/C.md", "Notes/A.md"])
        #expect(back.first { $0.path == "Notes/A.md" }?.kind == .wikilink)

        let outgoing = VaultLinks.outgoing(content: "[[B]] and ![[B]] and [[Nope]]", sourcePath: "Notes/A.md", resolver: resolver)
        #expect(outgoing.map(\.raw) == ["B", "B", "Nope"])
        #expect(outgoing.map(\.target) == ["Notes/B.md", "Notes/B.md", nil])
        #expect(outgoing.map(\.kind) == [.wikilink, .embed, .wikilink])
    }
}

@Suite struct LinkCreateTests {
    @Test func createsABareNameInTheSourceFolder() {
        #expect(
            LinkCreate.createTarget(raw: "Idea", sourcePath: "Notes/A.md")
                == .ok(path: "Notes/Idea.md", title: "Idea", target: "Idea")
        )
        #expect(
            LinkCreate.createTarget(raw: "Idea.md", sourcePath: "A.md")
                == .ok(path: "Idea.md", title: "Idea", target: "Idea")
        )
    }

    @Test func createsAtTheExactPathForPathQualifiedTargets() {
        #expect(
            LinkCreate.createTarget(raw: "Projects/Ink/Sync.md", sourcePath: "A.md")
                == .ok(path: "Projects/Ink/Sync.md", title: "Sync", target: "Projects/Ink/Sync")
        )
    }

    @Test func refusesEmptyBrokenOrTooLongTargets() {
        for raw in ["", "   ", ".", ".."] {
            guard case .failed = LinkCreate.createTarget(raw: raw, sourcePath: "A.md") else {
                Issue.record("expected failure for \(raw)")
                return
            }
        }
        for raw in ["a/b/", "/a", "a//b", "a/./b", "a/../b", "a/ b"] {
            guard case .failed = LinkCreate.createTarget(raw: raw, sourcePath: "A.md") else {
                Issue.record("expected failure for \(raw)")
                return
            }
        }
        guard case .failed = LinkCreate.createTarget(raw: "a\\b", sourcePath: "A.md") else {
            Issue.record("expected backslash failure")
            return
        }
        guard case .failed = LinkCreate.createTarget(raw: "a\u{0}b", sourcePath: "A.md") else {
            Issue.record("expected control character failure")
            return
        }
        let long = String(repeating: "a", count: 520)
        guard case .failed = LinkCreate.createTarget(raw: "Notes/\(long)", sourcePath: "A.md") else {
            Issue.record("expected too-long failure")
            return
        }
    }

    @Test func insertsBasenameWhenUniqueElseTheVaultPath() {
        let files = [
            LinkTargetFile(path: "Notes/Idea.md"),
            LinkTargetFile(path: "Inbox/Reading.md"),
            LinkTargetFile(path: "Notes/Reading.md"),
            LinkTargetFile(path: "attachments/trail.png", kind: .attachment),
        ]
        #expect(LinkCreate.insertTarget(path: "Notes/Idea.md", files: files) == "Idea")
        #expect(LinkCreate.insertTarget(path: "Inbox/Reading.md", files: files) == "Inbox/Reading")
        #expect(LinkCreate.insertTarget(path: "attachments/trail.png", kind: .attachment, files: files) == "trail.png")
    }
}

@Suite struct LinkTriggerTests {
    @Test func readsAnOpenLinkTriggerBeforeTheCaret() {
        let line = "see [[rea"
        let got = LinkTriggerFinder.trigger(inLine: line, col: line.utf16.count)
        #expect(got == LinkTrigger(start: 4, end: 9, query: "rea", embed: false))
    }

    @Test func readsAnEmbedTrigger() {
        let line = "![[pic"
        let got = LinkTriggerFinder.trigger(inLine: line, col: line.utf16.count)
        #expect(got == LinkTrigger(start: 0, end: 6, query: "pic", embed: true))
    }

    @Test func ignoresClosedLinksPipesAndInlineCode() {
        #expect(LinkTriggerFinder.trigger(inLine: "[[Note]]", col: 8) == nil)
        #expect(LinkTriggerFinder.trigger(inLine: "[[Note]]", col: 3) == nil)
        #expect(LinkTriggerFinder.trigger(inLine: "[[No", col: 2)?.query == "")
        #expect(LinkTriggerFinder.trigger(inLine: "[[Note|al", col: 9) == nil)
        #expect(LinkTriggerFinder.trigger(inLine: "`[[x`", col: 5) == nil)
        let both = "`[[x` [[y"
        #expect(LinkTriggerFinder.trigger(inLine: both, col: both.utf16.count)?.query == "y")
        let after = "[[a]] and [[b"
        #expect(LinkTriggerFinder.trigger(inLine: after, col: after.utf16.count)?.query == "b")
    }

    @Test func skipsFrontmatterAndFencedCode() {
        let fm = "---\naliases: [[x\n---\n[[y"
        let caretInFm = (fm as NSString).range(of: "[[x").location + 3
        #expect(LinkTriggerFinder.trigger(in: fm, caretUtf16: caretInFm) == nil)
        #expect(LinkTriggerFinder.trigger(in: fm, caretUtf16: fm.utf16.count)?.query == "y")

        let fenced = "```\n[[x\n```\nbody"
        let inFence = (fenced as NSString).range(of: "[[x").location + 3
        #expect(LinkTriggerFinder.trigger(in: fenced, caretUtf16: inFence) == nil)
        let afterFence = "```\n[[x\n```\n[[y"
        #expect(LinkTriggerFinder.trigger(in: afterFence, caretUtf16: afterFence.utf16.count)?.query == "y")
    }
}

@Suite struct LinkPickerTests {
    private func note(_ path: String, modified: TimeInterval = 0) -> NoteSummary {
        summary(path, modifiedAt: Date(timeIntervalSince1970: modified))
    }

    @Test func ranksTitleMatchesThenPathMatchesAndAppendsCreateForUnknownNames() {
        let notes = [
            note("Inbox/Reading list.md", modified: 10),
            note("Notes/Reading notes.md", modified: 20),
            note("Archive/old/reading.md", modified: 5),
            note("Reading/Intro.md", modified: 40),
            note("Inbox/Morning pages.md", modified: 30),
        ]
        let options = LinkPicker.options(query: "readin", notes: notes, recentPaths: [], sourcePath: "Notes/On small tools.md")
        #expect(options.map(\.title) == [
            "Reading notes", "Reading list", "reading", "Intro", "Create note \"readin\"",
        ])
        #expect(options.last?.insert == "readin")
        #expect(options.last?.path == "Notes/readin.md")
    }

    @Test func createsOnlyWhenNothingResolvesAndLimitsRows() {
        let notes = (1...15).map { note("Inbox/Note \($0).md", modified: TimeInterval($0)) }
        let options = LinkPicker.options(query: "Note", notes: notes, recentPaths: [], sourcePath: "Inbox/A.md")
        #expect(options.count == 12)
        #expect(options.dropLast().allSatisfy { $0.kind == .note })
        #expect(options.last?.kind == .create)
        #expect(options.last?.insert == "Note")

        let unknown = LinkPicker.options(query: "Quiet tools", notes: notes, recentPaths: [], sourcePath: "Notes/A.md")
        #expect(unknown.count == 1)
        #expect(unknown.last?.kind == .create)
        #expect(unknown.last?.insert == "Quiet tools")
        #expect(unknown.last?.path == "Notes/Quiet tools.md")

        let alias = [summary("Projects/Slow.md", aliases: ["Calm software"])]
        let aliasOptions = LinkPicker.options(query: "Calm software", notes: alias, recentPaths: [], sourcePath: "Notes/A.md")
        #expect(aliasOptions.isEmpty)
    }

    @Test func emptyQueryListsRecentsFirstAndInsertsPathsForSharedNames() {
        let notes = [
            note("Inbox/Idea.md", modified: 1),
            note("Notes/Idea.md", modified: 2),
            note("Journal/Morning.md", modified: 3),
        ]
        let recents = ["Journal/Morning.md", "Notes/Idea.md"]
        let options = LinkPicker.options(query: "", notes: notes, recentPaths: recents, sourcePath: "Inbox/A.md")
        #expect(options.map(\.path) == ["Journal/Morning.md", "Notes/Idea.md", "Inbox/Idea.md"])
        #expect(options[1].insert == "Notes/Idea")
        #expect(options[2].insert == "Inbox/Idea")
    }

    @Test func insertionKeepsAnExistingClosingBrackets() {
        let trigger = LinkTrigger(start: 4, end: 9, query: "rea", embed: false)
        #expect(LinkPicker.insertion(trigger: trigger, insert: "Reading list", alreadyClosed: false) == "[[Reading list]]")
        #expect(LinkPicker.insertion(trigger: trigger, insert: "Reading list", alreadyClosed: true) == "[[Reading list")
        let embed = LinkTrigger(start: 0, end: 5, query: "pic", embed: true)
        #expect(LinkPicker.insertion(trigger: embed, insert: "pic.png", alreadyClosed: false) == "![[pic.png]]")
    }
}

@Suite struct ReadingMarkupTests {
    @Test func rewritesWikilinksAsInkNoteLinks() throws {
        let out = ReadingMarkup.markdown("See [[Reading list]], [[Notes/Reading|that one]] and [[Note#Heading]].")
        #expect(out.contains("[Reading list](inknote://open?target=Reading%20list)"))
        #expect(out.contains("[that one](inknote://open?target=Notes/Reading)"))
        #expect(out.contains("[Note](inknote://open?target=Note&heading=Heading)"))
    }

    @Test func leavesCodeFrontmatterAndAttachmentEmbedsAlone() {
        let source = """
        ---
        aliases: [[x]]
        ---
        A `[[inline]]` and [[Real]].
        ```
        [[fenced]]
        ```
        ![[img.png]] and ![[Note]]
        """
        let out = ReadingMarkup.markdown(source)
        #expect(out.contains("aliases: [[x]]"))
        #expect(out.contains("`[[inline]]`"))
        #expect(out.contains("[[fenced]]"))
        #expect(out.contains("[Real](inknote://open?target=Real)"))
        #expect(out.contains("![[img.png]]"))
        #expect(out.contains("[Note](inknote://open?target=Note)"))
    }

    @Test func unclosedLeadingFenceIsBodySoLinksStillRewrite() {
        let out = ReadingMarkup.markdown("---\naliases: [[A]]\nSee [[B]]\n")
        #expect(out.contains("[A](inknote://open?target=A)"))
        #expect(out.contains("[B](inknote://open?target=B)"))
    }

    @Test func encodesParenthesesInTheDestination() throws {
        let out = ReadingMarkup.markdown("Hi [[Smile :)]] and [[Note(]]")
        #expect(out.contains("(inknote://open?target=Smile%20:%29)"))
        #expect(out.contains("(inknote://open?target=Note%28)"))
        let url = try #require(ReadingMarkup.noteURL(target: "Smile :)", heading: nil))
        #expect(ReadingMarkup.parseNoteURL(url)?.target == "Smile :)")
    }

    @Test func parsesTheInkNoteURLBack() throws {
        let url = try #require(ReadingMarkup.noteURL(target: "Notes/Reading list", heading: "Books"))
        let parsed = try #require(ReadingMarkup.parseNoteURL(url))
        #expect(parsed.target == "Notes/Reading list")
        #expect(parsed.heading == "Books")
        #expect(ReadingMarkup.parseNoteURL(URL(string: "https://example.com")!) == nil)
    }
}
