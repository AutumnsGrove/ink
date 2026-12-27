import Foundation
import Testing
@testable import InkyLettersCore

private func makeVault() throws -> URL {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("inky-reader-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    return root
}

private func write(_ root: URL, _ path: String, _ content: String) throws {
    let url = root.appendingPathComponent(path)
    try FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(),
        withIntermediateDirectories: true
    )
    try content.write(to: url, atomically: true, encoding: .utf8)
}

@Suite struct VaultReaderTests {
    @Test func listsMarkdownNotesSortedAndSkipsHiddenAndAppFolder() throws {
        let root = try makeVault()
        defer { try? FileManager.default.removeItem(at: root) }
        try write(root, "Journal/2026/a.md", "# A")
        try write(root, "Inbox/todo.md", "todo")
        try write(root, "top.md", "top")
        try write(root, ".obsidian/plugins/secret.md", "hidden")
        try write(root, ".hidden.md", "hidden")
        try write(root, "_ink/settings.md", "app settings")
        try write(root, "Journal/photo.png", "png")

        let notes = try VaultReader(root: root).listNotes()
        #expect(notes.map(\.path) == ["Inbox/todo.md", "Journal/2026/a.md", "top.md"])
        #expect(notes.map(\.title) == ["todo", "a", "top"])
        #expect(notes.map(\.folder) == ["Inbox", "Journal/2026", "(top level)"])
    }

    @Test func readsNoteAndRejectsInvalidPaths() throws {
        let root = try makeVault()
        defer { try? FileManager.default.removeItem(at: root) }
        try write(root, "Inbox/todo.md", "hello\n")
        let reader = VaultReader(root: root)
        #expect(try reader.readNote(path: "Inbox/todo.md") == "hello\n")
        #expect(throws: VaultError.invalidPath("../outside.md")) {
            try reader.readNote(path: "../outside.md")
        }
        #expect(throws: VaultError.notFound("missing.md")) {
            try reader.readNote(path: "missing.md")
        }
    }

    @Test func missingVaultIsEmpty() throws {
        let reader = VaultReader(root: URL(fileURLWithPath: "/nonexistent-inky-vault"))
        #expect(try reader.listNotes().isEmpty)
    }

    @Test func filtersNotesByTitleOrPath() {
        let notes = [
            NoteSummary(path: "Journal/2026/Jane.md", title: "Jane", folder: "Journal/2026", modifiedAt: .distantPast),
            NoteSummary(path: "Inbox/café notes.md", title: "café notes", folder: "Inbox", modifiedAt: .distantPast),
        ]
        #expect(VaultReader.filter(notes, query: "  ").count == 2)
        #expect(VaultReader.filter(notes, query: "jANE").map(\.path) == ["Journal/2026/Jane.md"])
        #expect(VaultReader.filter(notes, query: "CAFE").map(\.path) == ["Inbox/café notes.md"])
        #expect(VaultReader.filter(notes, query: "inbox").map(\.path) == ["Inbox/café notes.md"])
        #expect(VaultReader.filter(notes, query: "nothing").isEmpty)
    }

    @Test func agentStatusSummaries() {
        #expect(AgentStatus(state: "synced").summary == "Synced")
        #expect(AgentStatus(state: "uploading", uploading: 3).summary == "Uploading 3")
        #expect(AgentStatus(state: "downloading", downloading: 2).summary == "Downloading 2")
        #expect(AgentStatus(state: "synced", conflicts: 1).summary == "1 conflict")
        #expect(AgentStatus(state: "synced", conflicts: 1).isWarning)
        #expect(AgentStatus(state: "paused", paused: true).summary == "Paused")
        #expect(AgentStatus(state: "error", last_error: "offline").summary == "Retrying")
        #expect(AgentStatus(state: "error").isWarning)
        #expect(AgentStatus(state: "starting").summary == "Syncing")
    }

    @Test func decodesAgentJSONAndHandlesMissingFile() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("inky-status-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("status.json")
        let json = """
        {"state":"synced","message":"","uploading":0,"downloading":0,"conflicts":2,
         "last_sync_at":1798260258652,"paused":false,"folder":"/Users/mini/InkVault",
         "server":"https://example.test:8902","device_name":"Mini"}
        """
        try json.write(to: url, atomically: true, encoding: .utf8)
        let status = AgentStatus.load(from: url)
        #expect(status?.state == "synced")
        #expect(status?.conflicts == 2)
        #expect(status?.summary == "2 conflicts")
        #expect(AgentStatus.load(from: dir.appendingPathComponent("missing.json")) == nil)
    }
}
