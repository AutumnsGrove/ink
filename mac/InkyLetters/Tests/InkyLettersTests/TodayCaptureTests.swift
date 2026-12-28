import Foundation
import Testing
@testable import InkyLettersCore

private func instant(_ iso: String) -> Date {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime]
    return formatter.date(from: iso)!
}

@Suite struct DailyTests {
    @Test func computesTodayInTheHomeZoneWithTheCaptureClock() {
        let got = Daily.computeToday(now: instant("2026-12-21T14:02:00Z"), zone: "America/New_York", dayStart: 0)
        #expect(got == TodayInfo(
            date: "2026-12-21",
            path: "Journal/2026/2026-12-21.md",
            time: "09:02",
            zone: "America/New_York",
            dayStart: 0
        ))
    }

    @Test func opensThePreviousDayBeforeA3amOr4amDayStart() {
        let before = Daily.computeToday(now: instant("2026-12-21T07:30:00Z"), zone: "America/New_York", dayStart: 3)
        #expect(before.date == "2026-12-20")
        #expect(before.path == "Journal/2026/2026-12-20.md")
        #expect(before.time == "02:30")
        #expect(Daily.computeToday(now: instant("2026-12-21T08:00:00Z"), zone: "America/New_York", dayStart: 3).date == "2026-12-21")
        #expect(Daily.computeToday(now: instant("2026-12-21T08:59:00Z"), zone: "America/New_York", dayStart: 4).date == "2026-12-20")
        #expect(Daily.computeToday(now: instant("2026-12-21T09:00:00Z"), zone: "America/New_York", dayStart: 4).date == "2026-12-21")
    }

    @Test func handlesTheSpringAndAutumnClockChanges() {
        let springBefore = Daily.computeToday(now: instant("2026-03-08T06:30:00Z"), zone: "America/New_York", dayStart: 3)
        #expect(springBefore.date == "2026-03-07")
        #expect(springBefore.time == "01:30")
        let springAfter = Daily.computeToday(now: instant("2026-03-08T07:30:00Z"), zone: "America/New_York", dayStart: 3)
        #expect(springAfter.date == "2026-03-08")
        #expect(springAfter.time == "03:30")
        let fallOne = Daily.computeToday(now: instant("2026-11-01T05:30:00Z"), zone: "America/New_York", dayStart: 3)
        #expect(fallOne.date == "2026-10-31")
        #expect(fallOne.time == "01:30")
        let fallTwo = Daily.computeToday(now: instant("2026-11-01T06:30:00Z"), zone: "America/New_York", dayStart: 3)
        #expect(fallTwo.date == "2026-10-31")
        #expect(fallTwo.time == "01:30")
        let fallAfter = Daily.computeToday(now: instant("2026-11-01T08:30:00Z"), zone: "America/New_York", dayStart: 3)
        #expect(fallAfter.date == "2026-11-01")
        #expect(fallAfter.time == "03:30")
    }

    @Test func crossesTheYearBoundaryWithTheLogicalDay() {
        let got = Daily.computeToday(now: instant("2027-01-01T03:30:00Z"), zone: "America/New_York", dayStart: 3)
        #expect(got.date == "2026-12-31")
        #expect(got.path == "Journal/2026/2026-12-31.md")
        #expect(got.time == "22:30")
    }

    @Test func movesToTheNextDayWhenTheZoneChangesAtTheSameInstant() {
        #expect(Daily.computeToday(now: instant("2026-12-21T02:30:00Z"), zone: "America/New_York", dayStart: 0).date == "2026-12-20")
        #expect(Daily.computeToday(now: instant("2026-12-21T02:30:00Z"), zone: "UTC", dayStart: 0).date == "2026-12-21")
    }

    @Test func fallsBackForABadZoneOrDayStart() {
        let got = Daily.computeToday(now: instant("2026-12-21T14:02:00Z"), zone: "Atlantis/Lost", dayStart: 9)
        #expect(got.zone == "America/New_York")
        #expect(got.dayStart == 0)
        #expect(got.date == "2026-12-21")
    }

    @Test func acceptsTheValidDayStartsOnly() {
        for start in [0, 3, 4] {
            #expect(Daily.computeToday(now: instant("2026-12-21T14:02:00Z"), zone: "UTC", dayStart: start).dayStart == start)
        }
        for start in [1, 2, 5, -1] {
            #expect(Daily.computeToday(now: instant("2026-12-21T14:02:00Z"), zone: "UTC", dayStart: start).dayStart == 0)
        }
    }

    @Test func parsesSettingsFromTheFrontmatter() {
        let content = """
        ---
        timezone: "America/Chicago"
        day_start: 3
        ---

        # Settings
        """
        let settings = DailySettings.parse(content)
        #expect(settings.timezone == "America/Chicago")
        #expect(settings.dayStart == 3)
    }

    @Test func ignoresInvalidSettingsAndMissingFrontmatter() {
        let bad = """
        ---
        timezone: Atlantis/Lost
        day_start: 9
        ---
        """
        #expect(DailySettings.parse(bad) == DailySettings(timezone: DailySettings.defaultZone, dayStart: DailySettings.defaultDayStart))
        #expect(DailySettings.parse("# no frontmatter\ntimezone: UTC") == DailySettings())
        let unquoted = "---\ntimezone: 'UTC'\nday_start: 4\n---\n"
        #expect(DailySettings.parse(unquoted) == DailySettings(timezone: "UTC", dayStart: 4))
    }

    @Test func loadsSettingsFromTheVaultFile() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ink-today-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let ink = root.appendingPathComponent("_ink", isDirectory: true)
        try FileManager.default.createDirectory(at: ink, withIntermediateDirectories: true)
        try "---\ntimezone: UTC\nday_start: 4\n---\n".write(
            to: ink.appendingPathComponent("settings.md"),
            atomically: true,
            encoding: .utf8
        )
        let reader = VaultReader(root: root)
        #expect(Daily.loadSettings(using: reader) == DailySettings(timezone: "UTC", dayStart: 4))
        let missing = VaultReader(root: root.appendingPathComponent("nowhere"))
        #expect(Daily.loadSettings(using: missing) == DailySettings())
    }

    @Test func buildsJournalPathsAndParsesThemBack() {
        #expect(Daily.dailyPath("2026-03-08") == "Journal/2026/2026-03-08.md")
        #expect(Daily.date(fromDailyPath: "Journal/2026/2026-03-08.md") == "2026-03-08")
        #expect(Daily.date(fromDailyPath: "Journal/2026/notes.md") == nil)
        #expect(Daily.date(fromDailyPath: "Inbox/Journal/2026/2026-03-08.md") == nil)
    }

    @Test func movesCalendarDaysAcrossMonthsYearsAndDST() {
        #expect(Daily.addDays("2026-12-31", 1) == "2027-01-01")
        #expect(Daily.addDays("2026-03-01", -1) == "2026-02-28")
        #expect(Daily.addDays("2026-03-08", 1) == "2026-03-09")
        #expect(Daily.addDays("2024-02-28", 1) == "2024-02-29")
    }

    @Test func formatsTheDayAndMonthHeadings() {
        #expect(Daily.formatDayHeading("2026-12-21") == "Monday, 21 December")
        #expect(Daily.monthHeading(year: 2026, month: 12) == "December 2026")
    }

    @Test func laysOutAMonthCalendarAsMondayFirstWeeks() {
        let cells = Daily.monthCalendar(year: 2026, month: 12)
        #expect(cells[0] == CalendarCell(date: nil, day: nil))
        #expect(cells[1] == CalendarCell(date: "2026-12-01", day: 1))
        #expect(cells.count % 7 == 0)
        #expect(cells.filter { $0.date != nil }.count == 31)
        #expect(cells.first { $0.date == "2026-12-31" }?.day == 31)
    }

    @Test func collectsTheJournalDatesFromTheNoteList() {
        let notes = [
            NoteSummary(path: "Journal/2026/2026-12-26.md", title: "2026-12-26", folder: "Journal/2026", modifiedAt: .distantPast),
            NoteSummary(path: "Journal/2025/2025-12-26.md", title: "2025-12-26", folder: "Journal/2025", modifiedAt: .distantPast),
            NoteSummary(path: "Journal/2026/2026-12-26 (conflict).md", title: "x", folder: "Journal/2026", modifiedAt: .distantPast),
            NoteSummary(path: "Inbox/2026-12-26.md", title: "2026-12-26", folder: "Inbox", modifiedAt: .distantPast),
        ]
        #expect(Daily.journalDates(from: notes) == ["2026-12-26", "2025-12-26"])
    }
}

@Suite struct CaptureTests {
    @Test func formatsATodayLineAndIndentsContinuationLines() {
        #expect(Capture.captureEntry("Bread tonight", time: "09:57") == "- 09:57 Bread tonight\n")
        #expect(
            Capture.captureEntry("First line\nsecond line\n\nfourth", time: "09:57")
                == "- 09:57 First line\n  second line\n\n  fourth\n"
        )
    }

    @Test func logsACapturedNoteWithAWikilink() {
        #expect(Capture.logEntry(title: "Bread tonight", time: "09:57") == "- 09:57 Captured [[Bread tonight]]\n")
    }

    @Test func addsASeparatingNewlineOnlyWhenTheHeadNeedsOne() {
        let entry = "- 09:57 hi\n"
        #expect(Capture.appendBlock(existing: nil, entry: entry) == "- 09:57 hi\n")
        #expect(Capture.appendBlock(existing: "", entry: entry) == "- 09:57 hi\n")
        #expect(Capture.appendBlock(existing: "body\n", entry: entry) == "- 09:57 hi\n")
        #expect(Capture.appendBlock(existing: "body", entry: entry) == "\n- 09:57 hi\n")
    }

    @Test func parsesCapturedLinesBackOutOfADailyNote() {
        let content = [
            "# 2026-12-21",
            "",
            "- 07:48 Checked the starter",
            "- 09:57 A thought",
            "  with a second line",
            "Ordinary prose.",
            "- 11:20 [[Slow software]]",
            "",
        ].joined(separator: "\n")
        #expect(Capture.parseCaptureEntries(content) == [
            .init(time: "07:48", text: "Checked the starter"),
            .init(time: "09:57", text: "A thought with a second line"),
            .init(time: "11:20", text: "[[Slow software]]"),
        ])
    }

    @Test func skipsFrontmatterAndKeepsParagraphBreaksInACaptureEntry() {
        let content = "---\ntags: [journal]\n---\n- 09:15 First\n  second\n\n  third\nnot a capture\n- 10:00 Last\n"
        #expect(Capture.parseCaptureEntries(content) == [
            .init(time: "09:15", text: "First second  third"),
            .init(time: "10:00", text: "Last"),
        ])
    }

    @Test func trimsTheCaptureBodyAndEndsItWithOneNewline() {
        #expect(Capture.captureBody("  A thought  \n\n") == "A thought\n")
    }

    @Test func tagsAFleetingNoteInFrontmatterAboveTheBody() {
        #expect(
            Capture.fleetingBody("A fleeting thought")
                == "---\ntags:\n  - fleeting\n---\n\nA fleeting thought\n"
        )
    }

    @Test func derivesTheTitleFromTheFirstSixWordsOfTheFirstLine() {
        #expect(Capture.deriveTitle("# Slow software for a quiet morning\nmore words") == "Slow software for a quiet morning")
        #expect(Capture.deriveTitle("- [ ] Call Maya about the projector before Friday\nrest") == "Call Maya about the projector before")
        #expect(Capture.deriveTitle("**One** ==two== three four five six seven") == "One two three four five six")
    }

    @Test func turnsSlashesIntoDashesAndFallsBackToUntitled() {
        #expect(Capture.deriveTitle("TCP/IP notes\n") == "TCP-IP notes")
        #expect(Capture.deriveTitle("   \n\n") == "Untitled")
        #expect(Capture.deriveTitle("# \n") == "Untitled")
        #expect(Capture.deriveTitle("..\n") == "Untitled")
    }

    @Test func usesThePickerFolderAndATypedTitle() {
        let got = Capture.captureTarget(titleInput: "Bread tonight", text: "x", folder: "Notes", existingPaths: [])
        #expect(got == .ok(path: "Notes/Bread tonight.md", title: "Bread tonight"))
    }

    @Test func derivesATitleFromTheTextWhenTheFieldIsEmpty() {
        let got = Capture.captureTarget(titleInput: "", text: "Check the starter", folder: "Inbox", existingPaths: [])
        #expect(got == .ok(path: "Inbox/Check the starter.md", title: "Check the starter"))
    }

    @Test func parsesAFolderPathTypedInTheTitleOverridingThePicker() {
        let got = Capture.captureTarget(titleInput: "Ideas/Drafts/New seed", text: "x", folder: "Inbox", existingPaths: [])
        #expect(got == .ok(path: "Ideas/Drafts/New seed.md", title: "New seed"))
    }

    @Test func refusesAnEmptyDottedOrBrokenTitlePath() {
        for bad in ["Ideas//Name", "Ideas/../Name", "/Name", "Ideas/", "A\\B", "line\nbreak"] {
            let got = Capture.captureTarget(titleInput: bad, text: "x", folder: "Inbox", existingPaths: [])
            guard case .failed = got else {
                Issue.record("\(bad) should have been refused, got \(got)")
                continue
            }
        }
        #expect(Capture.captureTarget(titleInput: "Ideas/", text: "x", folder: "Inbox", existingPaths: []) == .failed("A note needs a title."))
        #expect(Capture.captureTarget(titleInput: "A\\B", text: "x", folder: "Inbox", existingPaths: []) == .failed("That title cannot be used."))
        let long = String(repeating: "x", count: 520)
        #expect(Capture.captureTarget(titleInput: long, text: "x", folder: "Inbox", existingPaths: []) == .failed("That title is too long."))
    }

    @Test func addsASuffixWhenTheTitleIsTakenCaseInsensitively() {
        let second = Capture.captureTarget(
            titleInput: "Bread tonight",
            text: "x",
            folder: "Inbox",
            existingPaths: ["Inbox/Bread tonight.md"]
        )
        #expect(second == .ok(path: "Inbox/Bread tonight 2.md", title: "Bread tonight 2"))
        let third = Capture.captureTarget(
            titleInput: "Bread tonight",
            text: "x",
            folder: "Inbox",
            existingPaths: ["Inbox/bread tonight.md", "Inbox/Bread tonight 2.md"]
        )
        #expect(third == .ok(path: "Inbox/Bread tonight 3.md", title: "Bread tonight 3"))
    }

    @Test func normalizesADecomposedUnicodeTitleToNFC() {
        let decomposed = "cafe\u{301} notes"
        let composed = "caf\u{00E9} notes"
        // Swift String == is canonically equivalent, so the guard here is the scalar sequence.
        #expect(!decomposed.unicodeScalars.elementsEqual(decomposed.precomposedStringWithCanonicalMapping.unicodeScalars))

        let got = Capture.captureTarget(titleInput: "", text: decomposed, folder: "Inbox", existingPaths: [])
        guard case .ok(let path, let title) = got else {
            Issue.record("derived capture failed: \(got)")
            return
        }
        #expect(path.unicodeScalars.elementsEqual("Inbox/\(composed).md".unicodeScalars))
        #expect(title.unicodeScalars.elementsEqual(composed.unicodeScalars))

        let typed = Capture.captureTarget(titleInput: decomposed, text: "x", folder: "Inbox", existingPaths: [])
        guard case .ok(let typedPath, let typedTitle) = typed else {
            Issue.record("typed capture failed: \(typed)")
            return
        }
        #expect(typedPath.unicodeScalars.elementsEqual("Inbox/\(composed).md".unicodeScalars))
        #expect(typedTitle.unicodeScalars.elementsEqual(composed.unicodeScalars))
    }

    @Test func derivesAnUntitledPathForTextThatYieldsNoTitle() {
        let got = Capture.captureTarget(titleInput: "", text: "!!", folder: "Inbox", existingPaths: [])
        #expect(got == .ok(path: "Inbox/Untitled.md", title: "Untitled"))
    }

    @Test func dropsTheMdSuffixFromATypedTitle() {
        let got = Capture.captureTarget(titleInput: "Inbox/Bread.md", text: "x", folder: "Notes", existingPaths: [])
        #expect(got == .ok(path: "Inbox/Bread.md", title: "Bread"))
    }

    @Test func bodyAfterFrontmatterReturnsTheBody() {
        let content = "---\ntags: [a]\n---\n\nHello\n"
        #expect(Capture.bodyAfterFrontmatter(content) == "\nHello\n")
        #expect(Capture.bodyAfterFrontmatter("No frontmatter") == "No frontmatter")
    }
}

@Suite struct VaultWriterTests {
    private func makeVault() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ink-vault-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    @Test func appendCreatesTheDailyNoteAndItsFolders() throws {
        let root = try makeVault()
        defer { try? FileManager.default.removeItem(at: root) }
        let writer = VaultWriter(root: root)
        let path = "Journal/2026/2026-12-26.md"
        let first = try writer.append(path: path, entry: Capture.captureEntry("Bread tonight", time: "09:57"))
        #expect(first == "- 09:57 Bread tonight\n")
        let reader = VaultReader(root: root)
        #expect(try reader.readNote(path: path) == "- 09:57 Bread tonight\n")
        #expect(try reader.listNotes().map(\.path) == [path])
    }

    @Test func appendUsesTheSeparatorRuleOnExistingContent() throws {
        let root = try makeVault()
        defer { try? FileManager.default.removeItem(at: root) }
        let writer = VaultWriter(root: root)
        let path = "Journal/2026/2026-12-26.md"
        try writer.writeAtomic(path: path, content: "A body without a newline")
        let content = try writer.append(path: path, entry: Capture.captureEntry("Second", time: "10:15"))
        #expect(content == "A body without a newline\n- 10:15 Second\n")
        let again = try writer.append(path: path, entry: Capture.captureEntry("Third", time: "11:00"))
        #expect(again == "A body without a newline\n- 10:15 Second\n- 11:00 Third\n")
    }

    @Test func createWritesANoteAndRefusesToOverwrite() throws {
        let root = try makeVault()
        defer { try? FileManager.default.removeItem(at: root) }
        let writer = VaultWriter(root: root)
        let path = "Inbox/Bread tonight.md"
        try writer.create(path: path, content: Capture.fleetingBody("Bread tonight"))
        let reader = VaultReader(root: root)
        #expect(try reader.readNote(path: path) == "---\ntags:\n  - fleeting\n---\n\nBread tonight\n")
        #expect(throws: WriterError.exists(path)) {
            try writer.create(path: path, content: "different")
        }
        #expect(try reader.readNote(path: path) == "---\ntags:\n  - fleeting\n---\n\nBread tonight\n")
    }

    @Test func rejectsPathsThatCouldLeaveTheVault() throws {
        let root = try makeVault()
        defer { try? FileManager.default.removeItem(at: root) }
        let writer = VaultWriter(root: root)
        for bad in ["../escape.md", "/absolute.md", "Inbox//name.md", "Inbox/../name.md", "Inbox\\name.md", ""] {
            #expect(throws: WriterError.self) {
                try writer.writeAtomic(path: bad, content: "x")
            }
        }
        #expect(FileManager.default.fileExists(atPath: root.deletingLastPathComponent().appendingPathComponent("escape.md").path) == false)
    }

    @Test func rejectsADecomposedUnicodePath() throws {
        let root = try makeVault()
        defer { try? FileManager.default.removeItem(at: root) }
        let writer = VaultWriter(root: root)
        let decomposed = "Inbox/cafe\u{301}.md"
        #expect(throws: WriterError.invalidPath(decomposed)) {
            try writer.writeAtomic(path: decomposed, content: "x")
        }
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("Inbox").path) == false)
    }

    @Test func leavesNoTempFilesBehindAndWritesWholeBytes() throws {
        let root = try makeVault()
        defer { try? FileManager.default.removeItem(at: root) }
        let writer = VaultWriter(root: root)
        let path = "Inbox/Note.md"
        let content = String(repeating: "Synthetic note line.\n", count: 200)
        try writer.writeAtomic(path: path, content: content)
        let items = try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("Inbox").path)
        #expect(items == ["Note.md"])
        #expect(try VaultReader(root: root).readNote(path: path) == content)
    }

    @Test func writesAFleetingNoteAndLogsItInToday() throws {
        let root = try makeVault()
        defer { try? FileManager.default.removeItem(at: root) }
        let writer = VaultWriter(root: root)
        let existing = ["Journal/2026/2026-12-26.md"]
        let target = Capture.captureTarget(titleInput: "", text: "Call Maya about the projector", folder: "Inbox", existingPaths: existing)
        guard case .ok(let path, let title) = target else {
            Issue.record("captureTarget failed")
            return
        }
        try writer.create(path: path, content: Capture.fleetingBody("Call Maya about the projector"))
        _ = try writer.append(
            path: "Journal/2026/2026-12-26.md",
            entry: Capture.logEntry(title: title, time: "09:57")
        )
        let reader = VaultReader(root: root)
        #expect(try reader.readNote(path: "Journal/2026/2026-12-26.md") == "- 09:57 Captured [[Call Maya about the projector]]\n")
        let notes = try reader.listNotes()
        let fleeting = notes.first { $0.path == path }
        #expect(fleeting?.tags == ["fleeting"])
    }
}
