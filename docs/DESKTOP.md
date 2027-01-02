# Inky Letters desktop app — design

Status: side track started 2026-12-26 (D108, D109). The native SwiftUI app at `mac/InkyLetters` is the
long-term desktop replica and editor (S13, D15, D36); the current `InkySync` menu-bar app and
`cmd/inkagent` mirror are the temporary sync bridge (D104) until the desktop app owns the folder itself.
M0 reader and M1 shell parity landed 2026-12-26 (D108, D111); M2 Today + capture landed 2026-12-27
(D112, D116); **the first M3 slice (the note editor) landed 2026-12-30** (D125, D126); **the links and
backlinks slice landed 2026-12-30** (D129, D130); **the note menu slice landed 2027-01-02** (D137,
D138).
This file is the design brief for the desktop app: how it should look and feel, how it maps to the web
UI, and the slow milestone path. `PLAN.md` still owns what and why; settled calls go to
`docs/DECISIONS.md`.

## What it is

A native Mac app that owns a real folder of `.md` files (`~/InkVault`, the local replica) and feels like
the Inky Letters web app, not like a different product. The server vault stays canonical and the single
writer (D2); the desktop app works on the folder in front of it and syncs through the same contract as
every other device.

- **Now:** the reader with the M1 shell, the M2 Today + capture write path, and the M3 slices — the note
  editor, links/backlinks and the note menu (atomic saves and conflict copies, `⌘N` New note, Today's
  Body in place, clickable wikilinks, the Links footer and slide-over, the `[[` picker, the `⋯` note menu
  with Rename in place, Send to slip box, slide-over History and Delete with Undo), sync state from the
  running Go agent (which now turns local moves into server moves), side-track PRs into `main`.
- **Next:** the rest of M3: search, quick switcher, graph, the slip box screen, settings and the desktop
  Trash screen, then attachments.
- **Then:** M4 a Swift sync client held to the shared fixtures (the Go agent stays the sync engine
  until then) and one app with the menu-bar extra (D110).

## The look and feel (from the web UI)

The web app's visual language is settled in D17 and lives in `web/src/app.css` and `mockups/mockups.css`.
The desktop app uses the same tokens, fonts, spacing and tone so switching between the PWA and the Mac
window feels like the same product.

### Tokens

Dark only. Warm near-black field, warm ink text, one amber accent. No light mode, no theme engine.

| Role | Hex | Used for |
|---|---|---|
| `bg` | `#15120f` | the app field and editor background |
| `sunk` | `#100d0b` | sidebar, rails, recessed wells |
| `raised` | `#1c1814` | headers, cards, hover panels |
| `hover` | `#241e18` | hovered rows and buttons |
| `rule` | `#2c2620` | hairlines and borders |
| `rule-strong` | `#40362c` | focused/active borders, stronger dividers |
| `ink` | `#ece5da` | primary text |
| `ink-dim` | `#a99e8f` | secondary text and metadata |
| `ink-faint` | `#8d8274` | tertiary text, placeholders, quiet counts |
| `accent` | `#d9a066` | brand, selected state, focus, links |
| `accent-ink` | `#1b130b` | text on an accent fill |
| accent soft / line | `accent` at 16% / 45% | selected row fill / accent outlines |
| `ok` | `#9bb88f` | synced and healthy state |
| `alert` | `#e08a74` | errors and conflicts |
| alert soft | `#e08a74` at 16% | alert backgrounds |

`Theme.swift` carries the full token table above (`inkBg`, `inkSunk`, `inkRaised`, `inkHover`, `inkRule`,
`inkRuleStrong`, `inkText`, `inkDim`, `inkFaint`, `inkAccent`, `inkAccentInk`, `inkAccentSoft`,
`inkAccentLine`, `inkOk`, `inkAlert`, `inkAlertSoft`). New colours go into `web/src/app.css` and
`Theme.swift` together, never invented in a view.

### Type

The web UI uses system fonts with three roles; the Mac app does the same, with no bundled font.

| Role | Web stack | SwiftUI |
|---|---|---|
| UI | `ui-sans-serif, system-ui, -apple-system` | `.system(size: 13-14)` (default SF) |
| Prose | `ui-serif, Georgia, 'Iowan Old Style', 'Palatino Linotype', serif` | `.system(size: 17, design: .serif)` |
| Mono | `ui-monospace, SFMono-Regular, Menlo, Consolas, monospace` | `.system(size: 11-12, design: .monospaced)` |

- Body prose: 17 pt serif, line spacing 6 pt (the web's `--lh: 1.7`), column capped at 680 pt (`--col`).
- Brand/title: serif, accent colour (`Inky Letters` in the sidebar header).
- Note titles in the column: serif semibold, 22 pt-ish; sidebar rows: UI medium 13 pt with a quiet 11 pt
  folder line in `ink-faint`.
- Paths, folders and metadata read in mono or dim UI; they never compete with the note's words.

### Voice and interaction

The web copy rules (docs/STANDARDS.md) carry over: sentence case, second person, plain words, no em dashes,
no emojis, no exclamation marks. State is never shown by colour alone: the sync dot has a word/tooltip
(`Synced`, `Uploading 3`, `1 conflict`, `Paused`, `Retrying`). Focus is an amber 2 pt ring. Reduced motion
is respected. Text selection works everywhere in the reader; the prose column is the focus.

## Window anatomy

Settled D109/D111: the desktop window is a **Mac split view**, not a copy of the web's rail + slide-over
drawer, in the **C · Compact footer status** mockup (`mockups/desktop.html`): a 260 pt sidebar with the
brand alone at the top (clear of the macOS traffic lights), soft-pill tabs, and the sync state tucked in
the sidebar footer. The reading column stays centered at 680 pt in the detail pane on wide windows.

```
┌─────────────────┬─────────────────────────────────────────────┐
│  [mark] Inky Letters │  Note title                             │
│  Search notes        │  Journal/2026/…                         │
│  [Recents] Folders Tags │  ───────────────────────────────────    │
│  Morning pages    ◀  │      centered serif prose, max 680 pt      │
│  Journal/2026 · 2h   │                                             │
│  On small tools      │                                             │
│  Reading list        │                                             │
│  ─────────────────── │                                             │
│  ● Synced            │                                             │
└─────────────────┴─────────────────────────────────────────────┘
```

### Sidebar (left, permanent, 260 pt)

- **Brand header**: the stencil mark + `Inky Letters` in serif accent, alone on its row, inset 78 pt from
  the left for the window traffic lights. The mockup's compact variant keeps this row calm.
- **Search field**: filters notes by title and path, case- and diacritically-insensitively; with text in
  the field the list becomes flat search results across all notes. (The web's quick switcher and Search
  screen come later as their own surfaces.)
- **Tabs: Recents, Folders, Tags** (D105) as soft pills: active tab uses `accent` text on `accent-soft`,
  inactive tabs are `ink-dim`; Recents is the default.
- **Footer**: a hairline rule, the sync dot and short state (`Synced`, `Uploading 3`, `1 conflict`,
  `Retrying`, `Paused`) in `ink-dim`, with the tooltip carrying the last error or mirror folder path.
  The `+` at the trailing edge opens capture (M2, D112, D116).
  - **Recents** is device-local opening history: newest first, never repeating a path, last 200 kept,
    shown 15 at a time with `Show 15 more`. Each row shows title, `folder · relative age` (`just now`,
    `5m ago`, `yesterday`, `4d ago`, then the date). Tombstoned/renamed/`_ink/` paths are hidden. Stored
    per device in `UserDefaults`, never in the vault.
  - **Folders** is a real tree (D96, D103): closed to the top-level rows until a folder is opened; a row
    shows its last path segment and the count of every note in its branch; expanding shows its child
    folders and own notes; collapsing hides the branch. A `(top level)` row holds root notes. Each row
    later gets the web's `+` to create a note in that folder.
  - **Tags** lists tags with counts, highest first. Selecting one drills into that tag's notes in place
    with the `Showing #tag` / `Clear` header. Tags come from frontmatter `tags:` and inline `#tag`
    syntax, same rules as `internal/vault` (no tags inside code fences or inline code, lowercase for
    matching, nested `a/b` kept).
- **New note** (`+` in the panel head on the web) arrives with editing; read-only for the shell-parity
  milestone.
- Sidebar background is `sunk`, separated by a 1 pt `rule`; the selected row uses accent text on
  `accent-soft`, rounded 7 pt, matching the web's drawer rows.

### Today and capture (M2, landed 2026-12-27, D112, D116)

The M2 slice is drawn in `mockups/desktop-m2.html` and built; the web's daily rules carry over.

- **Today screen**: day header with prev/next pager (`Saturday, 26 December`), mono path
  `Journal/YYYY/YYYY-MM-DD.md`, then the web's two-column cards: left column **Captured today** (the
  `- HH:MM text` entries parsed from the note, plus an `Add to today` accent button that opens capture
  with Today selected) above the **Body** card (the note body read-only in M2); right column the month
  calendar card with a dot on days that have a `Journal/YYYY/YYYY-MM-DD.md` note, today highlighted and the
  current day outlined. The logical day and capture time follow `_ink/settings.md` (`timezone` default
  `America/New_York`, `day_start` 0/3/4) with the same rule as `vault.ComputeToday`; today's file is
  created on the first write, never on a read-only visit. Opening any daily note (Recents, Folders,
  search, Tags, `d`, calendar) shows the Today screen (D116).
- **Quick capture sheet**: centered modal over a dimmed screen (web parity), 590 pt wide, raised with a
  strong rule and shadow; header `Capture` with destination pills and close; serif writing box; destination
  line (`Journal/YYYY/YYYY-MM-DD.md` for Today, `Inbox, waits in the slip box` for Fleeting); hint
  `⌘↩ sends. The day comes from your home time zone.`; Discard and accent Save.
- **Destinations: Today and Fleeting (Inbox) in M2; New note joined in M3a (D125, D126).** Today appends
  a `- HH:MM text` capture line to the daily note (continuation lines indented two spaces, leading newline
  only when the head is non-empty and lacks one). Fleeting derives the title from the text (first line
  stripped of markdown/list markers, first six words, collisions get ` 2`, ` 3`), writes
  `Inbox/<title>.md` with the `fleeting` frontmatter tag, and offers the web's
  `Also log it in today's journal` toggle (off by default) adding `- HH:MM Captured [[Title]]` to today.
- **Entry points:** the `+` button in the sidebar footer, the `n` shortcut, and `Add to today` on the
  Today screen; `d` opens Today. `⌘↩` saves; Escape or close keeps the draft (device-local, like D95);
  Discard clears it. The last destination is remembered. Writes are atomic temp-file + rename (fsync file
  and folder); the Go agent uploads them as normal sync ops.

### Editing (M3 first slice, landed 2026-12-30, D125, D126)

The first M3 slice is the note editor, mockup-approved and built in `mockups/desktop-m3.html` (D126).

- **Mode control:** a `Reading | Editing` segmented pill at the right of the note header, the quiet save
  word beside it; `e` toggles (ignored while typing in a text view). Both modes visible at once, like the
  capture sheet's pills.
- **Writing surface:** the same 680 pt serif 17 pt / 1.7 column as Reading, with the markdown bytes
  visible (markers not dimmed, no live-preview styling yet per D109). The editor is a native `NSTextView`
  in a SwiftUI wrapper; the format bar and properties panel stay for later.
- **Save state:** a quiet word in the note header: `Saving…` while the 500 ms debounce flushes, `Saved`
  at rest, `Not saved` while a conflict or failure holds the draft. Saves are atomic temp-file + rename
  (fsync file and folder), the same writer as capture (invariant 4), flushed when leaving Editing, the
  note, or closing the window or quitting. Disk changes are checked on every save and by the one-second
  poll: a clean draft adopts the disk bytes; a dirty draft pauses saving and shows a banner above the
  note. `Keep both` writes the draft to a sibling conflict copy named like the agent's
  (`Note (conflict YYYY-MM-DD HHMMSS).md`) and opens that copy in Editing; `Use the disk version` arms
  once (`Tap again to discard edits`) then loads the disk bytes. Navigating away, closing the window or
  quitting with an unresolved dirty conflict writes the conflict copy automatically.
- **New note (`⌘N`):** opens the capture sheet with the `New note` pill first (pills: New note, Fleeting,
  Today, web parity); title field (optional, first line used if empty), folder chip listing `(top level)`,
  Inbox and the vault's folders (D96) starting at Inbox each time (D74), also-log toggle; Save creates
  `Folder/Title.md` and opens it in Editing. Folder rows in the sidebar get the web's `+` opening the
  sheet pointed at that folder (D103). Kept drafts cover the title and folder too.
- **Today Body:** on the Today screen the Body card is the writing surface for the daily note in place
  (web parity: DailyScreen renders the editor inline), with the quiet save word in the card head;
  Captured today and the calendar stay. Saves write the raw frontmatter prefix plus the body; a missing
  today file is created on the first body save, never on a read.

### Links and backlinks (M3 second slice, landed 2026-12-30, D129, D130)

The second M3 slice is links and backlinks, mockup-approved in `mockups/desktop-links.html` and built
(D130); the Reading pane is a selectable `NSTextView` so links are real styled links.

- **Clickable links in Reading:** `[[wikilinks]]` are accent with a soft underline; dangling targets are
  quiet with a dashed underline; a tap opens the target note or creates it by the D89 rules (basename-only
  in the source note's folder, path-qualified at that exact path, existing case-folded match opens,
  invalid paths refused, one create per tap). Note embeds render as links; attachment embeds stay literal
  until the attachments slice. External links open in the browser.
- **Footer (web parity):** a hairline bar under the note (Reading and Editing) keeps the web's button, a
  link icon and the backlink count (`1 backlink`), and opens the panel; backlink chips sit on the strip
  below.
- **Links panel:** a slide-over from the right over the detail column, web drawer parity; `Linked from`
  rows open the source note, `Links out` rows open their target or create a dangling one. Row second
  lines show the kind, and for links out the resolved path (`wikilink · Inbox/Reading list.md`);
  dangling rows say `not written yet · click to create`. Empty copy matches the web (`Nothing links here
  yet.`, `This note links nowhere yet.`).
- **`[[` picker in the editor:** typing `[[` opens a picker under the caret outside code fences, inline
  code and frontmatter: title/path matches (case/diacritic-insensitive), empty query lists recent notes,
  a Create note row only for unmatched names (creates the note without navigating), Enter/Tab inserts the
  basename or the vault path when the name is shared, arrows move, Escape closes leaving the typed text
  literal, `|` closes the picker. `![[` and body FTS stay later.
- **Core rules:** link/alias parsing and resolution mirror the Go vault (`internal/vault/parse.go`,
  `resolve.go`) and pass the shared conformance fixture (`internal/vault/testdata/conformance.json`),
  including the `resolve` cases.

### Note menu, slip box and history (M3 third slice, landed 2027-01-02, D137, D138)

The third M3 slice is the note menu at full web parity, mockup-approved in `mockups/desktop-note-menu.html`
and built (D138): `NoteMenuViews.swift` (menu, rename field, delete dialog, toast, History slide-over) and
the core rules in `InkyLettersCore` below. `test.sh` passes 146 tests in 31 suites; the Go agent change
that makes local moves reach the server as `note.move` lives in `internal/agent/moves.go`.

- **The menu:** an ellipsis button at the right of the note header, after the `Reading | Editing` pill,
  opening a popover under it: Rename, Send to slip box (hidden when the note already carries the
  `fleeting` tag), History, then Delete note in alert below a hairline.
- **Rename in place:** the title in the header becomes the field, the path line below previews the new
  file; Enter renames, Escape cancels. It keeps the web's D72 rules (`renameTarget`: folder kept, trimmed,
  `.md` dropped, NFC, empty/dotted/slash/control/over-long refused, a fold-equal live note in the folder
  refused) and moves the file on disk. Links that resolved to the old path are rewritten with a
  byte-preserving Swift port of the server's move rewriting (`RewriteMovedLinksFrom`, D89–D91: basename
  and path wikilinks, embeds, internal markdown links, and the moved note's own self-links), held to
  shared conformance cases; a clash says `A note called <Title> already exists in this folder.`
- **Send to slip box:** web parity (D75): the smallest frontmatter byte edit that adds `fleeting` to
  `tags`, then the move to `Inbox/<Title>.md` when it is not there already; a name already taken in
  Inbox refuses with a toast; the note stays open under its new path and a toast says `Sent to the slip
  box`. The slip box screen itself is a later slice.
- **Local moves reach the server as moves (the Go agent change):** a file rename on disk is not a server
  `note.move` on its own — the agent's folder scan only sees a vanished path and an appeared one and
  would queue delete + create, losing the note's history and turning a racing edit into a delete/create
  conflict. So the desktop hands the move to the agent: before moving a file it writes one intent file in
  the agent directory (`moves/<epochMillis>-<rand>.json` with `{"from", "to", "at"}`, atomic temp-file +
  rename; the folder honours `INK_AGENT_DIR`), and removes it if the move fails. The agent
  (`internal/agent`) consumes intents during its scan, in this order. **Collapse chains first:** while an
  intent's `to` is not on disk and has no pending op, and another intent moves that path onward, it
  follows the chain (`A` to `B` and `B` to `C` before a scan become `A` to `C`) and consumes the later
  intent with it; the folder match below is then checked for the collapsed pair. **Then match the
  folder:** an intent acts only once `from` is gone from disk and `to` is present; it waits while `from`
  is still there and `to` is not, discards an intent that has not matched after 30 seconds (a crashed
  move), and discards it as stale if `from` reappears while `to` exists. **Then settle pending ops:** an
  unassigned update for `from` (an offline edit made before the rename) is dropped so the move can go:
  its words stay in the local bytes at `to` and upload in the follow-up update after the move. A pending
  update that already carries a mutation id is left to push first: the scan also drops this pass's
  create for `to` and delete for `from`, so only the update uploads, the intent waits for the next scan,
  and the move is queued on the post-update head. No assigned op is ever removed (D57's contiguous ids
  hold); if this pass's create or delete already carries a mutation id (an interrupted push), the intent
  is dropped and the pair finishes as delete + create. **Then convert:** the agent cancels the scan's
  pending delete for `from` and create for `to`, queues one `note.move` (base = tracked head of `from`,
  `to_path` set) at the end of the outbox so the other notes' rewritten-link updates upload first, moves
  the mirror state entry to `to`, and deletes the intent. An intent for a note that was never synced (no
  base head) is dropped and the create stands. The moved note's own self-link rewrite and the `fleeting`
  tag are local bytes at `to`: when they differ from the server's move head, the agent queues one
  follow-up update on `to` after the move. Pull skips this device's own log entries (it already applied
  them), so the move log never replays over local bytes. A move that conflicts (stale, exists, deleted)
  keeps the local words: the server copy stays or returns at `from`, the local bytes become a create at
  `to` (or a conflict copy from the server), and a conflict notice is recorded. The desktop's local
  rewriters mean an offline rename or slip-box move is right at once; when the server's move does its own
  rewrite first the bytes match and no second version appears.
- **Delete:** confirms once in a dialog (`Delete <Title>?` — it moves to the app's trash on this Mac and
  can be undone right after), then moves the file out of the vault into the app's own trash folder
  outside it (`~/Library/Application Support/place.grove.inky-letters/Trash/<path>`); the agent sees the
  file leave and pushes the delete, so the server keeps its own tombstone. Undo puts the same bytes back
  at the same path, and the local trash survives a quit; a desktop Trash screen is a later slice.
- **Toast:** the web's inverted ink pill at the bottom centre of the window with the accent Undo; it
  stays until the next notice or action (web parity), not on a timer.
- **History:** a slide-over from the right, the same shape as the Links panel (one slide-over at a
  time). Versions newest first with the web's exact row labels: `formatWhen` times (`Today 09:41`,
  `Yesterday 18:02`, `Dec 2`, adding the year when it is another year), `versionKindLabel` kinds
  (`Created`, `Edited`, `Restored`, `Moved`, `Deleted`, `Captured`), and `deviceLabel` devices (this
  device's name, `Another device`, `Changed on disk`, `Imported`, `Renamed links`, `Reindexed`). The
  head version says `This is the current version.` with no Restore action; selecting an older version
  shows its line diff against the one before it (3-line context, `+2 −1 lines` summary) and
  `Restore this version`, which arms the accent confirm banner (`Restore <when>?` / `This writes a new
  version on top of today. Nothing is removed from history.`). Restore writes the chosen bytes to the
  file through the same atomic writer, so the agent pushes it as an ordinary version on top. Versions
  and contents come from the server named in the agent's `status.json` (`GET /api/versions/{path}`,
  `GET /api/contents/{hash}`) over the tailnet; offline the panel shows the web's line (`History needs
  a connection to your server. Your notes keep working offline.`).

### Detail column (right)

- **Daily notes** (`Journal/YYYY/YYYY-MM-DD.md`) switch the detail pane to the Today screen (D116).
- **Reading mode** (now): note title + path header (`title` serif 22 pt, path mono 11 pt faint), a hairline
  rule, then the note body in the centered 680 pt serif column with selectable text. Markdown renders
  inline-only for now; headings/properties/lists/renderers expand with the reading panes.
- **Editor** (now, D125, D126): the same column becomes the writing surface; the web's Live Preview (D3)
  is the target feel, but the first editor is a native SwiftUI text surface (D109). `e` toggles
  Reading/Editing.
- **Empty state**: quiet `doc.text` icon, `Choose a note to read`, and the mirror folder path in mono.
- **Links and backlinks** (landed M3b, D129, D130): the hairline footer bar with the backlink count and
  chips, and a slide-over Links panel over the reading column; see the Links and backlinks section.
- **Note menu** (designed M3c, D137): the `⋯` button at the right of the note header opens Rename, Send to
  slip box, History and Delete note; History is a slide-over from the right over the reading column.

### Menus, shortcuts and native Mac behaviour

The web keyboard map (D98) adapted to macOS menus:

| Action | Shortcut | Notes |
|---|---|---|
| Quick switcher | `⌘K` | later; searches notes and files |
| Command palette | `⌘⇧P` | later; grouped commands |
| Search | `⌘⇧F` | later; full search screen |
| New note / capture | `⌘N` / `n` | `⌘N` opens capture as New note; `n` opens capture on the remembered destination |
| Daily note | `d` | opens Today (M2); `⌘↩` saves capture, Escape closes keeping the draft |
| Toggle Reading/Editing | `e` | toggles a note between Reading and Editing (ignored while typing) |
| Graph | `g` | later |
| Settings | `⌘,` | own Settings scene; mirrors web Settings sections |
| Sync now / Open folder / Pause | menu items | while the Go agent owns sync, commands forward through the agent's `control` file |

The window uses a unified dark titlebar that blends with the `bg` field (no bright toolbar band). The app
gets standard macOS menus (File, Edit, View, Window, Help) and a real Settings scene once there is anything
to configure. `Cmd+Q`, window close, and standard text editing keys behave like a Mac app.

Until the desktop app replaces it, `InkySync` stays as the menu-bar extra. When it replaces the temporary
mirror, the desktop app absorbs that menu-bar extra: one app, window plus menu bar extra (the stencil
mark and sync state/controls), so sync status stays visible when the window is closed (D110).

## Editing direction (D109)

- **SwiftUI editor first**, not an embedded web editor and not TextKit 2 live preview on day one. Writing
  must work and save before the live-preview polish.
- **Files are the contract**: the app reads and writes `~/InkVault` directly while the Go agent mirrors
  the folder. It never talks to the server as a second writer (D2); when the sync decision moves to Swift,
  it must pass the shared JSON sync fixtures with the TypeScript client (D36).
- **Saves are atomic**: debounced temp-file + rename (fsync the file and directory), matching the server's
  invariant 4. Never truncate a note in place.
- **Never lose a word**: if the file changes on disk while the app is editing (the agent pulling a remote
  update, or another tool), do not silently overwrite. Refresh or surface the change; conflict copies
  from the agent (`Name (conflict …).md`) are ordinary notes and stay visible.
- **New notes** go through the same path: create at a unique file (probably `Inbox/` for quick capture
  and folder rows for New note), never overwrite.
- **Reading mode** stays a separate view of the same bytes; no re-serialisation of frontmatter or
  markdown (the server owns those rules).
- Live-preview rendering (in-place rendered markdown with markers on the active line) is a later upgrade.
  Try native SwiftUI styling first and reassess; reach for TextKit 2 or an embedded
  CodeMirror/WKWebView editor only if native styling is not close enough (D110).

## Parity map with the web UI

| Web surface | Desktop plan | Status |
|---|---|---|
| Shell / Rail | Mac split view sidebar (D109, D111) | **landed** M1 |
| Drawer > Recents / Folders / Tags | Sidebar tabs with the same rules | **landed** M1 |
| NoteColumn + ReadingPane | Detail reading column, tokens/type/width | **landed** M1 |
| EditorPane + FormatBar + PropertiesPanel | SwiftUI editor, then format bar/properties | editor **landed** M3a (D126); `[[` picker **landed** M3b (D130); format bar/properties later |
| CaptureSheet | Centered modal; `+`/`n`; Today + Fleeting (Inbox) in M2, New note in M3a | **landed** M2, New note **landed** M3a (D126) |
| Switcher / Command palette / CommandList | `⌘K`, `⌘⇧P` | M3 |
| SearchScreen (word + related by meaning) | `⌘⇧F` | M3 |
| DailyScreen | `d` Today screen; any daily note opens it; Body edits in place | **landed** M2; Body **landed** M3a (D126) |
| SlipBox | Inbox / fleeting notes flow | send to slip box **landed** M3c (D137, D138); screen later |
| GraphScreen | `g` graph (device graph layout) | M3 |
| Links / backlinks + History / Trash | reading footer + slide-over Links panel, `[[` picker; slide-over History | links/backlinks **landed** M3b (D130); History **landed** M3c (D137, D138); Trash later |
| Conflict screen | conflict summary and resolution; agent keeps both | later |
| Settings / Updates | Settings scene (`⌘,`) with mirror/device/storage | M3 |
| Attachments (images/audio inline) | mirror attachments first (agent is notes-only) | M3, after editing lands |
| Sync engine | Go agent until M4; then Swift sync client held to shared fixtures (D36, D110) | decided (M4) |

## Milestones (slow, side-track PRs)

- **M0 — Reader (landed 2026-12-26, D108):** Swift Package + `.app` build script, native window reading
  `~/InkVault`, searchable `.md` list, note reading in the estate palette, agent status in the header,
  app icon from the master SVG, Swift Testing checks.
- **M1 — Shell parity (read-only, landed 2026-12-26, D111):** the Mac split-view shell in the picked
  C · Compact variant: 260 pt sidebar, brand alone up top, soft-pill Recents/Folders/Tags tabs, sidebar
  footer sync state, centered 680 pt reading column. Pure logic in `InkyLettersCore` (TagParser,
  FolderTree, NoteRecents) with Swift Testing checks. New note (`+`) waits for M2.
- **M2 — Today and capture (landed 2026-12-27, D110/D112/D116):** Today screen with Captured today,
  Body and month calendar; centered quick capture modal with **Today** and **Fleeting (Inbox)**
  destinations (New note waits for M3); the first write path, using atomic temp-file + rename, kept
  drafts and `n`/`d`/`⌘↩` keys. Pure logic in `InkyLettersCore` (Daily, Capture, VaultWriter) with Swift
  Testing checks. Mockup: `mockups/desktop-m2.html`.
- **M3 — General editing and the rest of navigation:** the SwiftUI note editor with atomic saves, new
  note, Reading/Editing toggle (`e`), note menu; then search, quick switcher, graph, slip box, settings,
  history and trash (links and backlinks are the second slice below). Attachments join after editing
  lands (D110): extend the Go agent to mirror them and render images/audio inline. **First slice landed
  2026-12-30 (D125, D126, `mockups/desktop-m3.html`):** the editor with the `Reading | Editing` pill,
  serif column with visible markers, quiet save word and conflict copies, `⌘N` New note in the capture
  sheet with its folder chip and folder-row `+`, and the Today Body card writing in place; the note menu
  and the rest follow. **Second slice landed 2026-12-30 (D129, D130, `mockups/desktop-links.html`):**
  clickable wikilinks in Reading, the Links footer strip and slide-over panel, dangling link create and
  the `[[` link picker in the editor. **Third slice landed 2027-01-02 (D137, D138,
  `mockups/desktop-note-menu.html`):** the `⋯` note menu at full web parity — Rename in place with shared
  D89–D91 link rewriting, Send to slip box, a slide-over History with line diff and restore, and Delete
  to the app's trash with an Undo toast; the Go agent consumes move intents so a local rename syncs as one
  `note.move`.
- **M4 — Swift sync client (decided):** replace the Go agent's sync role with a Swift sync client held to
  shared JSON sync fixtures with the TypeScript client (D36); the Go agent stays the sync engine until
  then. The desktop app absorbs the menu-bar extra, replacing `InkySync` as one app (D110).

Each milestone lands as its own small PR with tests and a decision/docs update when a call is made.

## How the code is laid out

```
mac/InkyLetters/
  Package.swift          Swift Package (macOS 14+, Swift 5 language mode); core library + app + tests
  Sources/InkyLettersCore/   pure, testable logic: VaultReader, VaultWriter, AgentStatus, TagParser,
                             FolderTree, Recents, Daily, Capture, NoteEditor, VaultIndex (with NoteCache and
                             VaultWalk, D132), LinkRewrite, NoteRename, FrontmatterEdit, AppTrash,
                             NoteHistory, MoveIntents
  Sources/InkyLetters/       SwiftUI app: InkyLettersApp, ReaderView, TodayView, NoteTextEditor,
                             NoteMenuViews, LinksPanelView, NoteReadingView, ReaderModel, Theme
  Sources/InkBench/          load timings: `swift run -c release InkBench <vault>` (D132)
  Tests/InkyLettersTests/    Swift Testing checks for InkyLettersCore (test.sh wraps CLT plugin path)
  build.sh               swift build -c release, assemble mac/build/InkyLetters.app, render AppIcon.icns
  test.sh                runs the tests (handles Command Line Tools' Testing macro plugin path)
  render_app_icon.swift  draws the master SVG to AppIcon.iconset sizes
```

- `InkyLettersCore` never imports SwiftUI; it owns paths, reading, parsing and later sync logic so it is
  testable and reusable. Link rewriting and rename planning are held to the shared conformance fixture
  (`internal/vault/testdata/conformance.json`, `rewrite` cases) next to the Go and TS readers (D138).
- Views stay small; a view reads state and calls methods. In this Swift toolchain **only** Command Line
  Tools is installed, so `@State` and similar SwiftUI macros are unavailable; use `ObservableObject` +
  `@Published` / `@ObservedObject` / `@StateObject` (which work) until full Xcode is installed.
- Env overrides for development: `INK_VAULT` (mirror folder) and `INK_AGENT_DIR` (agent status/control).
- No new dependencies without a `STACK.md` row; system frameworks (SwiftUI, AppKit, Foundation) need no
  rows. `make check` covers Go/web; a `mac` CI job on a hosted macOS runner runs `mac/InkyLetters/test.sh`,
  `mac/InkyLetters/build.sh` (with bundle checks) and `mac/InkySync/build.sh`. It cannot check layout or
  real window behaviour; UI parity stays with mockups and her.

## Settled calls and what is still open

Settled 2026-12-26 (Q&A round 38, D110):

- **Mockup pass first** before the M1 split-view shell is polished (D31); chosen at round 39 (D111):
  **C · Compact footer status**, 260 pt sidebar, soft-pill tabs, sync state in the footer, reading column
  centered in the detail pane on wide windows.
- **Live preview:** native SwiftUI styling first, then reassess TextKit 2 vs an embedded editor.
- **Post-M1 order:** Today + capture before general editing; attachments after editing lands.
- **M2 design (round 40, D112):** Today as drawn (cards + calendar); centered capture modal; destinations
  Today + Fleeting (Inbox), New note later. Landed 2026-12-27 with the build calls in D116.
- **Sync:** stay with the Go agent until M4, then a Swift sync client held to shared fixtures replaces its
  sync role.
- **Menu bar:** the desktop app absorbs `InkySync`'s menu-bar extra (one app, window + menu bar extra).
- **Xcode:** stay on Command Line Tools; install only when a real blocker shows up.

Settled 2027-01-02, building the note menu slice (D138):

- **Rename core:** `NoteRename` + `LinkRewrite` port the server's move planning and `RewriteMovedLinksFrom`;
  the shared conformance fixture gains `rewrite` cases read by both Go and Swift tests.
- **Slip box tag:** `FrontmatterEdit.addTag` is a byte-faithful port of the web's `addTag`/`setProperty`.
- **App trash:** `AppTrash` moves the file to the app support Trash (`INK_TRASH_DIR` override), numbers a
  second copy of the same path, and restores with a no-clobber move; after Delete the next note opens.
- **History:** reads `status.json`/`config.json` for the server and `state.json` for the device name;
  `HistoryClient` + `VersionHistory` port the web labels, dates, Myers diff, 3-line context and restore.
- **Go agent:** `internal/agent/moves.go` consumes move intents (chain collapse before match, folder
  match, 30 s staleness, pending-update ordering), push results record the move head and queue one
  follow-up update when local bytes differ, conflicts keep both sides, and pull skips this device's own
  log entries.

Settled 2027-01-01 (Q&A round 56, D137), the note menu mockup:

- **Menu button:** the `⋯` at the right of the note header, after the mode pill.
- **Rename:** in place in the header, with the path line previewing the new file.
- **Delete:** the file moves to the app's own trash folder outside the vault; Undo restores it from there.
- **Toast:** stays until the next notice or action.
- **History:** a slide-over panel from the right.

Settled 2026-12-30 (Q&A round 54, D129), the links and backlinks mockup:

- **Links panel:** slide-over from the right, opened from the footer bar.
- **`[[` picker:** rides along in this slice.
- **Row detail:** kind plus resolved path, as drawn.

Settled 2026-12-30 (Q&A round 53, D125), the M3 first-slice editor mockup:

- **Mode control:** the `Reading | Editing` pill at the top right of the note header, beside the quiet
  save word.
- **Writing surface:** serif column, markers visible (no dimmed markers, no live preview styling yet).
- **Save state:** the quiet word in the header; a banner when the file changes on disk.
- **New note:** the capture sheet with a New note pill first, folder rows get `+`.
- **Today Body:** edit in place in the Body card.

Still open (settle when the milestone gets there):

1. **Shared sync fixtures:** where the JSON cases live and which client tests consume them before M4.
2. **Attachment mirroring details:** which types/sizes, full mirror vs on-demand, when M3 reaches
   attachments.
3. **Menu-bar extra specifics:** what controls live there once the desktop app absorbs it.
