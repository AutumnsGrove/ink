import Foundation
import Testing
@testable import InkyLettersCore

@Suite struct NoteRestoreTests {
    @Test func keepsALocalCopyOnlyWhenTodayIsNotInHistory() {
        #expect(NoteRestore.mustPreserveLocalCopy(currentLocal: "head\n", serverHead: "head\n", restored: "old\n") == false)
        #expect(NoteRestore.mustPreserveLocalCopy(currentLocal: "old\n", serverHead: "head\n", restored: "old\n") == false)
        #expect(NoteRestore.mustPreserveLocalCopy(currentLocal: "unsent\n", serverHead: "head\n", restored: "old\n") == true)
        #expect(NoteRestore.mustPreserveLocalCopy(currentLocal: "unsent\n", serverHead: nil, restored: "old\n") == true)
        #expect(NoteRestore.mustPreserveLocalCopy(currentLocal: "old\n", serverHead: nil, restored: "old\n") == false)
    }
}

@Suite struct HistoryEndpointTests {
    @Test func escapesEachSegmentLikeEncodeURIComponent() {
        #expect(HistoryEndpoint.noteHref("Notes/On small tools.md") == "Notes/On%20small%20tools.md")
        #expect(HistoryEndpoint.noteHref("Journal/2026/2026-12-26.md") == "Journal/2026/2026-12-26.md")
        #expect(HistoryEndpoint.noteHref("café/a(b).md") == "caf%C3%A9/a(b).md")
        #expect(
            HistoryEndpoint.versionsURL(server: "https://box.ts.net/ink/", path: "Notes/A b.md")?.absoluteString
                == "https://box.ts.net/ink/api/versions/Notes/A%20b.md"
        )
        #expect(
            HistoryEndpoint.contentURL(server: "https://box.ts.net/ink", hash: "abc123")?.absoluteString
                == "https://box.ts.net/ink/api/contents/abc123"
        )
    }

    @Test func decodesVersionRows() throws {
        let json = #"{"versions":[{"id":4,"hash":"h4","size":12,"ts":1700000000000,"device":"dev-1","kind":"update","parent_hash":"h3"}]}"#
        let wrapper = try JSONDecoder().decode(Wrapper.self, from: Data(json.utf8))
        #expect(wrapper.versions == [
            VersionRow(id: 4, hash: "h4", size: 12, ts: 1_700_000_000_000, device: "dev-1", kind: "update", parentHash: "h3"),
        ])
    }

    private struct Wrapper: Decodable { let versions: [VersionRow] }
}

@Suite struct VersionHistoryTests {
    @Test func firstVersionIsAllAdditions() {
        let diff = VersionHistory.diff(previous: nil, current: "one\ntwo\n")
        #expect(diff == [
            .init(mark: .add, text: "one"),
            .init(mark: .add, text: "two"),
        ])
        #expect(VersionHistory.diffCounts(diff) == (2, 0))
        #expect(VersionHistory.summary(kind: "create", added: 2, removed: 0) == "First version")
    }

    @Test func lineEditsShowDelAddAndContext() {
        let before = "alpha\nbeta\ngamma\n"
        let after = "alpha\nBETA\ngamma\n"
        let diff = VersionHistory.diff(previous: before, current: after)
        #expect(diff == [
            .init(mark: .eq, text: "alpha"),
            .init(mark: .del, text: "beta"),
            .init(mark: .add, text: "BETA"),
            .init(mark: .eq, text: "gamma"),
        ])
        let counts = VersionHistory.diffCounts(diff)
        #expect(counts.added == 1)
        #expect(counts.removed == 1)
        #expect(VersionHistory.summary(kind: "update", added: counts.added, removed: counts.removed) == "+1 −1 lines")
        #expect(VersionHistory.summary(kind: "update", added: 2, removed: 1) == "+2 −1 lines")
        #expect(VersionHistory.summary(kind: "update", added: 0, removed: 0) == "No line changes")
        #expect(VersionHistory.summary(kind: "move", added: 0, removed: 0) == "Moved in the vault")
    }

    @Test func longUnchangedRunsCollapseToAnEllipsisWithContext() {
        let before = (1...12).map { "line \($0)" }.joined(separator: "\n") + "\n"
        let after = before.replacingOccurrences(of: "line 12", with: "line twelve")
        let diff = VersionHistory.diff(previous: before, current: after)
        let marks = diff.map(\.mark)
        #expect(marks.contains(.gap))
        // Before the change: an ellipsis then 3 lines of context (lines 9, 10, 11), then del + add.
        let gapIndex = marks.firstIndex(of: .gap)!
        #expect(diff[gapIndex].text == "")
        #expect(Array(diff[(gapIndex + 1)...].prefix(3)).map(\.text) == ["line 9", "line 10", "line 11"])
        #expect(Array(diff.suffix(2)) == [
            .init(mark: .del, text: "line 12"),
            .init(mark: .add, text: "line twelve"),
        ])
    }

    @Test func identicalTextHasNoLineChanges() {
        #expect(VersionHistory.diff(previous: "same\n", current: "same\n") == [])
    }

    @Test func labelsMatchTheWeb() {
        #expect(VersionHistory.kindLabel("create") == "Created")
        #expect(VersionHistory.kindLabel("update") == "Edited")
        #expect(VersionHistory.kindLabel("restore") == "Restored")
        #expect(VersionHistory.kindLabel("move") == "Moved")
        #expect(VersionHistory.kindLabel("delete") == "Deleted")
        #expect(VersionHistory.kindLabel("append") == "Captured")
        #expect(VersionHistory.kindLabel("other") == "other")
        #expect(VersionHistory.deviceLabel("", selfId: "d1", selfName: "MacBook Air") == "Unknown device")
        #expect(VersionHistory.deviceLabel("d1", selfId: "d1", selfName: "MacBook Air") == "MacBook Air")
        #expect(VersionHistory.deviceLabel("fs", selfId: "d1", selfName: "MacBook Air") == "Changed on disk")
        #expect(VersionHistory.deviceLabel("import", selfId: "d1", selfName: "MacBook Air") == "Imported")
        #expect(VersionHistory.deviceLabel("rename", selfId: "d1", selfName: "MacBook Air") == "Renamed links")
        #expect(VersionHistory.deviceLabel("reindex", selfId: "d1", selfName: "MacBook Air") == "Reindexed")
        #expect(VersionHistory.deviceLabel("other-id", selfId: "d1", selfName: "MacBook Air") == "Another device")
    }

    @Test func shortDatesUseLocalCalendarDays() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone.current
        func stamp(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) -> Int64 {
            let components = DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)
            return Int64(calendar.date(from: components)!.timeIntervalSince1970 * 1000)
        }
        let now = stamp(2027, 1, 2, 12, 0)
        #expect(VersionHistory.formatWhen(tsMs: stamp(2027, 1, 2, 9, 41), nowMs: now) == "Today 09:41")
        #expect(VersionHistory.formatWhen(tsMs: stamp(2027, 1, 1, 18, 2), nowMs: now) == "Yesterday 18:02")
        #expect(VersionHistory.formatWhen(tsMs: stamp(2026, 12, 2, 10, 0), nowMs: now) == "Dec 2, 2026")
        let later = stamp(2027, 1, 20, 8, 0)
        #expect(VersionHistory.formatWhen(tsMs: stamp(2027, 1, 2, 9, 41), nowMs: later) == "Jan 2")
    }
}

@Suite struct MoveIntentTests {
    private func tempDir(_ prefix: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func writesOneReadableIntentPerMoveUnderMoves() throws {
        let dir = try tempDir("ink-agent")
        defer { try? FileManager.default.removeItem(at: dir) }
        let first = try MoveIntents.write(
            from: "Notes/On small tools.md",
            to: "Inbox/On small tools.md",
            agentDir: dir,
            at: 1_700_000_000_000
        )
        let second = try MoveIntents.write(
            from: "A.md",
            to: "B.md",
            agentDir: dir,
            at: 1_700_000_000_001
        )
        #expect(first != second)
        #expect(first.deletingLastPathComponent().lastPathComponent == "moves")
        #expect(first.lastPathComponent.hasPrefix("1700000000000-"))
        let data = try Data(contentsOf: first)
        let decoded = try JSONDecoder().decode(MoveIntent.self, from: data)
        #expect(decoded == MoveIntent(from: "Notes/On small tools.md", to: "Inbox/On small tools.md", at: 1_700_000_000_000))
        MoveIntents.remove(first)
        #expect(!FileManager.default.fileExists(atPath: first.path))
        #expect(FileManager.default.fileExists(atPath: second.path))
    }

    @Test func readsServerAndIdentityFromTheAgentFiles() throws {
        let dir = try tempDir("ink-agent")
        defer { try? FileManager.default.removeItem(at: dir) }
        try #"{"server":"https://box.ts.net/ink","folder":"/tmp/v"}"#.write(
            to: dir.appendingPathComponent("config.json"), atomically: true, encoding: .utf8
        )
        try #"{"state":"synced","server":"https://box.ts.net/ink","device_name":"MacBook Air"}"#.write(
            to: dir.appendingPathComponent("status.json"), atomically: true, encoding: .utf8
        )
        try #"{"device_id":"dev-1","device_name":"MacBook Air","cursor":4}"#.write(
            to: dir.appendingPathComponent("state.json"), atomically: true, encoding: .utf8
        )
        #expect(AgentDirectory.serverURL(in: dir) == "https://box.ts.net/ink")
        #expect(AgentDirectory.identity(in: dir) == AgentIdentity(id: "dev-1", name: "MacBook Air"))
    }
}

private final class StubProtocol: URLProtocol {
    static var handler: ((URLRequest) -> (Int, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let (status, data) = StubProtocol.handler?(request) ?? (500, Data())
        let response = HTTPURLResponse(
            url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@Suite(.serialized) struct HistoryClientTests {
    private func session() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubProtocol.self]
        return URLSession(configuration: config)
    }

    @Test func fetchesVersionsAndContentFromTheServer() async throws {
        defer { StubProtocol.handler = nil }
        var seen: [String] = []
        StubProtocol.handler = { request in
            seen.append(request.url!.absoluteString)
            if request.url!.absoluteString.hasSuffix("/api/versions/Notes/A%20b.md") {
                return (200, Data(#"{"versions":[{"id":1,"hash":"h1","size":3,"ts":10,"device":"d","kind":"create"}]}"#.utf8))
            }
            if request.url!.absoluteString.hasSuffix("/api/contents/h1") {
                return (200, Data("one\n".utf8))
            }
            return (404, Data(#"{"error":{"code":"not_found","message":"no"}}"#.utf8))
        }
        let client = HistoryClient(server: "https://box.ts.net/ink/", session: session())
        let rows = try await client.versions(path: "Notes/A b.md")
        #expect(rows.map(\.id) == [1])
        #expect(rows[0].parentHash == nil)
        let body = try await client.content(hash: "h1")
        #expect(body == "one\n")
        #expect(seen == [
            "https://box.ts.net/ink/api/versions/Notes/A%20b.md",
            "https://box.ts.net/ink/api/contents/h1",
        ])
    }

    @Test func reportsAnErrorStatus() async {
        defer { StubProtocol.handler = nil }
        StubProtocol.handler = { _ in (500, Data()) }
        let client = HistoryClient(server: "https://box.ts.net/ink", session: session())
        await #expect(throws: HistoryError.badResponse(500)) {
            _ = try await client.versions(path: "A.md")
        }
    }
}
