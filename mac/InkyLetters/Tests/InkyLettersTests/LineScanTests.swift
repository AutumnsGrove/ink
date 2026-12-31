import Testing

@testable import InkyLettersCore

/// The parsers skip lines at byte level; these pin the edges that shortcut could get wrong.
@Suite struct LineScanTests {
    @Test func happyFindsTagsAndLinksAcrossEveryLineEnding() {
        let text = "#one [[A]]\r\n#two [[B]]\r#three [[C]]\n#four [d](e.md)"
        #expect(TagParser.tags(in: text) == ["one", "two", "three", "four"])
        #expect(VaultLinks.parse(text).links.map(\.raw) == ["A", "B", "C", "e.md"])
    }

    @Test func badSkipsFencedLinesIndentedUpToThreeSpaces() {
        let text = "   ```\n#no [[No]]\n   ```\n    ```\n#yes [[Yes]]\n~~~~\n#no\n~~~\n#no [[No]]\n~~~~\n#after"
        #expect(TagParser.tags(in: text) == ["yes", "after"])
        #expect(VaultLinks.parse(text).links.map(\.raw) == ["Yes"])
    }

    @Test func sadToleratesEmptyUnclosedAndNonAsciiInput() {
        #expect(TagParser.tags(in: "") == [])
        #expect(VaultLinks.parse("").links.isEmpty)
        #expect(TagParser.tags(in: "---\ntags: a") == [])
        #expect(TagParser.tags(in: "café #été 🌿 #naïve/ünder") == ["été", "naïve/ünder"])
        #expect(VaultLinks.parse("[[Überblick 🌿|x]]").links.map(\.raw) == ["Überblick 🌿"])
        #expect(TagParser.tags(in: "#\u{301}x [\u{301}[y]]") == [])
    }

    @Test func happyReadsFrontmatterBeforeTheBody() {
        let text = "---\r\ntags: [a, b]\r\naliases:\r\n  - Other\r\n...\r\n#c"
        #expect(TagParser.tags(in: text) == ["a", "b", "c"])
        #expect(VaultLinks.parse(text).aliases == ["Other"])
    }
}

@Suite struct ParallelTests {
    @Test func happyKeepsInputOrder() {
        let inputs = Array(0..<5_000)
        #expect(Parallel.map(inputs) { $0 * 2 } == inputs.map { $0 * 2 })
    }

    @Test func sadHandlesNothingAndOne() {
        #expect(Parallel.map([Int]()) { $0 }.isEmpty)
        #expect(Parallel.map([7]) { $0 } == [7])
    }
}
