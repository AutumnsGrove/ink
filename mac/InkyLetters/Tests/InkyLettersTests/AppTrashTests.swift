import Foundation
import Testing
@testable import InkyLettersCore

private func makeTemp(_ prefix: String) throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

@Suite struct VaultMoveTests {
    @Test func movesANoteIntoAFolderWithoutTouchingItsBytes() throws {
        let root = try makeTemp("ink-move")
        defer { try? FileManager.default.removeItem(at: root) }
        let writer = VaultWriter(root: root)
        try writer.create(path: "Notes/On small tools.md", content: "Words [[Link]]\n")
        try writer.move(from: "Notes/On small tools.md", to: "Inbox/The quiet tools.md")
        let reader = VaultReader(root: root)
        #expect(try reader.readNote(path: "Inbox/The quiet tools.md") == "Words [[Link]]\n")
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("Notes/On small tools.md").path))
    }

    @Test func refusesToOverwriteAnExistingDestination() throws {
        let root = try makeTemp("ink-move")
        defer { try? FileManager.default.removeItem(at: root) }
        let writer = VaultWriter(root: root)
        try writer.create(path: "A.md", content: "A\n")
        try writer.create(path: "B.md", content: "B\n")
        #expect(throws: WriterError.exists("B.md")) {
            try writer.move(from: "A.md", to: "B.md")
        }
        #expect(try VaultReader(root: root).readNote(path: "A.md") == "A\n")
        #expect(try VaultReader(root: root).readNote(path: "B.md") == "B\n")
    }

    @Test func allowsACaseOnlyRename() throws {
        let root = try makeTemp("ink-move")
        defer { try? FileManager.default.removeItem(at: root) }
        let writer = VaultWriter(root: root)
        try writer.create(path: "Notes/on small tools.md", content: "Words\n")
        try writer.move(from: "Notes/on small tools.md", to: "Notes/On Small Tools.md")
        #expect(try VaultReader(root: root).readNote(path: "Notes/On Small Tools.md") == "Words\n")
        let names = try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("Notes").path)
        #expect(names == ["On Small Tools.md"])
    }

    @Test func refusesToMoveAMissingNote() throws {
        let root = try makeTemp("ink-move")
        defer { try? FileManager.default.removeItem(at: root) }
        let writer = VaultWriter(root: root)
        #expect(throws: (any Error).self) {
            try writer.move(from: "Missing.md", to: "Other.md")
        }
    }
}

@Suite struct AppTrashTests {
    @Test func deleteMovesTheFileToTheTrashAndUndoPutsItBack() throws {
        let vault = try makeTemp("ink-vault")
        let trashRoot = try makeTemp("ink-trash")
        defer {
            try? FileManager.default.removeItem(at: vault)
            try? FileManager.default.removeItem(at: trashRoot)
        }
        let writer = VaultWriter(root: vault)
        try writer.create(path: "Notes/On small tools.md", content: "Words\n")
        let trash = AppTrash(vault: vault, trash: trashRoot)
        let trashed = try trash.move(path: "Notes/On small tools.md")
        #expect(trashed == "Notes/On small tools.md")
        #expect(!FileManager.default.fileExists(atPath: vault.appendingPathComponent("Notes/On small tools.md").path))
        #expect(try VaultReader(root: trashRoot).readNote(path: "Notes/On small tools.md") == "Words\n")
        #expect(trash.hasCopy("Notes/On small tools.md"))

        try trash.restore(path: "Notes/On small tools.md", trashed: trashed)
        #expect(try VaultReader(root: vault).readNote(path: "Notes/On small tools.md") == "Words\n")
        #expect(!trash.hasCopy("Notes/On small tools.md"))
    }

    @Test func aSecondDeleteOfTheSamePathGetsItsOwnTrashName() throws {
        let vault = try makeTemp("ink-vault")
        let trashRoot = try makeTemp("ink-trash")
        defer {
            try? FileManager.default.removeItem(at: vault)
            try? FileManager.default.removeItem(at: trashRoot)
        }
        let writer = VaultWriter(root: vault)
        try writer.create(path: "A.md", content: "first\n")
        let trash = AppTrash(vault: vault, trash: trashRoot)
        let first = try trash.move(path: "A.md")
        #expect(first == "A.md")
        try writer.create(path: "A.md", content: "second\n")
        let second = try trash.move(path: "A.md")
        #expect(second == "A 2.md")
        #expect(try VaultReader(root: trashRoot).readNote(path: "A.md") == "first\n")
        #expect(try VaultReader(root: trashRoot).readNote(path: "A 2.md") == "second\n")
    }

    @Test func restoreRefusesWhenSomethingTakesThePathAndRecreatesTheFolder() throws {
        let vault = try makeTemp("ink-vault")
        let trashRoot = try makeTemp("ink-trash")
        defer {
            try? FileManager.default.removeItem(at: vault)
            try? FileManager.default.removeItem(at: trashRoot)
        }
        let writer = VaultWriter(root: vault)
        try writer.create(path: "Notes/A.md", content: "mine\n")
        let trash = AppTrash(vault: vault, trash: trashRoot)
        let trashed = try trash.move(path: "Notes/A.md")
        try FileManager.default.removeItem(at: vault.appendingPathComponent("Notes"))
        try trash.restore(path: "Notes/A.md", trashed: trashed)
        #expect(try VaultReader(root: vault).readNote(path: "Notes/A.md") == "mine\n")

        let again = try trash.move(path: "Notes/A.md")
        try writer.create(path: "Notes/A.md", content: "new note\n")
        #expect(throws: WriterError.exists("Notes/A.md")) {
            try trash.restore(path: "Notes/A.md", trashed: again)
        }
        #expect(try VaultReader(root: vault).readNote(path: "Notes/A.md") == "new note\n")
    }

    @Test func refusesPathsOutsideTheVaultShape() throws {
        let vault = try makeTemp("ink-vault")
        let trashRoot = try makeTemp("ink-trash")
        defer {
            try? FileManager.default.removeItem(at: vault)
            try? FileManager.default.removeItem(at: trashRoot)
        }
        let trash = AppTrash(vault: vault, trash: trashRoot)
        #expect(throws: WriterError.invalidPath("../Escape.md")) {
            _ = try trash.move(path: "../Escape.md")
        }
        #expect(throws: WriterError.invalidPath("Notes/A.txt")) {
            _ = try trash.move(path: "Notes/A.txt")
        }
    }
}
