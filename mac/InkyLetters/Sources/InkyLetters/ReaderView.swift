import AppKit
import Combine
import InkyLettersCore
import SwiftUI

enum SidebarTab: String, CaseIterable, Identifiable {
    case recents = "Recents"
    case folders = "Folders"
    case tags = "Tags"

    var id: String { rawValue }
}

/// The editor's quiet save word (D125): `Saving…` while the debounce flushes, `Saved` at rest,
/// `Not saved` while a disk conflict or a write failure holds the draft back.
enum SaveWord {
    case saved
    case saving
    case unsaved

    var label: String {
        switch self {
        case .saved: return "Saved"
        case .saving: return "Saving…"
        case .unsaved: return "Not saved"
        }
    }
}

/// A disk change noticed under a dirty editor, paused until the person picks (D125).
struct DiskConflict: Equatable {
    let missing: Bool
}

/// One transient notice at the bottom of the window (D137): a message and an optional Undo action.
struct ToastNotice {
    let message: String
    let undo: (() -> Void)?
}

/// The vault root's visible name in the capture folder list, matching the web's `folderCrumb` (D96).
func folderLabel(_ folder: String) -> String {
    folder.isEmpty ? topLevelFolderName : folder
}

final class ReaderModel: ObservableObject {
    let reader: VaultReader
    private let index: VaultIndex
    private let trash: AppTrash
    /// Bumped by every applied scan, so a slower background scan never overwrites a newer list.
    private var scanGeneration = 0
    private static let recentsKey = "ink.desktop.recents"
    private static let lastDestinationKey = "ink.desktop.captureDestination"
    private static let draftKey = "ink.desktop.captureDraft"
    /// The web's 500 ms debounce (session.svelte.ts `SAVE_DEBOUNCE_MS`).
    private static let saveDebounce: TimeInterval = 0.5

    private struct StoredDraft: Codable {
        var text: String
        var destination: String
        var alsoLog: Bool
        var title: String?
        var folder: String?
    }

    @Published var notes: [NoteSummary] = []
    @Published var selectedPath: String?
    @Published var content = ""
    @Published var readError: String?
    @Published var loadError: String?
    @Published var query = ""
    @Published var status: AgentStatus?
    @Published var tab: SidebarTab = .recents
    @Published var recents: [NoteRecent] = []
    @Published var recentsShown = NoteRecents.page
    @Published var openFolders: Set<String> = []
    @Published var tagFilter: String?

    @Published var dailyDate: String?
    @Published var dailyContent = ""
    @Published var today: TodayInfo
    @Published var dailySettings: DailySettings
    @Published var dailyDraft = ""
    @Published var dailySave: SaveWord = .saved
    @Published var dailyConflict: DiskConflict?
    @Published var dailyError: String?
    private var dailyBase = ""
    private var dailyPrefix = ""
    private var dailyHasFile = false
    private var dailySaveTask: DispatchWorkItem?

    @Published var editing = false
    @Published var draft = ""
    @Published var linksPanelOpen = false
    @Published var outgoingLinks: [OutgoingLink] = []
    @Published var backlinks: [Backlink] = []
    @Published var linksRevision = 0
    @Published var noteSave: SaveWord = .saved
    @Published var noteConflict: DiskConflict?
    @Published var noteError: String?
    @Published var discardEditsArmed = false
    @Published var noteMenuOpen = false
    @Published var renaming = false
    @Published var renameDraft = ""
    @Published var renameError: String?
    @Published var confirmingDelete = false
    @Published var toast: ToastNotice?
    @Published var historyOpen = false
    @Published var historyPath: String?
    @Published var versions: [VersionRow] = []
    @Published var versionsLoading = false
    @Published var versionsError: String?
    @Published var versionSel: Int?
    @Published var versionDiff: [VersionHistory.DiffLine] = []
    @Published var versionDiffLoading = false
    @Published var restoreAskId: Int?
    @Published var historySelfId = ""
    @Published var historySelfName = "this Mac"
    private var historyTask: Task<Void, Never>?
    private var diffTask: Task<Void, Never>?
    private var noteBase = ""
    private var noteSaveTask: DispatchWorkItem?

    @Published var captureOpen = false
    @Published var captureDestination: CaptureDestination = .today {
        didSet {
            if captureDestination != oldValue {
                UserDefaults.standard.set(captureDestination.rawValue, forKey: Self.lastDestinationKey)
                persistDraft()
            }
        }
    }
    @Published var captureTitle = "" {
        didSet {
            if captureTitle != oldValue {
                discardArmed = false
                persistDraft()
            }
        }
    }
    @Published var captureFolder = "Inbox" {
        didSet {
            if captureFolder != oldValue { persistDraft() }
        }
    }
    @Published var captureText = "" {
        didSet {
            if captureText != oldValue {
                discardArmed = false
                persistDraft()
            }
        }
    }
    @Published var discardArmed = false
    @Published var captureAlsoLog = false {
        didSet {
            if captureAlsoLog != oldValue { persistDraft() }
        }
    }
    @Published var captureError: String?

    private var tick = 0
    private var keyMonitor: Any?
    private var terminateObserver: NSObjectProtocol?
    private var windowCloseObserver: NSObjectProtocol?

    init(reader: VaultReader = VaultReader(root: VaultReader.defaultRoot)) {
        self.reader = reader
        self.index = VaultIndex(
            root: reader.root,
            cacheURL: VaultIndex.defaultCacheURL(for: reader.root),
            build: VaultIndex.currentBuild
        )
        self.trash = AppTrash(vault: reader.root)
        // Last launch's list, so the first frame has notes; `run` checks it against the disk.
        self.notes = index.snapshot()
        self.recents = NoteRecents.decode(UserDefaults.standard.data(forKey: Self.recentsKey))
        let settings = Daily.loadSettings(using: reader)
        self.dailySettings = settings
        self.today = Daily.computeToday(now: Date(), settings: settings)
        let defaults = UserDefaults.standard
        if let raw = defaults.string(forKey: Self.lastDestinationKey),
           let saved = CaptureDestination(rawValue: raw) {
            self.captureDestination = saved
        }
        if let data = defaults.data(forKey: Self.draftKey),
           let draft = try? JSONDecoder().decode(StoredDraft.self, from: data),
           !draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            self.captureText = draft.text
            self.captureAlsoLog = draft.alsoLog
            self.captureTitle = draft.title ?? ""
            self.captureFolder = draft.folder ?? "Inbox"
            if let saved = CaptureDestination(rawValue: draft.destination) {
                self.captureDestination = saved
            }
        }
        terminateObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.saveEverythingOnExit()
        }
        windowCloseObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.saveEverythingOnExit()
        }
    }

    deinit {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
        }
        if let terminateObserver {
            NotificationCenter.default.removeObserver(terminateObserver)
        }
        if let windowCloseObserver {
            NotificationCenter.default.removeObserver(windowCloseObserver)
        }
    }

    /// Closing the window or quitting never drops a word: pending debounced saves flush first, then any
    /// draft the flush could not write (a conflict or a write failure) becomes a conflict copy.
    private func saveEverythingOnExit() {
        _ = settleBeforeLeaving()
    }

    var searchResults: [NoteSummary] {
        VaultReader.filter(notes, query: query)
    }

    var liveRecents: [NoteRecent] {
        NoteRecents.live(recents, notes: notes)
    }

    var visibleRecents: [(recent: NoteRecent, note: NoteSummary)] {
        let byPath = Dictionary(uniqueKeysWithValues: notes.map { ($0.path, $0) })
        let page = NoteRecents.page(liveRecents, shown: recentsShown)
        return page.rows.compactMap { recent in
            byPath[recent.path].map { (recent, $0) }
        }
    }

    var recentsMore: Int {
        NoteRecents.page(liveRecents, shown: recentsShown).more
    }

    var folderRows: [FolderRow] {
        FolderTree.rows(tree: FolderTree.build(notes: notes), open: openFolders)
    }

    var tagCounts: [TagCount] {
        TagParser.counts(from: notes)
    }

    var tagNotes: [NoteSummary] {
        guard let tagFilter else { return [] }
        return notes
            .filter { $0.tags.contains(tagFilter) }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    func run() async {
        await MainActor.run { LaunchTrace.notesShown("cached", count: notes.count) }
        while !Task.isCancelled {
            // The poll touches @Published state and AppKit, so it always hops to the main actor. SwiftUI's
            // `.task` can resume on the cooperative pool; mutating the model there rebuilt the main menu
            // off the main thread and aborted in AppKit (fix for the 2026-12-30 crash). The vault scan is
            // the exception: it runs off the main thread so typing and scrolling never wait on it.
            let due = await MainActor.run { () -> Int? in
                self.status = AgentStatus.load(from: AgentStatus.defaultStatusURL)
                return self.tick % 5 == 0 ? self.scanGeneration : nil
            }
            if let due {
                let index = self.index
                let scanned = await Task.detached(priority: .userInitiated) { index.scan() }.value
                await MainActor.run {
                    if self.scanGeneration == due { self.apply(scanned) }
                    self.dailySettings = Daily.loadSettings(using: self.reader)
                    LaunchTrace.notesShown("scanned", count: scanned.count)
                }
            }
            await MainActor.run {
                self.today = Daily.computeToday(now: Date(), settings: self.dailySettings)
                self.refreshSelectedFromDisk()
                self.tick += 1
            }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
    }

    /// The on-the-spot rescan after the app's own writes; cheap, since only changed notes are parsed.
    func reloadNotes() {
        apply(index.scan())
    }

    private func apply(_ scanned: [NoteSummary]) {
        scanGeneration += 1
        // Publishing an unchanged list would redraw the whole sidebar every poll.
        if scanned != notes { notes = scanned }
        loadError = nil
        if let selectedPath, !notes.contains(where: { $0.path == selectedPath }), dailyDate == nil, !editing {
            select(nil)
        } else {
            refreshLinks()
        }
    }

    func select(_ path: String?, edit: Bool = false) {
        guard settleBeforeLeaving() else { return }
        noteMenuOpen = false
        confirmingDelete = false
        if renaming { cancelRename() }
        if historyOpen { closeHistory() }
        resetNoteEdit()
        resetDailyEdit()
        guard let path else {
            selectedPath = nil
            dailyDate = nil
            dailyContent = ""
            content = ""
            readError = nil
            return
        }
        if let date = Daily.date(fromDailyPath: path) {
            openDaily(date)
            return
        }
        dailyDate = nil
        dailyContent = ""
        selectedPath = path
        do {
            content = try reader.readNote(path: path)
            readError = nil
        } catch {
            content = ""
            readError = error.localizedDescription
        }
        pushRecent(path)
        refreshLinks()
        if edit, readError == nil {
            beginEditing()
        }
    }

    private func pushRecent(_ path: String) {
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        recents = NoteRecents.push(recents, path: path, at: now)
        UserDefaults.standard.set(NoteRecents.encode(recents), forKey: Self.recentsKey)
    }

    func openToday() {
        dailySettings = Daily.loadSettings(using: reader)
        today = Daily.computeToday(now: Date(), settings: dailySettings)
        openDaily(today.date)
    }

    /// Opens the Today screen for a date without creating the note; the file appears on the first write.
    func openDaily(_ date: String) {
        guard settleBeforeLeaving() else { return }
        noteMenuOpen = false
        confirmingDelete = false
        if renaming { cancelRename() }
        if historyOpen { closeHistory() }
        resetNoteEdit()
        dailySettings = Daily.loadSettings(using: reader)
        today = Daily.computeToday(now: Date(), settings: dailySettings)
        dailyDate = date
        selectedPath = Daily.dailyPath(date)
        readError = nil
        content = ""
        linksPanelOpen = false
        loadDailyContent()
        refreshLinks()
        if notes.contains(where: { $0.path == selectedPath }) {
            pushRecent(Daily.dailyPath(date))
        }
    }

    private func loadDailyContent() {
        cancelDailySave()
        guard let date = dailyDate else {
            dailyContent = ""
            dailyPrefix = ""
            dailyBase = ""
            dailyDraft = ""
            dailyHasFile = false
            dailyConflict = nil
            dailyError = nil
            dailySave = .saved
            return
        }
        let path = Daily.dailyPath(date)
        let file = reader.root.appendingPathComponent(path)
        let exists = FileManager.default.fileExists(atPath: file.path)
        let full = exists ? ((try? reader.readNote(path: path)) ?? "") : ""
        dailyHasFile = exists
        dailyContent = exists ? full : ""
        dailyPrefix = exists ? Capture.frontmatterPrefix(full) : ""
        dailyBase = exists ? Capture.bodyAfterFrontmatter(full) : ""
        dailyDraft = dailyBase
        dailyConflict = nil
        dailyError = nil
        discardEditsArmed = false
        dailySave = .saved
    }

    private func resetDailyEdit() {
        cancelDailySave()
        dailyPrefix = ""
        dailyBase = ""
        dailyDraft = ""
        dailyHasFile = false
        dailyConflict = nil
        dailyError = nil
        dailySave = .saved
        if dailyDate != nil {
            discardEditsArmed = false
        }
    }

    private func resetNoteEdit() {
        cancelNoteSave()
        editing = false
        draft = ""
        noteBase = ""
        noteConflict = nil
        noteError = nil
        noteSave = .saved
        discardEditsArmed = false
    }

    /// Builds the capture folder list like the web (D96, D125): `(top level)` first, then Inbox, then the
    /// folders the notes live in, sorted by name.
    var captureFolders: [String] {
        var all: [String] = ["", "Inbox"]
        func add(_ value: String) {
            if !all.contains(value) { all.append(value) }
        }
        for note in notes {
            let parts = note.path.split(separator: "/")
            guard parts.count > 1 else { continue }
            for i in 1..<parts.count {
                add(parts.prefix(i).joined(separator: "/"))
            }
        }
        let current = captureFolder.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if !current.isEmpty { add(current) }
        return all.sorted { a, b in
            if a.isEmpty || b.isEmpty {
                return a.isEmpty && !b.isEmpty
            }
            return a.localizedStandardCompare(b) == .orderedAscending
        }
    }

    // MARK: - Links and backlinks (M3b, D89, D129)

    /// The open note as the vault list would hold it right now, with aliases and links parsed from the
    /// live bytes (draft while editing).
    private func liveSelectedNote() -> NoteSummary? {
        guard let path = selectedPath, dailyDate == nil else { return nil }
        let text = editing ? draft : content
        let parsed = VaultLinks.parse(text)
        let base = notes.first(where: { $0.path == path })
        return NoteSummary(
            path: path,
            title: VaultReader.title(for: path),
            folder: VaultReader.folder(for: path),
            modifiedAt: base?.modifiedAt ?? Date(),
            tags: TagParser.tags(in: text),
            aliases: parsed.aliases,
            links: parsed.links
        )
    }

    func liveResolver() -> LinkResolver {
        var all = notes
        if let live = liveSelectedNote(), let index = all.firstIndex(where: { $0.path == live.path }) {
            all[index] = live
        }
        return LinkResolver(notes: all)
    }

    func resolveLinkTarget(_ raw: String, sourcePath: String? = nil) -> String? {
        liveResolver().resolve(sourcePath: sourcePath ?? selectedPath ?? "", raw: raw)
    }

    func refreshLinks() {
        guard let path = selectedPath, dailyDate == nil else {
            if !outgoingLinks.isEmpty || !backlinks.isEmpty {
                outgoingLinks = []
                backlinks = []
                linksRevision += 1
            }
            return
        }
        let resolver = liveResolver()
        let text = editing ? draft : content
        let freshOutgoing = VaultLinks.outgoing(content: text, sourcePath: path, resolver: resolver)
        var others = notes.filter { $0.path != path }
        if let live = liveSelectedNote() { others.append(live) }
        let freshBacklinks = VaultLinks.backlinks(target: path, notes: others, resolver: resolver)
        if freshOutgoing != outgoingLinks || freshBacklinks != backlinks {
            outgoingLinks = freshOutgoing
            backlinks = freshBacklinks
            linksRevision += 1
        }
    }

    func toggleLinksPanel() {
        guard selectedPath != nil, dailyDate == nil else { return }
        linksPanelOpen.toggle()
        if linksPanelOpen {
            noteMenuOpen = false
            closeHistory()
            refreshLinks()
        }
    }

    func closeLinksPanel() {
        linksPanelOpen = false
    }

    /// Follows a link from Reading or the Links panel; a dangling target creates its note (D89).
    func followLink(raw: String, sourcePath: String? = nil) {
        let source = sourcePath ?? selectedPath ?? ""
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let match = resolveLinkTarget(clean, sourcePath: source) {
            select(match)
            return
        }
        switch LinkCreate.createTarget(raw: clean, sourcePath: source) {
        case .failed:
            return
        case .ok(let path, _, _):
            let folded = path.precomposedStringWithCanonicalMapping.lowercased()
            if let existing = notes.first(where: {
                $0.path.precomposedStringWithCanonicalMapping.lowercased() == folded
            }) {
                select(existing.path)
                return
            }
            do {
                try VaultWriter(root: reader.root).create(path: path, content: "")
                reloadNotes()
                select(path, edit: true)
            } catch WriterError.exists {
                reloadNotes()
                if notes.contains(where: { $0.path == path }) { select(path) }
            } catch {
                readError = error.localizedDescription
            }
        }
    }

    func linkPickerOptions(query: String) -> [LinkPickerOption] {
        LinkPicker.options(
            query: query,
            notes: notes,
            recentPaths: liveRecents.map(\.path),
            sourcePath: selectedPath ?? ""
        )
    }

    /// Creates the note the picker's Create row names and returns the insert text (no navigation, D89).
    func createLinkedNoteForPicker(raw: String) -> String? {
        switch LinkCreate.createTarget(raw: raw, sourcePath: selectedPath ?? "") {
        case .failed:
            return nil
        case .ok(let path, _, let target):
            if !notes.contains(where: { $0.path == path }) {
                do {
                    try VaultWriter(root: reader.root).create(path: path, content: "")
                    reloadNotes()
                    refreshLinks()
                } catch {
                    return nil
                }
            }
            return target
        }
    }

    /// The quiet word in the Body card head (D125): hidden for a blank day with no file yet.
    var dailySaveText: String? {
        if dailySave != .saved { return dailySave.label }
        guard dailyDate != nil else { return nil }
        return (dailyHasFile || !dailyDraft.isEmpty) ? "Saved" : nil
    }

    /// The polling loop: adopts clean disk changes and notices external edits under a dirty draft.
    func refreshSelectedFromDisk() {
        if let date = dailyDate {
            let path = Daily.dailyPath(date)
            let file = reader.root.appendingPathComponent(path)
            let exists = FileManager.default.fileExists(atPath: file.path)
            let full: String? = exists ? ((try? reader.readNote(path: path)) ?? "") : nil
            let diskBody = full.map { Capture.bodyAfterFrontmatter($0) }
            if let diskBody, diskBody == dailyBase {
                if let full {
                    dailyContent = full
                    dailyPrefix = Capture.frontmatterPrefix(full)
                    dailyHasFile = true
                }
                return
            }
            if diskBody == nil && !dailyHasFile && dailyBase.isEmpty { return }
            if dailyDraft == dailyBase {
                dailyHasFile = exists
                dailyContent = full ?? ""
                dailyPrefix = full.map { Capture.frontmatterPrefix($0) } ?? ""
                dailyBase = diskBody ?? ""
                dailyDraft = dailyBase
                dailySave = .saved
                dailyConflict = nil
                dailyError = nil
                return
            }
            if dailyConflict == nil {
                cancelDailySave()
                dailyConflict = DiskConflict(missing: diskBody == nil)
                dailySave = .unsaved
            }
            return
        }
        guard let path = selectedPath else { return }
        let disk: String?
        if FileManager.default.fileExists(atPath: reader.root.appendingPathComponent(path).path) {
            disk = try? reader.readNote(path: path)
        } else {
            disk = nil
        }
        if editing {
            if let disk, disk == noteBase { return }
            if disk == nil && noteBase.isEmpty { return }
            if draft == noteBase {
                if let disk {
                    noteBase = disk
                    draft = disk
                    content = disk
                    noteSave = .saved
                    noteConflict = nil
                    noteError = nil
                } else {
                    resetNoteEdit()
                    reloadNotes()
                }
                return
            }
            if noteConflict == nil {
                cancelNoteSave()
                noteConflict = DiskConflict(missing: disk == nil)
                noteSave = .unsaved
            }
            return
        }
        if let disk, disk != content {
            content = disk
            readError = nil
        }
    }

    // MARK: - Note editing (M3, D125)

    func setEditing(_ next: Bool) {
        guard dailyDate == nil, selectedPath != nil else { return }
        if next == editing { return }
        if next {
            beginEditing()
        } else {
            // Retry the flush so a conflict or transient write failure can settle; if it still cannot
            // write, the editor stays open with its banner.
            flushNoteSave()
            if noteConflict != nil || noteError != nil { return }
            editing = false
            content = noteBase
            refreshLinks()
        }
    }

    private func beginEditing() {
        guard let path = selectedPath else { return }
        cancelNoteSave()
        var latest = content
        if FileManager.default.fileExists(atPath: reader.root.appendingPathComponent(path).path),
           let read = try? reader.readNote(path: path) {
            latest = read
        }
        noteBase = latest
        draft = latest
        content = latest
        noteConflict = nil
        noteError = nil
        noteSave = .saved
        discardEditsArmed = false
        editing = true
        refreshLinks()
    }

    func setDraft(_ text: String) {
        guard editing, dailyDate == nil, selectedPath != nil else { return }
        guard text != draft else { return }
        draft = text
        discardEditsArmed = false
        if text == noteBase {
            cancelNoteSave()
            noteError = nil
            if noteConflict == nil { noteSave = .saved }
            return
        }
        if noteConflict != nil { return }
        noteSave = .saving
        scheduleNoteSave()
    }

    private func scheduleNoteSave() {
        cancelNoteSave()
        let task = DispatchWorkItem { [weak self] in
            self?.noteSaveTask = nil
            self?.flushNoteSave()
        }
        noteSaveTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.saveDebounce, execute: task)
    }

    private func cancelNoteSave() {
        noteSaveTask?.cancel()
        noteSaveTask = nil
    }

    /// Writes the draft now when it is safe (D125): unchanged disk means an atomic write; a clean draft
    /// adopts what is on disk; both moved pauses saving and shows the conflict banner.
    func flushNoteSave() {
        cancelNoteSave()
        guard editing, dailyDate == nil, let path = selectedPath else { return }
        guard draft != noteBase else {
            if noteSave == .saving { noteSave = .saved }
            noteError = nil
            return
        }
        let disk: String?
        if FileManager.default.fileExists(atPath: reader.root.appendingPathComponent(path).path) {
            disk = try? reader.readNote(path: path)
        } else {
            disk = nil
        }
        let drafted = draft
        switch NoteEditor.decide(base: noteBase, draft: drafted, disk: disk) {
        case .save(let newText):
            do {
                try VaultWriter(root: reader.root).writeAtomic(path: path, content: newText)
                noteBase = newText
                content = newText
                noteSave = .saved
                noteError = nil
                refreshLinks()
            } catch {
                noteError = error.localizedDescription
                noteSave = .unsaved
            }
        case .clean(let diskContent):
            noteBase = diskContent ?? ""
            draft = diskContent ?? ""
            content = draft
            noteSave = .saved
            noteConflict = nil
            noteError = nil
            refreshLinks()
            if diskContent == nil { reloadNotes() }
        case .conflict(let diskContent):
            cancelNoteSave()
            noteConflict = DiskConflict(missing: diskContent == nil)
            noteError = nil
            noteSave = .unsaved
        }
    }

    // MARK: - Note menu, rename, slip box, delete, toast and history (M3c, D137)

    var canSendToSlipBox: Bool {
        guard let path = selectedPath, dailyDate == nil else { return false }
        guard let note = notes.first(where: { $0.path == path }) else { return true }
        return !note.tags.contains(Capture.fleetingTag)
    }

    var deleteDialogTitle: String? {
        guard confirmingDelete, let path = selectedPath, dailyDate == nil else { return nil }
        return VaultReader.title(for: path)
    }

    /// The path line under the rename field: the new file as it will be written, live.
    var renamePreviewPath: String {
        guard let path = selectedPath, dailyDate == nil else { return "" }
        if case .ok(let next, _) = NoteRename.target(path: path, rawTitle: renameDraft) {
            return next
        }
        return path
    }

    func toggleNoteMenu() {
        guard selectedPath != nil, dailyDate == nil else { return }
        noteMenuOpen.toggle()
        if noteMenuOpen {
            linksPanelOpen = false
            closeHistory()
        }
    }

    func closeNoteMenu() {
        noteMenuOpen = false
    }

    func showToast(_ message: String, undo: (() -> Void)? = nil) {
        toast = ToastNotice(message: message, undo: undo)
    }

    func dismissToast() {
        toast = nil
    }

    func runToastUndo() {
        guard let undo = toast?.undo else { return }
        undo()
    }

    // MARK: Rename (D70, D72, D137)

    func startRename() {
        guard let path = selectedPath, dailyDate == nil else { return }
        noteMenuOpen = false
        renameDraft = VaultReader.title(for: path)
        renameError = nil
        renaming = true
    }

    func cancelRename() {
        renaming = false
        renameDraft = ""
        renameError = nil
    }

    func submitRename() {
        guard renaming, let path = selectedPath, dailyDate == nil else { return }
        switch NoteRename.target(path: path, rawTitle: renameDraft) {
        case .failed(let message):
            renameError = message
            return
        case .ok(let newPath, let title):
            if newPath == path {
                renaming = false
                renameDraft = ""
                renameError = nil
                return
            }
            let foldedNew = newPath.precomposedStringWithCanonicalMapping.lowercased()
            if notes.contains(where: {
                $0.path != path && $0.path.precomposedStringWithCanonicalMapping.lowercased() == foldedNew
            }) {
                renameError = "A note called \(title) already exists in this folder."
                return
            }
            guard settleBeforeLeaving() else {
                renameError = noteError ?? dailyError ?? "Could not save the open note first."
                return
            }
            let snapshot = notes
            let plan = NoteRename.planRewrites(notes: snapshot, oldPath: path, newPath: newPath) { candidate in
                try? self.reader.readNote(path: candidate)
            }
            let writer = VaultWriter(root: reader.root)
            // Hand the move to the agent first so it can queue one note.move (D137); if the agent
            // directory is not writable the rename still works locally and syncs as delete + create.
            var intentURL: URL?
            do {
                intentURL = try MoveIntents.write(from: path, to: newPath)
            } catch {
                intentURL = nil
            }
            do {
                try NoteRename.apply(plan, oldPath: path, newPath: newPath, writer: writer)
            } catch {
                if let intentURL { MoveIntents.remove(intentURL) }
                renameError = error.localizedDescription
                reloadNotes()
                return
            }
            let finalContent: String
            if let selfContent = plan.selfContent {
                finalContent = selfContent
            } else if let disk = try? reader.readNote(path: newPath) {
                finalContent = disk
            } else {
                finalContent = content
            }
            historyOpen = false
            renaming = false
            renameDraft = ""
            renameError = nil
            recents = NoteRecents.rename(recents, from: path, to: newPath)
            UserDefaults.standard.set(NoteRecents.encode(recents), forKey: Self.recentsKey)
            selectedPath = newPath
            content = finalContent
            readError = nil
            if editing {
                noteBase = finalContent
                draft = finalContent
                noteConflict = nil
                noteError = nil
                noteSave = .saved
            }
            reloadNotes()
            refreshLinks()
            showToast("Renamed to \(title)")
        }
    }

    // MARK: Send to slip box (D75, D137)

    func sendToSlipBox() {
        guard let path = selectedPath, dailyDate == nil else { return }
        noteMenuOpen = false
        guard settleBeforeLeaving() else {
            showToast(noteError ?? dailyError ?? "That note could not be moved.")
            return
        }
        let title = VaultReader.title(for: path)
        let target = "Inbox/\(title).md"
        let folder = NoteRename.folderOf(path).precomposedStringWithCanonicalMapping.lowercased()
        let moves = folder != "inbox"
        let foldedTarget = target.precomposedStringWithCanonicalMapping.lowercased()
        if moves, notes.contains(where: {
            $0.path != path && $0.path.precomposedStringWithCanonicalMapping.lowercased() == foldedTarget
        }) {
            showToast("A note called \(title) already exists in Inbox.")
            return
        }
        let current: String
        do {
            current = try reader.readNote(path: path)
        } catch {
            showToast("That note could not be moved.")
            return
        }
        let next = FrontmatterEdit.addTag(current, Capture.fleetingTag)
        let finalPath = moves ? target : path
        let writer = VaultWriter(root: reader.root)
        var intentURL: URL?
        if moves {
            intentURL = try? MoveIntents.write(from: path, to: target)
        }
        do {
            if next != current {
                try writer.writeAtomic(path: path, content: next)
            }
            if moves {
                try writer.move(from: path, to: target)
            }
        } catch {
            if let intentURL { MoveIntents.remove(intentURL) }
            reloadNotes()
            showToast("That note could not be moved.")
            return
        }
        if moves {
            recents = NoteRecents.rename(recents, from: path, to: target)
            UserDefaults.standard.set(NoteRecents.encode(recents), forKey: Self.recentsKey)
        }
        historyOpen = false
        selectedPath = finalPath
        content = next
        if editing {
            noteBase = next
            draft = next
            noteConflict = nil
            noteError = nil
            noteSave = .saved
        }
        reloadNotes()
        refreshLinks()
        showToast("Sent to the slip box")
    }

    // MARK: Delete and Undo (D137)

    func askDeleteNote() {
        guard selectedPath != nil, dailyDate == nil else { return }
        noteMenuOpen = false
        confirmingDelete = true
    }

    func cancelDelete() {
        confirmingDelete = false
    }

    func deleteNote() {
        confirmingDelete = false
        guard let path = selectedPath, dailyDate == nil else { return }
        guard settleBeforeLeaving() else {
            showToast("That note could not be deleted")
            return
        }
        let title = VaultReader.title(for: path)
        let previous = notes
        let position = previous.firstIndex(where: { $0.path == path })
        let trashed: String
        do {
            trashed = try trash.move(path: path)
        } catch {
            showToast("That note could not be deleted")
            return
        }
        resetNoteEdit()
        resetDailyEdit()
        linksPanelOpen = false
        historyOpen = false
        renaming = false
        selectedPath = nil
        content = ""
        readError = nil
        reloadNotes()
        let remaining = previous.filter { $0.path != path }
        if let position, !remaining.isEmpty {
            select(remaining[min(position, remaining.count - 1)].path)
        }
        showToast("Deleted \(title)") { [weak self] in
            self?.undoDelete(path: path, trashed: trashed, title: title)
        }
    }

    private func undoDelete(path: String, trashed: String, title: String) {
        guard settleBeforeLeaving() else {
            showToast("\(title) could not be restored.")
            return
        }
        let folded = path.precomposedStringWithCanonicalMapping.lowercased()
        if notes.contains(where: { $0.path.precomposedStringWithCanonicalMapping.lowercased() == folded }) {
            showToast("\(title) could not be restored: that name is taken now.")
            return
        }
        do {
            try trash.restore(path: path, trashed: trashed)
        } catch WriterError.exists {
            showToast("\(title) could not be restored: that name is taken now.")
            return
        } catch {
            showToast("\(title) could not be restored.")
            return
        }
        toast = nil
        reloadNotes()
        select(path)
    }

    // MARK: History (D137)

    private var historyServer: String? {
        if let server = status?.server, !server.isEmpty { return server }
        return AgentDirectory.serverURL()
    }

    func openHistory() {
        guard let path = selectedPath, dailyDate == nil else { return }
        noteMenuOpen = false
        linksPanelOpen = false
        guard settleBeforeLeaving() else { return }
        historyOpen = true
        historyPath = path
        versions = []
        versionsLoading = false
        versionsError = nil
        versionSel = nil
        versionDiff = []
        versionDiffLoading = false
        restoreAskId = nil
        if let identity = AgentDirectory.identity() {
            historySelfId = identity.id
            historySelfName = identity.name
        } else {
            historySelfId = ""
            historySelfName = "this Mac"
        }
        loadHistory()
    }

    func closeHistory() {
        historyOpen = false
        historyTask?.cancel()
        historyTask = nil
        diffTask?.cancel()
        diffTask = nil
        restoreAskId = nil
        versionDiffLoading = false
    }

    private func loadHistory() {
        guard let path = historyPath else { return }
        guard let server = historyServer, !server.isEmpty else {
            versions = []
            versionDiff = []
            versionSel = nil
            versionsError = "History needs a connection to your server. Your notes keep working offline."
            return
        }
        versionsLoading = true
        versionsError = nil
        historyTask?.cancel()
        let client = HistoryClient(server: server)
        historyTask = Task { [weak self] in
            do {
                let rows = try await client.versions(path: path)
                await MainActor.run {
                    guard let self, self.historyOpen, self.historyPath == path else { return }
                    self.versions = rows
                    self.versionsLoading = false
                    if let first = rows.first {
                        self.selectVersion(first.id)
                    } else {
                        self.versionSel = nil
                        self.versionDiff = []
                    }
                }
            } catch {
                await MainActor.run {
                    guard let self, self.historyOpen, self.historyPath == path else { return }
                    self.versions = []
                    self.versionSel = nil
                    self.versionDiff = []
                    self.versionsLoading = false
                    self.versionsError = "History needs a connection to your server. Your notes keep working offline."
                }
            }
        }
    }

    func selectVersion(_ id: Int) {
        versionSel = id
        restoreAskId = nil
        versionDiff = []
        guard let path = historyPath, let server = historyServer, !server.isEmpty,
              let position = versions.firstIndex(where: { $0.id == id }) else { return }
        let row = versions[position]
        let previousRow = position + 1 < versions.count ? versions[position + 1] : nil
        versionDiffLoading = true
        diffTask?.cancel()
        let client = HistoryClient(server: server)
        diffTask = Task { [weak self] in
            var current: String?
            var before: String?
            if let fetched = try? await client.content(hash: row.hash) {
                current = fetched
                if let previousRow, let earlier = try? await client.content(hash: previousRow.hash) {
                    before = earlier
                }
            }
            await MainActor.run {
                guard let self, self.historyOpen, self.historyPath == path, self.versionSel == id else { return }
                self.versionDiffLoading = false
                guard let current else {
                    self.versionDiff = []
                    return
                }
                self.versionDiff = VersionHistory.diff(previous: before, current: current)
            }
        }
    }

    func askRestore(_ id: Int) {
        restoreAskId = id
    }

    func cancelRestore() {
        restoreAskId = nil
    }

    func restoreVersion(_ id: Int) {
        guard let path = historyPath, let row = versions.first(where: { $0.id == id }) else { return }
        guard let server = historyServer, !server.isEmpty else {
            showToast("That version could not be loaded. Connect and try again.")
            return
        }
        restoreAskId = nil
        diffTask?.cancel()
        let client = HistoryClient(server: server)
        // The server's current head, so a local edit not yet in history is never overwritten silently.
        let headHash = versions.first?.hash
        Task { [weak self] in
            let restored: String?
            do {
                restored = try await client.content(hash: row.hash)
            } catch {
                restored = nil
            }
            var serverHead: String?
            if let restored, let headHash {
                if headHash == row.hash {
                    serverHead = restored
                } else {
                    serverHead = try? await client.content(hash: headHash)
                }
            }
            await MainActor.run {
                guard let self, self.historyOpen, self.historyPath == path else { return }
                guard let restored else {
                    self.showToast("That version could not be loaded. Connect and try again.")
                    return
                }
                guard self.settleBeforeLeaving() else { return }
                let writer = VaultWriter(root: self.reader.root)
                var keptCopy = false
                if let currentLocal = try? self.reader.readNote(path: path),
                   NoteRestore.mustPreserveLocalCopy(
                       currentLocal: currentLocal,
                       serverHead: serverHead,
                       restored: restored
                   ) {
                    // Today's words are not on the server yet: keep them beside the note as a conflict
                    // copy (the same writer as D125's Keep both) before the restored bytes replace them.
                    do {
                        _ = try self.conflictCopy(path, content: currentLocal)
                        keptCopy = true
                    } catch {
                        self.showToast("That version could not be restored.")
                        return
                    }
                }
                do {
                    try writer.writeAtomic(path: path, content: restored)
                } catch {
                    self.showToast("That version could not be restored.")
                    return
                }
                if self.selectedPath == path, self.dailyDate == nil {
                    self.content = restored
                    if self.editing {
                        self.noteBase = restored
                        self.draft = restored
                        self.noteConflict = nil
                        self.noteError = nil
                        self.noteSave = .saved
                    }
                    self.refreshLinks()
                }
                self.reloadNotes()
                self.showToast(
                    keptCopy
                        ? "Restored as a new version; your last words were kept as a copy."
                        : "Restored as a new version"
                )
                self.loadHistory()
            }
        }
    }

    // MARK: - Today Body editing (M3, D125)

    func setDailyDraft(_ text: String) {
        guard dailyDate != nil else { return }
        guard text != dailyDraft else { return }
        dailyDraft = text
        discardEditsArmed = false
        if text == dailyBase {
            cancelDailySave()
            dailyError = nil
            if dailyConflict == nil { dailySave = .saved }
            return
        }
        if dailyConflict != nil { return }
        dailySave = .saving
        scheduleDailySave()
    }

    private func scheduleDailySave() {
        cancelDailySave()
        let task = DispatchWorkItem { [weak self] in
            self?.dailySaveTask = nil
            self?.flushDailySave()
        }
        dailySaveTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.saveDebounce, execute: task)
    }

    private func cancelDailySave() {
        dailySaveTask?.cancel()
        dailySaveTask = nil
    }

    /// Writes the daily note body back under its frontmatter, keeping the raw bytes (D109).
    func flushDailySave() {
        cancelDailySave()
        guard let date = dailyDate else { return }
        guard dailyDraft != dailyBase else {
            if dailySave == .saving { dailySave = .saved }
            dailyError = nil
            return
        }
        let path = Daily.dailyPath(date)
        let file = reader.root.appendingPathComponent(path)
        let exists = FileManager.default.fileExists(atPath: file.path)
        let diskFull: String? = exists ? ((try? reader.readNote(path: path)) ?? "") : nil
        let diskBody: String? = diskFull.map { Capture.bodyAfterFrontmatter($0) }
        let drafted = dailyDraft
        switch NoteEditor.decide(base: dailyBase, draft: drafted, disk: diskBody) {
        case .save(let newBody):
            let prefix = diskFull.map { Capture.frontmatterPrefix($0) } ?? dailyPrefix
            let existedBefore = dailyHasFile
            do {
                try VaultWriter(root: reader.root).writeAtomic(path: path, content: prefix + newBody)
                dailyBase = newBody
                dailyPrefix = prefix
                dailyContent = prefix + newBody
                dailyHasFile = true
                dailySave = .saved
                dailyError = nil
                if !existedBefore { reloadNotes() }
            } catch {
                dailyError = error.localizedDescription
                dailySave = .unsaved
            }
        case .clean(let body):
            dailyHasFile = exists
            dailyContent = diskFull ?? ""
            dailyPrefix = diskFull.map { Capture.frontmatterPrefix($0) } ?? ""
            dailyBase = body ?? ""
            dailyDraft = dailyBase
            dailySave = .saved
            dailyConflict = nil
            dailyError = nil
        case .conflict(let body):
            dailyConflict = DiskConflict(missing: body == nil)
            dailyError = nil
            dailySave = .unsaved
        }
    }

    /// Retries a failed note or daily save from the banner's Try again button.
    func retrySave() {
        if dailyDate != nil {
            flushDailySave()
        } else if editing {
            flushNoteSave()
        }
    }

    /// Writes any pending editor changes now (before switching notes, saving a capture, or quitting).
    func flushPendingSaves() {
        if editing, selectedPath != nil, dailyDate == nil { flushNoteSave() }
        if dailyDate != nil { flushDailySave() }
    }

    /// Never lose a word before navigating away, closing the window or quitting: flush pending saves
    /// first (a flush can discover a fresh conflict or fail to write), then copy any draft that is still
    /// unsaved beside the note. Returns false when even the copy could not be written, so the caller
    /// stays put.
    @discardableResult
    private func settleBeforeLeaving() -> Bool {
        flushPendingSaves()
        return preserveUnsavedDrafts()
    }

    private func preserveUnsavedDrafts() -> Bool {
        if let date = dailyDate, dailyDraft != dailyBase {
            do {
                _ = try conflictCopy(Daily.dailyPath(date), content: dailyDraft)
                dailyConflict = nil
                dailyError = nil
                dailyDraft = dailyBase
                dailySave = .saved
                reloadNotes()
            } catch {
                dailyError = error.localizedDescription
                return false
            }
        }
        if dailyDate == nil, let path = selectedPath, editing, draft != noteBase {
            do {
                _ = try conflictCopy(path, content: draft)
                noteConflict = nil
                noteError = nil
                draft = noteBase
                noteSave = .saved
                reloadNotes()
            } catch {
                noteError = error.localizedDescription
                return false
            }
        }
        return true
    }

    // MARK: - Disk conflicts (D125)

    func keepBothOnConflict() {
        if dailyDate != nil {
            keepDailyCopy()
        } else {
            keepNoteCopy()
        }
    }

    /// The disk-version button arms on the first click and applies on the second, like capture Discard.
    func useDiskOnConflict() {
        guard discardEditsArmed else {
            discardEditsArmed = true
            return
        }
        discardEditsArmed = false
        if dailyDate != nil {
            applyDailyDisk()
        } else {
            applyNoteDisk()
        }
    }

    private func conflictCopy(_ originalPath: String, content: String) throws -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HHmmss"
        let stamp = formatter.string(from: Date())
        let writer = VaultWriter(root: reader.root)
        for attempt in 0..<1000 {
            let candidate = NoteEditor.conflictCopyPath(originalPath, stamp: stamp, attempt: attempt)
            do {
                try writer.create(path: candidate, content: content)
                return candidate
            } catch WriterError.exists {
                continue
            }
        }
        throw WriterError.io("could not find a free conflict copy name")
    }

    private func keepNoteCopy() {
        guard let path = selectedPath else { return }
        do {
            let copy = try conflictCopy(path, content: draft)
            resetNoteEdit()
            reloadNotes()
            select(copy, edit: true)
        } catch {
            noteError = error.localizedDescription
        }
    }

    private func applyNoteDisk() {
        guard let path = selectedPath else { return }
        let disk: String?
        if FileManager.default.fileExists(atPath: reader.root.appendingPathComponent(path).path) {
            disk = try? reader.readNote(path: path)
        } else {
            disk = nil
        }
        noteConflict = nil
        noteError = nil
        noteBase = disk ?? ""
        draft = disk ?? ""
        content = disk ?? ""
        noteSave = .saved
        if disk == nil {
            resetNoteEdit()
            reloadNotes()
        }
    }

    private func keepDailyCopy() {
        guard let date = dailyDate else { return }
        do {
            let copy = try conflictCopy(Daily.dailyPath(date), content: dailyDraft)
            dailyConflict = nil
            dailyError = nil
            dailySave = .saved
            dailyDraft = dailyBase
            reloadNotes()
            select(copy, edit: true)
        } catch {
            dailyError = error.localizedDescription
        }
    }

    private func applyDailyDisk() {
        guard let date = dailyDate else { return }
        let path = Daily.dailyPath(date)
        let file = reader.root.appendingPathComponent(path)
        let exists = FileManager.default.fileExists(atPath: file.path)
        let full = exists ? ((try? reader.readNote(path: path)) ?? "") : ""
        dailyConflict = nil
        dailyError = nil
        dailyHasFile = exists
        dailyContent = exists ? full : ""
        dailyPrefix = exists ? Capture.frontmatterPrefix(full) : ""
        dailyBase = exists ? Capture.bodyAfterFrontmatter(full) : ""
        dailyDraft = dailyBase
        dailySave = .saved
    }

    func openCapture(destination: CaptureDestination? = nil, folder: String? = nil) {
        if let destination {
            captureDestination = destination
        }
        if let folder {
            captureFolder = folder
        }
        discardArmed = false
        captureError = nil
        captureOpen = true
    }

    /// Closing keeps the typed words as a device-local draft (D95).
    func closeCapture() {
        captureOpen = false
        discardArmed = false
        captureError = nil
    }

    /// Discard takes a second click while there are typed words, like the web's armed button.
    func requestDiscard() {
        let words = captureText.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = captureTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if words.isEmpty && title.isEmpty {
            discardCapture()
            return
        }
        if !discardArmed {
            discardArmed = true
            return
        }
        discardCapture()
    }

    func discardCapture() {
        captureOpen = false
        discardArmed = false
        captureError = nil
        captureText = ""
        captureTitle = ""
        captureAlsoLog = false
        captureFolder = "Inbox"
    }

    func saveCapture() {
        let text = captureText
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        guard settleBeforeLeaving() else {
            captureError = dailyError ?? noteError ?? "Could not save the open note first."
            return
        }
        let settings = Daily.loadSettings(using: reader)
        dailySettings = settings
        let current = Daily.computeToday(now: Date(), settings: settings)
        today = current
        let writer = VaultWriter(root: reader.root)
        var navigate: (() -> Void)?
        do {
            switch captureDestination {
            case .today:
                let entry = Capture.captureEntry(text, time: current.time)
                try writer.append(path: current.path, entry: entry)
                navigate = { [weak self] in self?.openDaily(current.date) }
            case .fleeting:
                let fresh = index.scan()
                let target = Capture.captureTarget(
                    titleInput: "",
                    text: text,
                    folder: Capture.fleetingFolder,
                    existingPaths: fresh.map(\.path)
                )
                switch target {
                case .failed(let message):
                    captureError = message
                    return
                case .ok(let path, let title):
                    try writer.create(path: path, content: Capture.fleetingBody(text))
                    if captureAlsoLog {
                        let log = Capture.logEntry(title: title, time: current.time)
                        try writer.append(path: current.path, entry: log)
                    }
                    navigate = { [weak self] in self?.select(path) }
                }
            case .note:
                let fresh = index.scan()
                let target = Capture.captureTarget(
                    titleInput: captureTitle,
                    text: text,
                    folder: captureFolder,
                    existingPaths: fresh.map(\.path)
                )
                switch target {
                case .failed(let message):
                    captureError = message
                    return
                case .ok(let path, let title):
                    try writer.create(path: path, content: Capture.captureBody(text))
                    if captureAlsoLog {
                        let log = Capture.logEntry(title: title, time: current.time)
                        try writer.append(path: current.path, entry: log)
                    }
                    navigate = { [weak self] in self?.select(path, edit: true) }
                }
            }
            reloadNotes()
            captureOpen = false
            discardArmed = false
                captureError = nil
            captureText = ""
            captureTitle = ""
            captureAlsoLog = false
            captureFolder = "Inbox"
            navigate?()
        } catch {
            captureError = error.localizedDescription
        }
    }

    private func persistDraft() {
        let defaults = UserDefaults.standard
        guard !captureText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            defaults.removeObject(forKey: Self.draftKey)
            return
        }
        let draft = StoredDraft(
            text: captureText,
            destination: captureDestination.rawValue,
            alsoLog: captureAlsoLog,
            title: captureTitle,
            folder: captureFolder
        )
        if let data = try? JSONEncoder().encode(draft) {
            defaults.set(data, forKey: Self.draftKey)
        }
    }

    func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            if self.captureOpen {
                if event.keyCode == 53 {
                    self.closeCapture()
                    return nil
                }
                if event.modifierFlags.contains(.command), event.keyCode == 36 || event.keyCode == 76 {
                    self.saveCapture()
                    return nil
                }
                return event
            }
            if self.confirmingDelete {
                if event.keyCode == 53 {
                    self.cancelDelete()
                    return nil
                }
                if event.keyCode == 36 || event.keyCode == 76 {
                    self.deleteNote()
                    return nil
                }
                return event
            }
            if self.renaming { return event }
            let blocked: NSEvent.ModifierFlags = [.command, .control, .option, .shift, .function]
            guard event.modifierFlags.intersection(blocked).isEmpty else { return event }
            guard !(NSApp.keyWindow?.firstResponder is NSTextView) else { return event }
            if self.noteMenuOpen {
                if event.keyCode == 53 {
                    self.closeNoteMenu()
                    return nil
                }
                self.closeNoteMenu()
            }
            if self.historyOpen {
                if event.keyCode == 53 {
                    self.closeHistory()
                    return nil
                }
                return event
            }
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "n":
                self.openCapture()
                return nil
            case "d":
                self.openToday()
                return nil
            case "e":
                if self.selectedPath != nil, self.dailyDate == nil {
                    self.setEditing(!self.editing)
                    return nil
                }
                return event
            default:
                return event
            }
        }
    }

    func selectTab(_ next: SidebarTab) {
        tab = next
        if next != .tags {
            tagFilter = nil
        }
    }

    func toggleFolder(_ path: String) {
        if openFolders.contains(path) {
            openFolders.remove(path)
        } else {
            openFolders.insert(path)
        }
    }

    func showMoreRecents() {
        recentsShown += NoteRecents.page
    }

    func setTagFilter(_ tag: String?) {
        tagFilter = tag
    }
}

struct ReaderView: View {
    @ObservedObject var model: ReaderModel

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Rectangle().fill(Color.inkRule).frame(width: 1)
            detail
        }
        .background(Color.inkBg)
        .foregroundStyle(Color.inkText)
        .task { await model.run() }
        .onAppear {
            model.installKeyMonitor()
            LaunchTrace.mark("window")
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            sideHeader
            searchField
            tabsRow
            sidebarContent
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            sideFooter
        }
        .frame(width: 260)
        .background(Color.inkSunk)
    }

    private var sideHeader: some View {
        HStack(spacing: 8) {
            MarkView()
            Text("Inky Letters")
                .font(.system(size: 16, weight: .semibold, design: .serif))
                .foregroundStyle(Color.inkAccent)
            Spacer(minLength: 0)
        }
        .padding(.leading, 78)
        .padding(.trailing, 14)
        .frame(height: 52)
    }

    private var searchField: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11))
                .foregroundStyle(Color.inkFaint)
            TextField("Search notes", text: $model.query)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(Color.inkText)
            if !model.query.isEmpty {
                Button {
                    model.query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.inkFaint)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 32)
        .background(Color.inkBg)
        .overlay(
            RoundedRectangle(cornerRadius: 7)
                .stroke(Color.inkRule, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 7))
        .padding(.horizontal, 14)
        .padding(.bottom, 10)
    }

    private var tabsRow: some View {
        HStack(spacing: 2) {
            ForEach(SidebarTab.allCases) { tab in
                let active = model.tab == tab && model.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                Button {
                    model.selectTab(tab)
                } label: {
                    Text(tab.rawValue)
                        .font(.system(size: 12, weight: active ? .medium : .regular))
                        .foregroundStyle(active ? Color.inkAccent : Color.inkDim)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(active ? Color.inkAccentSoft : Color.clear)
                        )
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 6)
    }

    @ViewBuilder
    private var sidebarContent: some View {
        if !model.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            searchList
        } else {
            switch model.tab {
            case .recents:
                recentsList
            case .folders:
                foldersList
            case .tags:
                tagsList
            }
        }
    }

    private var searchList: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("\(model.searchResults.count) \(model.searchResults.count == 1 ? "note" : "notes")")
                .font(.system(size: 11))
                .foregroundStyle(Color.inkFaint)
                .padding(.horizontal, 14)
                .padding(.bottom, 4)
            if model.searchResults.isEmpty {
                EmptyHint(text: "No notes match.")
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(model.searchResults) { note in
                            SidebarNoteButton(
                                title: note.title,
                                subtitle: note.folder,
                                selected: model.selectedPath == note.path
                            ) {
                                model.select(note.path)
                            }
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 10)
                }
            }
        }
    }

    @ViewBuilder
    private var recentsList: some View {
        if model.liveRecents.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Notes you open show up here.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color.inkDim)
                Button("Browse folders") {
                    model.selectTab(.folders)
                }
                .buttonStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(Color.inkAccent)
            }
            .padding(.horizontal, 14)
            .padding(.top, 8)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(model.visibleRecents, id: \.note.path) { item in
                        SidebarNoteButton(
                            title: item.note.title,
                            subtitle: recentLine(for: item.note, at: item.recent.at),
                            selected: model.selectedPath == item.note.path
                        ) {
                            model.select(item.note.path)
                        }
                    }
                    if model.recentsMore > 0 {
                        Button("Show \(min(model.recentsMore, NoteRecents.page)) more") {
                            model.showMoreRecents()
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.inkDim)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 7)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 10)
            }
        }
    }

    private var foldersList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 1) {
                ForEach(model.folderRows, id: \.id) { row in
                    switch row {
                    case .folder(let node, let depth, let open):
                        FolderButtonRow(node: node, depth: depth, open: open) {
                            model.toggleFolder(node.path)
                        } onAdd: {
                            model.openCapture(destination: .note, folder: node.path)
                        }
                    case .note(let note, let depth):
                        FolderNoteRow(note: note, depth: depth, selected: model.selectedPath == note.path) {
                            model.select(note.path)
                        }
                    }
                }
            }
            .padding(.horizontal, 6)
            .padding(.bottom, 10)
        }
    }

    @ViewBuilder
    private var tagsList: some View {
        if let filter = model.tagFilter {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("Showing #\(filter)")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Color.inkDim)
                    Spacer()
                    Button("Clear") {
                        model.setTagFilter(nil)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.inkAccent)
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 6)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(model.tagNotes) { note in
                            SidebarNoteButton(
                                title: note.title,
                                subtitle: note.folder,
                                selected: model.selectedPath == note.path
                            ) {
                                model.select(note.path)
                            }
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 10)
                }
            }
        } else if model.tagCounts.isEmpty {
            EmptyHint(text: "No tags yet.")
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(model.tagCounts) { item in
                        Button {
                            model.setTagFilter(item.tag)
                        } label: {
                            HStack(spacing: 6) {
                                Text("#\(item.tag)")
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(Color.inkAccent)
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                Text("\(item.count)")
                                    .font(.system(size: 11))
                                    .foregroundStyle(Color.inkFaint)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 10)
            }
        }
    }

    private var sideFooter: some View {
        VStack(spacing: 0) {
            Rectangle().fill(Color.inkRule).frame(height: 1)
            HStack(spacing: 6) {
                Circle()
                    .fill(dotColor)
                    .frame(width: 7, height: 7)
                Text(model.status?.summary ?? "Agent not running")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.inkDim)
                Spacer(minLength: 0)
                Button {
                    model.openCapture()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.inkDim)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Capture (n)")
                .accessibilityLabel("Capture")
            }
            .padding(.horizontal, 14)
            .frame(height: 38)
            .help(statusHelp)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Sync: \(model.status?.summary ?? "agent not running")")
        }
    }

    private var dotColor: Color {
        guard let status = model.status else { return Color.inkFaint }
        if status.isWarning { return Color.inkAlert }
        if status.paused == true { return Color.inkDim }
        return Color.inkOk
    }

    private var statusHelp: String {
        if let error = model.status?.last_error, !error.isEmpty {
            return error
        }
        return "Reading \(model.reader.root.path); synced by inkagent"
    }

    private func recentLine(for note: NoteSummary, at: Int64) -> String {
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let age = NoteRecents.age(at: at, now: now)
        if note.folder == topLevelFolderName {
            return age
        }
        return "\(note.folder) · \(age)"
    }

    @ViewBuilder
    private var detail: some View {
        ZStack(alignment: .top) {
            Group {
                if model.dailyDate != nil {
                    DailyView(model: model)
                } else if let path = model.selectedPath {
                    noteDetail(path: path)
                } else {
                    emptyState
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            if model.linksPanelOpen, model.dailyDate == nil, model.selectedPath != nil {
                Color.black.opacity(0.35)
                    .contentShape(Rectangle())
                    .onTapGesture { model.closeLinksPanel() }
                LinksPanelView(model: model)
                    .frame(width: 360)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
            }
            if model.historyOpen, model.dailyDate == nil, model.selectedPath != nil {
                Color.black.opacity(0.35)
                    .contentShape(Rectangle())
                    .onTapGesture { model.closeHistory() }
                HistoryPanelView(model: model)
                    .frame(width: 380)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
            }
            if model.captureOpen {
                Color.black.opacity(0.62)
                    .contentShape(Rectangle())
                    .onTapGesture { model.closeCapture() }
                CaptureSheetView(model: model)
                    .padding(.top, 88)
            }
            if model.noteMenuOpen, model.dailyDate == nil, model.selectedPath != nil, !model.captureOpen {
                Color.black.opacity(0.18)
                    .contentShape(Rectangle())
                    .onTapGesture { model.closeNoteMenu() }
                NoteMenuPopover(model: model)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .padding(.top, 84)
                    .padding(.trailing, 36)
            }
            if let title = model.deleteDialogTitle {
                Color.black.opacity(0.62)
                    .contentShape(Rectangle())
                    .onTapGesture { model.cancelDelete() }
                DeleteNoteDialog(
                    title: title,
                    onCancel: { model.cancelDelete() },
                    onDelete: { model.deleteNote() }
                )
            }
            if let notice = model.toast {
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    UndoToastView(
                        notice: notice,
                        onUndo: { model.runToastUndo() },
                        onDismiss: { model.dismissToast() }
                    )
                    .padding(.bottom, 26)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func noteDetail(path: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .bottom, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    if model.renaming {
                        RenameTitleField(
                            text: Binding(
                                get: { model.renameDraft },
                                set: { model.renameDraft = $0 }
                            ),
                            onSubmit: { model.submitRename() },
                            onCancel: { model.cancelRename() }
                        )
                        .frame(maxWidth: 480)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 36)
                        .background(Color.inkSunk)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(Color.inkAccent, lineWidth: 1.5)
                        )
                        .accessibilityLabel("New title")
                    } else {
                        Text(VaultReader.title(for: path))
                            .font(.system(size: 22, weight: .semibold, design: .serif))
                            .foregroundStyle(Color.inkText)
                    }
                    Text(model.renaming ? model.renamePreviewPath : path)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Color.inkFaint)
                }
                Spacer(minLength: 8)
                if model.renaming {
                    Text(model.renameError ?? "Enter renames · Esc cancels")
                        .font(.system(size: 11.5))
                        .foregroundStyle(model.renameError != nil ? Color.inkAlert : Color.inkFaint)
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 280, alignment: .trailing)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, 2)
                } else {
                    HStack(spacing: 10) {
                        Text(model.noteSave.label)
                            .font(.system(size: 11.5))
                            .foregroundStyle(model.noteSave == .unsaved ? Color.inkAlert : Color.inkFaint)
                        ModePill(editing: model.editing) { next in
                            model.setEditing(next)
                        }
                        Button {
                            model.toggleNoteMenu()
                        } label: {
                            Text("⋯")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(Color.inkDim)
                                .frame(width: 32, height: 32)
                                .background(Color.inkSunk)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8)
                                        .stroke(Color.inkRule, lineWidth: 1)
                                )
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Note menu")
                        .accessibilityLabel("Note menu")
                    }
                    .padding(.bottom, 2)
                }
            }
            .padding(.horizontal, 36)
            .padding(.top, 28)
            .padding(.bottom, 14)
            Rectangle().fill(Color.inkRule).frame(height: 1)
            if model.noteConflict != nil || model.noteError != nil {
                ConflictBanner(
                    conflict: model.noteConflict,
                    error: model.noteError,
                    armed: model.discardEditsArmed,
                    onKeepBoth: { model.keepBothOnConflict() },
                    onUseDisk: { model.useDiskOnConflict() },
                    onRetry: { model.retrySave() }
                )
            }
            if model.editing {
                NoteTextEditor(
                    text: Binding(
                        get: { model.draft },
                        set: { model.setDraft($0) }
                    ),
                    picker: LinkPickerHandlers(
                        options: { [weak model] query in model?.linkPickerOptions(query: query) ?? [] },
                        create: { [weak model] raw in model?.createLinkedNoteForPicker(raw: raw) }
                    )
                )
                .frame(maxWidth: 680, maxHeight: .infinity)
                .padding(.horizontal, 32)
                .padding(.top, 28)
                .padding(.bottom, 24)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .id(path)
            } else if let readError = model.readError {
                Text(readError)
                    .font(.system(size: 13))
                    .foregroundStyle(Color.inkAlert)
                    .padding(24)
            } else {
                NoteReadingView(
                    content: model.content,
                    sourcePath: path,
                    revision: model.linksRevision,
                    resolve: { raw in model.resolveLinkTarget(raw, sourcePath: path) },
                    onOpen: { raw, _ in model.followLink(raw: raw, sourcePath: path) }
                )
                .frame(maxWidth: 680, maxHeight: .infinity)
                .padding(.horizontal, 32)
                .padding(.top, 28)
                .padding(.bottom, 24)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            linksFooter
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// The hairline Links footer (D129): the web's button with the backlink count opens the panel, and
    /// the backlink chips sit on the strip below.
    private var linksFooter: some View {
        VStack(spacing: 0) {
            Rectangle().fill(Color.inkRule).frame(height: 1)
            HStack(spacing: 8) {
                Button {
                    model.toggleLinksPanel()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "link")
                            .font(.system(size: 11))
                        Text("\(model.backlinks.count) \(model.backlinks.count == 1 ? "backlink" : "backlinks")")
                            .font(.system(size: 12.5))
                    }
                    .foregroundStyle(Color.inkDim)
                    .frame(minHeight: 28)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Links, \(model.backlinks.count) backlinks")
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 5)
            if !model.backlinks.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(model.backlinks) { back in
                            Button {
                                model.select(back.path)
                            } label: {
                                Text(back.title)
                                    .font(.system(size: 12))
                                    .foregroundStyle(Color.inkDim)
                                    .lineLimit(1)
                                    .padding(.horizontal, 10)
                                    .frame(minHeight: 26)
                                    .background(Capsule().fill(Color.inkSunk))
                                    .overlay(Capsule().stroke(Color.inkRuleStrong, lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 14)
                }
                .padding(.bottom, 8)
            }
        }
        .background(Color.inkRaised)
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "doc.text")
                .font(.system(size: 28))
                .foregroundStyle(Color.inkFaint)
            Text("Choose a note to read")
                .font(.system(size: 17, design: .serif))
                .foregroundStyle(Color.inkDim)
            Text(model.reader.root.path)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(Color.inkFaint)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct EmptyHint: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 12.5))
            .foregroundStyle(Color.inkDim)
            .padding(.horizontal, 14)
            .padding(.top, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct SidebarNoteButton: View {
    let title: String
    let subtitle: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button {
            action()
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(selected ? Color.inkAccent : Color.inkText)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.inkFaint)
                    .lineLimit(1)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .background(
                RoundedRectangle(cornerRadius: 7)
                    .fill(selected ? Color.inkAccentSoft : Color.clear)
            )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct FolderButtonRow: View {
    let node: FolderNode
    let depth: Int
    let open: Bool
    let action: () -> Void
    let onAdd: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Button {
                action()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: open ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Color.inkFaint)
                        .frame(width: 10)
                    Image(systemName: open ? "folder.fill" : "folder")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.inkDim)
                    Text(node.name)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Color.inkText)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text("\(node.count) notes")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color.inkFaint)
                        .lineLimit(1)
                }
                .padding(.leading, 10 + CGFloat(depth) * 16)
                .padding(.trailing, 4)
                .padding(.vertical, 5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button {
                onAdd()
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.inkDim)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("New note in \(node.name)")
            .accessibilityLabel("New note in \(node.name)")
            .padding(.trailing, 4)
        }
    }
}

/// The Reading | Editing segmented pill (D125): accent text on accent-soft when active.
private struct ModePill: View {
    let editing: Bool
    let onSelect: (Bool) -> Void

    var body: some View {
        HStack(spacing: 2) {
            segment(title: "Reading", active: !editing) { onSelect(false) }
            segment(title: "Editing", active: editing) { onSelect(true) }
        }
        .padding(2)
        .background(Color.inkSunk)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.inkRule, lineWidth: 1)
        )
    }

    private func segment(title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12.5, weight: active ? .medium : .regular))
                .foregroundStyle(active ? Color.inkAccent : Color.inkDim)
                .padding(.horizontal, 10)
                .frame(minHeight: 28)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(active ? Color.inkAccentSoft : Color.clear)
                )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

/// The banner that pauses saving on an external change (D125): Keep both writes the draft to a conflict
/// copy beside the note; Use the disk version arms on the first click and applies on the second.
struct ConflictBanner: View {
    let conflict: DiskConflict?
    let error: String?
    let armed: Bool
    let onKeepBoth: () -> Void
    let onUseDisk: () -> Void
    let onRetry: () -> Void
    var inset: CGFloat = 36

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 12))
                .foregroundStyle(Color.inkAlert)
            Text(message)
                .font(.system(size: 12.5))
                .foregroundStyle(Color.inkText)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if let conflict {
                Button(armed ? "Tap again to discard edits" : (conflict.missing ? "Close this note" : "Use the disk version")) {
                    onUseDisk()
                }
                .buttonStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(armed ? Color.inkAlert : Color.inkDim)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 7).fill(Color.inkSunk))
                .overlay(
                    RoundedRectangle(cornerRadius: 7)
                        .stroke(armed ? Color.inkAlert : Color.inkRuleStrong, lineWidth: 1)
                )
                Button("Keep both") {
                    onKeepBoth()
                }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.inkAccentInk)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 7).fill(Color.inkAccent))
            } else if error != nil {
                Button("Try again") {
                    onRetry()
                }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.inkAccentInk)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 7).fill(Color.inkAccent))
            }
        }
        .padding(.horizontal, inset)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.inkAlertSoft)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color.inkRule).frame(height: 1)
        }
    }

    private var message: String {
        if let error { return "Could not save: \(error)" }
        guard let conflict else { return "Could not save." }
        return conflict.missing ? "This note was removed on disk." : "This note changed on disk."
    }
}

private struct FolderNoteRow: View {
    let note: NoteSummary
    let depth: Int
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button {
            action()
        } label: {
            Text(note.title)
                .font(.system(size: 12.5))
                .foregroundStyle(selected ? Color.inkAccent : Color.inkText)
                .lineLimit(1)
                .padding(.leading, 10 + CGFloat(depth) * 16 + 22)
                .padding(.trailing, 9)
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(selected ? Color.inkAccentSoft : Color.clear)
                )
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 4)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct MarkView: View {
    var body: some View {
        Group {
            if let url = Bundle.main.url(forResource: "menubar", withExtension: "svg"),
               let image = NSImage(contentsOf: url) {
                Image(nsImage: image)
                    .renderingMode(.template)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .foregroundStyle(Color.inkAccent)
            } else {
                Image(systemName: "doc.text")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.inkAccent)
            }
        }
        .frame(width: 14, height: 17)
        .accessibilityHidden(true)
    }
}
