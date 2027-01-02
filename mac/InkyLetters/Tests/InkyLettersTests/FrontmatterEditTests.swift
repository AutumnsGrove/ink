import Foundation
import Testing
@testable import InkyLettersCore

@Suite struct FrontmatterEditTests {
    @Test func addsTheBlockWhenThereIsNoFrontmatter() {
        #expect(
            FrontmatterEdit.addTag("Hello\n", "fleeting")
                == "---\ntags:\n  - fleeting\n---\nHello\n"
        )
    }

    @Test func addsToAnExistingBlockList() {
        let before = "---\ntitle: On small tools\ntags:\n  - a\n---\nBody\n"
        let want = "---\ntitle: On small tools\ntags:\n  - a\n  - fleeting\n---\nBody\n"
        #expect(FrontmatterEdit.addTag(before, "fleeting") == want)
    }

    @Test func rewritesAnInlineListAsABlockLikeTheWeb() {
        let before = "---\ntags: [a, b]\n---\nBody\n"
        let want = "---\ntags:\n  - a\n  - b\n  - fleeting\n---\nBody\n"
        #expect(FrontmatterEdit.addTag(before, "fleeting") == want)
    }

    @Test func insertsTagsBeforeTheClosingDelimiterAndKeepsEveryOtherLine() {
        let before = "---\ntitle: On small tools\naliases: [Calm]\n---\nBody\n"
        let want = "---\ntitle: On small tools\naliases: [Calm]\ntags:\n  - fleeting\n---\nBody\n"
        #expect(FrontmatterEdit.addTag(before, "fleeting") == want)
    }

    @Test func isANoOpWhenTheTagIsAlreadyThere() {
        let before = "---\ntags:\n  - fleeting\n---\nBody\n"
        #expect(FrontmatterEdit.addTag(before, "fleeting") == before)
        let inline = "---\ntags: [Fleeting]\n---\nBody\n"
        #expect(FrontmatterEdit.addTag(inline, "fleeting") == inline)
    }

    @Test func handlesAnEmptyInlineListAndQuotedItems() {
        #expect(
            FrontmatterEdit.addTag("---\ntags: []\n---\nBody", "fleeting")
                == "---\ntags:\n  - fleeting\n---\nBody"
        )
        let quoted = "---\ntags: [\"two words\", 'other']\n---\nBody\n"
        #expect(
            FrontmatterEdit.addTag(quoted, "fleeting")
                == "---\ntags:\n  - two words\n  - other\n  - fleeting\n---\nBody\n"
        )
        let needsQuote = "---\ntags: [\"a: b\"]\n---\nBody\n"
        #expect(
            FrontmatterEdit.addTag(needsQuote, "fleeting")
                == "---\ntags:\n  - \"a: b\"\n  - fleeting\n---\nBody\n"
        )
    }

    @Test func keepsCRLFEndings() {
        let before = "---\r\ntags: [a]\r\n---\r\nBody\r\n"
        let want = "---\r\ntags:\r\n  - a\r\n  - fleeting\r\n---\r\nBody\r\n"
        #expect(FrontmatterEdit.addTag(before, "fleeting") == want)
    }

    @Test func treatsAnUnclosedBlockAsTextLikeTheWeb() {
        let before = "---\nnot closed\n"
        #expect(
            FrontmatterEdit.addTag(before, "fleeting")
                == "---\ntags:\n  - fleeting\n---\n---\nnot closed\n"
        )
    }

    @Test func normalisesTheTagName() {
        #expect(FrontmatterEdit.addTag("Body", "#Fleeting/") == "---\ntags:\n  - fleeting\n---\nBody")
        #expect(FrontmatterEdit.addTag("Body", "  ") == "Body")
    }
}
