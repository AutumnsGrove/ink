import Foundation
import Testing
@testable import InkyLettersCore

@Suite struct CaptureDestinationTests {
    @Test func listsNewNoteFleetingAndTodayInWebPillOrder() {
        #expect(CaptureDestination.allCases == [.note, .fleeting, .today])
        #expect(CaptureDestination.allCases.map(\.label) == ["New note", "Fleeting", "Today"])
        #expect(CaptureDestination.allCases.map(\.rawValue) == ["note", "fleeting", "today"])
    }
}

@Suite struct NoteEditorTests {
    @Test func savesWhenDiskStillMatchesTheBase() {
        #expect(NoteEditor.decide(base: "one\n", draft: "two\n", disk: "one\n") == .save("two\n"))
    }

    @Test func adoptsDiskWhenTheDraftIsClean() {
        #expect(NoteEditor.decide(base: "one\n", draft: "one\n", disk: "one\n") == .clean("one\n"))
        #expect(NoteEditor.decide(base: "one\n", draft: "one\n", disk: "remote\n") == .clean("remote\n"))
        #expect(NoteEditor.decide(base: "one\n", draft: "one\n", disk: nil) == .clean(nil))
    }

    @Test func createsAMissingNewDailyNoteWhenBaseAndDiskAreEmpty() {
        #expect(NoteEditor.decide(base: "", draft: "first words\n", disk: nil) == .save("first words\n"))
    }

    @Test func keepsBothWhenDiskAndDraftMoved() {
        #expect(NoteEditor.decide(base: "one\n", draft: "mine\n", disk: "theirs\n") == .conflict("theirs\n"))
        #expect(NoteEditor.decide(base: "one\n", draft: "mine\n", disk: nil) == .conflict(nil))
    }

    @Test func namesConflictCopiesLikeTheAgent() {
        #expect(
            NoteEditor.conflictCopyPath("Notes/On small tools.md", stamp: "2026-12-30 211500", attempt: 0)
                == "Notes/On small tools (conflict 2026-12-30 211500).md"
        )
        #expect(
            NoteEditor.conflictCopyPath("Notes/On small tools.md", stamp: "2026-12-30 211500", attempt: 2)
                == "Notes/On small tools (conflict 2026-12-30 211500 2).md"
        )
        #expect(
            NoteEditor.conflictCopyPath("Top.md", stamp: "2026-12-30 211500")
                == "Top (conflict 2026-12-30 211500).md"
        )
    }

    @Test func trimsTheStemToFitTheVaultPathLimit() {
        let stem = String(repeating: "a", count: 600)
        let path = NoteEditor.conflictCopyPath("\(stem).md", stamp: "2026-12-30 211500")
        #expect(path.utf8.count <= 512)
        #expect(path.hasSuffix(" (conflict 2026-12-30 211500).md"))
    }
}

@Suite struct FrontmatterPrefixTests {
    @Test func splitsPrefixAndBodyWithoutChangingBytes() {
        let content = "---\ntags:\n  - fleeting\n---\n\nHello\n"
        let prefix = Capture.frontmatterPrefix(content)
        #expect(prefix == "---\ntags:\n  - fleeting\n---\n")
        #expect(Capture.bodyAfterFrontmatter(content) == "\nHello\n")
        #expect(prefix + Capture.bodyAfterFrontmatter(content) == content)
    }

    @Test func handlesNoFrontmatterAndUnclosedFences() {
        #expect(Capture.frontmatterPrefix("Hello\n") == "")
        #expect(Capture.bodyAfterFrontmatter("Hello\n") == "Hello\n")
        #expect(Capture.frontmatterPrefix("---\nnot closed\n") == "")
        #expect(Capture.bodyAfterFrontmatter("---\nnot closed\n") == "---\nnot closed\n")
    }

    @Test func handlesCRLFAndDotsClosingFence() {
        let content = "---\r\ntitle: x\r\n...\r\nBody\r\n"
        #expect(Capture.frontmatterPrefix(content) == "---\r\ntitle: x\r\n...\r\n")
        #expect(Capture.bodyAfterFrontmatter(content) == "Body\r\n")
    }
}
