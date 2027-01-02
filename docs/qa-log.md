# Q&A log

Append-only. Every round of questions and Autumn's answers, in her words, so a later session can see what
was actually said and not just the decision that came out of it. New rounds go at the bottom; old rounds are
never edited.

## Round 1 — 2026-12-18 — the big forks

Before the questions: a survey of the note-taking landscape and sync engines was presented (now
`docs/RESEARCH.md`), plus the argument that a server-authoritative version log is *more* robust than a
client-side three-way diff, because the "base" in a snapshot-based diff is a device-local copy that can be
lost or drift, whereas a base hash names a real version on the server, so the server still holds base, head
and incoming for an explicit three-way merge.

**Q: What should it be called?** (Options: Quire, Vellum, Commonplace, Margins, Folio)
> "debating between folio and margins"

**Q: How offline should it really be?**
> "a combo of 1 and 4.... i feel like eventually i want a desktop app for this. but web now can work"

(1 = full offline editing in a PWA: whole vault cached in IndexedDB + outbox. 4 = a desktop app that keeps
a real folder of .md on disk, plus a server for syncing.) → D4.

**Q: Which sync engine architecture should we build from the ground up?**
> "ok i like the vibes of option 1 but like... i feel like option 2 is more robust right?"

(1 = server-authoritative version log. 2 = AmberSync-style client three-way diff with a snapshot.) After the
teaching answer: **"Server version log, merge on request"** → D2. Three-way merge survives as an explicit
conflict action against the authoritative base.

**Q: What is the writing surface?**
> CodeMirror 6 Live Preview → D3.

**Q: Pick the "good parts" that must exist on day one.**
> Wikilinks + backlinks, Force-directed graph, Full-text search, Daily notes, Tags → D5.

**Q: A blend, or a pairing? (Folio / Margins names)**
> Margio — "hold on u kinda cooked with this one....." → D1.

### Her framing, worth keeping

- On AmberSync: "i say failed. it wasnt excactlt FAILED i hust ever finished it" — it is unfinished prior
  art, not a failure. The engine it built (client snapshot + three-way diff + conflict copies) is what we
  are deliberately simplifying away from, not what disproves the idea.
- On the project itself: "its like obsidian, the note taking editor, but only the good parts, without all
  the extra bits, and focused in on what i need." "same principles as obsidian. everything is a markdown
  file. we have rich formatters and live visuals and stuff. we use d3 force for a graph like thing like
  polaris has. and we will likely bring some AI into the flow with this." "we could integrate with all of
  our apps. sepia. pixelsort go. harbor. outpost. everything. we can unify all the docs into one flow."

## Round 2 — pending

See `PLAN.md` "Open questions (Q&A round 2)": identity lock, vault layout (flat vs folders), importing an
existing vault, attachments, AI first feature, integrations, desktop app shape, phone capture default.

## Round 2 — 2026-12-18 — import, integrations, desktop, capture, taste

**Q: Which vault? (three `.obsidian` folders found on disk)**
> AutumnsGarden. Note: "a test folder first like ambersync"

(`~/AutumnsGarden`: 2,110 `.md`, 2.6 GB; Journal 1.7 G, thumbnails/ 376 M, Archive 170 M; 1,011 notes with
wikilinks, 383 with `![[embeds]]`, no canvases; dataview / Raindrop highlights / quickadd / daily notes in
Journal/2026. AmberSync Test Vault on Desktop has 1 note.) → D11.

**Q: Import scope?**
> "Markdown only first, attachments later" → D11 (no `thumbnails/`, no `.obsidian/`).

**Q: How should other services get their docs into the vault?** (files / ingest API / mirror / later)
> "An ingest API: POST /api/ingest" → D14.

**Q: Desktop app shape?**
> "A real local-folder replica, like Obsidian". Note: "i dont like the vibe of tauri. we can explore our
> options later for this one" → D15.

**Q: Phone default?**
> "Quick capture box, appends to today's note". Note: "this is alos open ended - im not quite SURE YET but
> this is our chance tpo make a really nice gesture to ingest stuff into" → D16.

## Round 3 — 2026-12-18 — identity, layout, attachments, AI, and the taste calls

(Questions 1–5 of round 2 of the Q&A tool; listed here in the order asked.)

**Q: Identity lock?** (Tailscale-User-Login on everything except /healthz / on /api only / Host+Origin only)
> "Tailnet identity on everything except /healthz" → D9.

**Q: Vault layout?** (folders Obsidian-compatible / flat Bear-like / fixed app folders)
> "Folders allowed, Obsidian-compatible" → D10.

**Q: Attachments?** (images day one / text-only / images + PDFs)
> "Images from day one; PDFs later" → D12.

**Q: AI slice first feature?**
> "Ask your notes — Q&A that cites [[notes]]". Note: "and this one is open ended on purpose" → D13.

**Q: Desktop layout?** (three panes / writing-first panes on demand / two panes + drawers)
> "Writing-first, panes on demand" → D17.

**Q: Theme?** (dark only estate / warm paper light / both follow system)
> "Dark only, estate palette" → D17.

**Q: Markdown extras?** (multi-select)
> Task lists, Frontmatter properties (YAML), Highlights + callouts, Embeds, Math + syntax highlighting —
> and: "we can bring in pela, pele, i think is what its called.... its a damn.... mermaid chart rendered
> made by the team at obsidian but its open source" → D17. (The thing is **Mermaid**, the open-source
> diagram-from-text renderer that Obsidian itself supports; not made by Obsidian.)

**Q: Editor modes?** (Live Preview + Reading / + source / live only / + split preview)
> "Live Preview + Reading mode" → D17.

**Q: Quick capture gesture?** (composer sheet / share target / voice-first / sheet + share)
> "A composer sheet: type, send, it's in today's note" → D16; the gesture stays open-ended.

## Remaining, deliberately open

See `PLAN.md` "Remaining questions (deliberately open)": capture gesture beyond the composer sheet, desktop
toolkit (not Tauri), ingest order among the four services, daily-note folder default, attachments second-pass
sizing.

## Round 4 — 2026-12-19 — the name, again

Margio "sucks" as a name; she wants something better. Four rounds of candidates were offered (page and
margin words, growing things and domestic words; then dreamy and sleep words; then light and air words).

> "Reverie feels kind of nice. I mean... I am tracking down my thoughts over time. I could say I slept on it
> or something. It is a service in the grove but im not sold on the idea for that one anyways."
> "Not doing it for me. Let's keep drafting. Feel... dreamy" / "No not actually dream. Just stay dreamy.
> That's the vibe im liking."
> "Let's just call it reverie for now. It's likely going to change again. I'm gonna sleep on it. It just
> still doesn't feel right. I like how obsidian feels in the mouth. It also feels like it fits what the app
> does. It's like taking down the notes and stuff. It just feels right"

Read: the atmosphere she wants is dreamy and soft; the mouthfeel she wants is Obsidian's (firm, mineral,
rhythmic, a material that suits taking notes). → D21 (working name only).

## Round 5 — 2026-12-19 — the mockups, first feedback

She went through the interactive mockups (`mockups/`, PR #4) and answered in prose. Working name for now: "the
notebook". Her words, by theme:

**Capture and the slip box.** "I really like the quick capture vibe... I'd like it to capture an individual
note, not just append to the daily note." / "what if we did that [a Zettelkasten]?" She watched No Boilerplate
(Tris Oaten) on Obsidian for learning: fleeting notes, atomic notes, a slip box, building up a vault. Capture
destinations: "new note, add to daily note, etc." / "I think that appends to the journal with the specific
date is an option that we can toggle, default to being off." The Earlier today list: "not super sold."
Wants "suggested bookmark additions" in the editor.

**Smart links.** A contact book with names auto-linked to People notes; fleeting-to-permanent triage; similar
notes by embeddings. Concern: a decision model "is limited to about 256 options". The graph "is not that
useful" because she is "bad at cross-linking", so surface connections instead (suggested links). The mockup
graph "doesn't look like real d3" (it is a hand-rolled deterministic layout standing in for it).

**Margin notes.** Inspired by theverge.com and her `vines` feature in grove.place (Lattice repo). Markdown
form: a superscript caret and a number, `^1`, pointing to the margin. A toggle in a (very big) settings panel.

**Top bar and editor.** Sync status "preferably smaller, and preferably less spacing" next to copy link and
the writing/viewing toggle (she likes copy link, will rarely use view mode, wants it kept). An overflow menu
for hidden tools. The title gets clipped: "word wrapping... 2 or 3 lines". She likes chips, properties, Mermaid,
table, math, highlighted code and the callout; wants a smart keyboard-accessory bar like Obsidian's (also in
quick capture: bold, italic, annotation caret) as shortcuts and a bar. The "little comment box" would look
better as a callout. Widgets "via fenced backtick blocks", with a variety.

**Navigation and screens.** Likes the bottom nav (items not final) and "especially" the always-visible + in
the middle. New note should be easy, with a way to choose the folder. Note list should show nesting; the
Folders tab should show nested folders ("Journal 2026"). Likes backlinks, word count, history, daily note
with timeline, search, conflict ("looks like a diff"), trash, sync/settings, first sync. Did not know where
the search folder/tag chips come from (they are vault-derived filters; now labelled). Wants FTS5 plus "magic".
Needs "a big settings panel". Icons: "You're more than welcome to use Lucide icons... That's like house icon
pack." A desktop app (MacBooks, Mac mini) that syncs files for faster reads is a future item (D15).

She said she would sleep on it and send more tomorrow. → D22 to D26 (all proposals; she has not said yes to
the specifics, only to the direction), mockups and plan docs updated. The name stays open (D21).

## Round 5b — 2026-12-19 — a command palette

> "what about a command palette like obsidian and vscode have?... maybe we swipe down from the top bar area?
> ... we could show the panel properly open, of course, but i mean like i won't be able to do the action here.
> ... that's where we can put a little bit of everything. it'll be nice to add features into there"

→ D27. The mockup shows the palette open (Command palette tab, or the handle on the phone top bar).

## Round 5c — 2026-12-19 — palette details

> "it doesnt need the 'commands' pill in there. we could have it be plus on the plus button as well! im ok with
> multiple invocations. and for the commands at the top.... YES. we have a way to show recent uses, and a way to
> 'pin' by holding down on a command and selecting a button. and YES itll be a way to quick compose with ai
> tasks as well for sure for sure. like i said. we add a function to the app, and the command ends up here"

Read: the + button also opens the palette (read here as a hold; tap still captures). Pinned and Recent sit at
the top; holding a command pins it. AI tasks (compose, summarize, turn into tasks) are commands. Rule: every
new function in the app registers a command. → D27 updated by D28.

## Round 5d — 2026-12-19 — settings navigation

> "i dont like the settings menu. i'd rather it be nested menus with a bac button than a weird pill thing at the top"

→ Settings is now a grouped list of sections; each opens its own page with a back button, on phone and desktop.
No decision needed (layout only); noted here so the pill row is not brought back.

## Round 5e — 2026-12-19 — the slip box, Literature, Harbor and Glimmer

> "it dosent need ot be a dialy nudge sort of thing. i dont want this to feel like a chore. and let it go is an
> archive thing. ... we have two apps i want to integrate here. harbor, and glimmer. ... glimmer has plans to have
> future consumers where their app gains a mini glimmer to basically do the read aloud pipeline there. i want that
> as a part of this notebook app as well"

Answers to the three slip-box questions: no daily nudge (it must not feel like a chore); "Let it go" archives;
Literature is a shelf for what she reads and listens to.

> "proposal one sounds amazing. dont want it to feel like too much - just a light touch ... harbor and glimmer both
> are going ot need full markdown export support ... i want ALL my homelab apps to have good markdown export ...
> this will become the central markdown repository. proposal 2. this makes a lot of sense. proposal three. yes."

> "i think we have an embed player in the iframe, that when started has the iframe like sticky on the top ...
> and does the glimmer highlighting in the reader experience." On Literature: "option a ... a settings toggle ...
> maybe at some points i want highlights to go to the slipbox automatically. maybe at another point i want it to
> just get logged and nothing more."

→ D29 (Literature and the Listen player). The slip box loses its counts, banner and daily framing; the rail shows
a quiet dot, not a number.

## Round 5f — 2026-12-19 — SQLite or markdown as the truth

> "see just about every app i use is basically a sqlite DB that carrys all the info. makes backing up super
> easily. but the plan for this is a big bundle of markdown files. should we have a sidecar-like sqlite DB ...
> or sqlite first where all data lives in the DB but can easily be exported ... or like.... just markdown? ...
> will it be RIGHT for the goal of this app."

→ Answered in conversation; D30 (proposed) keeps D8 and adds a one-file backup bundle. Open for her to confirm.

## Round 5g — 2026-12-19 — reachability, books, two storage modes

> "how do u get to the literature panel.... we need to make sure every panel has a way to actually GET TO IT. ...
> how do we open the settings panel? obviously this stuff could be opened from the command palette... sure. but
> like. we need an obvious way in."

→ D31. The phone tab bar gains More; the laptop rail gains Literature. A walker test (still to write) should fail
if any screen cannot be reached from visible controls.

> "storing the actual damn books in here. that might be a much later thing but... epub support???? ... or we could
> just have it shell out entirely to glimmer and be like 'wanna read this epub? open it in glimmer'"

> "i think we do a test where we build it to be markdown first but have a mode where you can be sqlite first. ...
> imagine one day i bring this to a real service. we could just easily port the sqlite first method to being d1 ...
> so maybe we have both approaches supported? from the get go? would that be difficult?"

→ Answered in conversation. D32 (proposed): books stay in Glimmer for now. D30 is not changed: a storage
interface is kept narrow so a second backend is possible later, but only the files backend is built first.

## Round 5h — 2026-12-19 — storage settled

> "oh yeah omg i totally forgot about the entirety of the sync engine when it comes to supporting file changes and
> stuff. oh yeah. markdown would be like 200x easier when it comes to that. we keep sqlite going, and sure, it can
> sync with our engine as well. but maybe yeah that d1 business can stay super super far out of the way. and thats ok."

→ D30 confirmed by her; D33 records what stays out of scope.

## Round 5i — 2026-12-19 — open questions answered

> "for 1 the standard approach. the goal here is the editor feels so nice that i never need to type that syntax
> anyways so i'd rather long term compatibility."

→ Margin notes are stored as standard footnotes `[^1]` (D34).

> "lets do harbor first. it already has enrichments of data and so on."

> "3. whatever is cheapest and best on openrouter. nova provides embedding tools for our usecase ... if we end up
> with a chat interface - itll use nova for the loop, and the latest deepseek v4.1 flash 1214 model. also thru
> nova, thru openrouter."

> "the title, metadata, frontmatter, all of it should try and keep them in sync in as magical of a feeling as
> possible. i always struggle to keep my frontmatter properly sorted and if it could be automatic? that would be
> amazing. harbor already does a system like this where its enriched ... daily notes. im in EST, so we can
> default it to that. templates.... maybe, but a further out thing. ... link stuff, we can do an audit i guess ...
> i want to use more markdown syntax but i want to make it as easy to do as possible without remembering nuanced
> syntax. ill likely start using this MAINLY first ... i can manually import those later. ... phone storage ...
> obsidian is kind of a load on demand thing.... this whole thing might end up being a lot of browser cached
> data lol."

→ D35 (ingest order, embeddings and models, automatic frontmatter, EST daily notes, templates deferred, link audit,
phone storage open). Next topic she chose: the desktop app.

## Round 5j — 2026-12-19 — desktop, phone storage, a capture door

> "we can do option a, with option d as a future target. i do want to try development in swift again. ... selective
> sync.... yeah. that makes somewhat sense. im still not the most sure about this whole bulk syncing to a phone
> idea. that part is worrying me a bit. i want this app to feel lightning fast. the faster it loads, the better.
> because i think fast, and i want to record as soon as i think of it. that might also mean we need a way to do a
> shortcut on ios quick capture or something where i can write in there and it auto lands to a specific folder ...
> we did a quick capture shortcut for harbor where we launched a cloudflare worker and it handled ingestion and
> connection with the potato over tailscale ... theres a bearer in the shortcut on the device it was super
> convenient. what if we had something like that, but for this????"

→ D36 (desktop), D37 (phone storage and speed), D38 (a capture door modelled on Harbor's).

> "oh also for mac keeping all notes locally- yes. but its an option if that makes sense. its all an option."

→ D39.

> "separate worker for sure for sure. i'd also say inbox is the default landing spot, because then we get our slip
> box view where i can easily move it back and forth later. we need to make sure that view can put things into
> folders"

→ D38 settled on both points (below); the slip box gets a folder picker.

## Round 5k — 2026-12-19 — the shared export shape

She asked for the shared export shape to be drafted, with questions. Answers (all recommended options):
- Frontmatter keys: Obsidian-style (`title`, `created`, `updated`, `tags`, `aliases`, plus `source_app`,
  `source_id`, `source_url`).
- Folders: per app under `Literature/`; non-reading Harbor items under `Saved/<kind>/`.
- Re-sending: the app owns only its marked sections and never touches text around them.
- Attachments: text first, files later.

→ D41 and `docs/EXPORT.md`.

## Round 5l — 2026-12-19 — the day boundary

> "lets do the day boundary. im in atlanta ga. make sure its configurable so if i move i can change it"

Answers: the new day starts at midnight (3 am and 4 am are choices in settings); one home time zone for every
device; stored in the vault. → D42.

## Round 5m — 2026-12-19 — highlights made while listening

She asked to settle where a highlight made while listening goes. Answers (all recommended options):
- Glimmer owns the highlight and pushes the updated export to the notebook straight away.
- Highlighting in one of her own notes wraps the sentence in `==highlight==` in the note itself.
- Feedback is a tiny toast with Undo; playback never pauses.

→ D43.

## Round 5n — 2026-12-19 — phone cache and the transit path

> "we can use gzip. i think the phone keeps maybe a medium amount of stuff by default. things like note text
> obviously. titles. today, recents, bookmarks, and a rolling history of maybe the past 200 notes ive opened. its
> either 200 or a cap of a certain size amount because some of my journals are 'auto journals' ... a couple thousand
> words ... i bet most of that size is coming from attachments. not text. ... we should add batch bodies endpoint
> to the plan. even if the measurements show it wont help a lot right NOW i might scale this and add image
> support later ... having a great transit endpoint makes things better when its needed."

→ D44.

## Round 5o — 2026-12-19 — pi-review on PR #4

pi-review found that D36 to D40 contradicted settled docs (D4, BUILD invariants 10 and 12, the PLAN intake sheet),
that three places in the mockups still showed the day boundary as open, that filing from the slip box left a
duplicate, that a repeat highlight corrupted markdown, and that `Saved/<kind>/` used free text in a path. All were
fixed; D45 is the superseding entry. No new answers from her.

## Round 6 — 2026-12-19 — the buildout phases

> "i want to start using this project as soon as possible with very clear buildout phases in a well written
> plan doc. lets make sure our plans align with this goal. we will need to get the release cycle setup quickly,
> same with meridian, homelab, etc etc, like all the other homelab projects, so i can start using it as soon as
> i can. i want o use this."

Answers:
- First usable cut, what has to be true before switching day to day: **just write and sync** — editor, note
  list, daily notes and capture, offline on the phone, import and backups; links, backlinks, tags, search and
  the graph come after she is already living in it.
- The real vault (AutumnsGarden): **as soon as it is safe** — import once write, sync and a restore drill pass,
  and keep Obsidian around while the rest lands.
- On the Mac: **the installed PWA**; the D36 folder agent and the SwiftUI app stay later.
- Phone capture in the first cut: **the composer sheet plus the slip box**; the Worker capture door waits.

→ D46, the seven phases in `PLAN.md`, and `docs/BUILD.md` §8 regrouped under them.

## Round 7 — 2026-12-20 — the name, settled: Inky Letters

She wanted to hold off building until the name was right, and asked for a fresh round: paper writing, recording
what is going on in life, a second brain, a little dreamy, simple wording, nothing fancy.

> "the name for this project kind of highkey sucks. ... the vibe is.... paper writing. a place to write down
> whats going on in your life. a place to record all your knowledge, like a second brain. the vibe can be a
> little bit dreamy as well. nothing fancy on the wording - simpler is better. but margio? horrible name. it
> was a fun quip my friend arturo came up with when i asked him either margins or folio and he was like
> 'combine them lol' and i did and it kind of sucked so .... lets try and come up with a better name"

The candidates went through page and book words, the slipbox/container family, warmth and the letter vein:

> "i like the vibe of slipbox as well, maybe not the explicit name but like. some thing like it"
>
> Folio: "this is still the best one but im still not SUPER SOLD ON IT"
> (what Folio was missing) "It needs more warmth"
> Leaves: "still not super sold on these"
> "i like the vibe of letters. maybe something in this vein? they are a bunch of letters afterall"
> "what if it was like... inky letters or something? that sounds a little cheesy but it sounds nice enough.
> im ok with a two worder"

She settled on Inky Letters with a short internal name:

> "Inky Letters, and we can hjave the internal name just be 'ink' so make it simpler. tha way we dont need
> complex naming for our internal mechanisms"

→ D47 (supersedes D1, closes D21).

## Round 8 — 2026-12-20 — the three sync gates (G5, G11, G12)

Asked with previews before the sync spike froze the contract; she chose the recommended option on all three:

- **G5 — daily note and capture**: **add the `note.append` op** (no `base_hash`; server appends to the current
  head in one transaction; `create_if_absent` for today's note). → D56.
- **G11 — one conflict blocks every other note**: **order per path**, not globally (a conflict is recorded and
  blocks only its own path; other paths keep syncing; the resolution is a new outbox entry). → D57.
- **G12 — server restored from an older backup**: **epoch + cursor check** (an instance id minted with
  `ink.db`, sent as `X-Ink-Epoch`; a cursor above the server's `head_seq` counts as the same signal; the
  client diffs and re-pushes, never wipes). → D58.

## Round 9 — 2026-12-21 — the S4 gates and the mockup questions

Asked after PR #17 merged the design agent's S4 states. The mockup captions' `ask` questions for screens
after S4 stay open for their own slices (capture, slip box, More, Literature, palette, search, switcher,
graph, conflict, trash, first sync, links-and-history wording).

- **Mockups:** approved as the UI spec for S4. **Rail icon set:** keep as drawn (notes, search, today, slip
  box with dot, literature book, graph, plus, settings; logo on top).
- **G6 audit:** yes, read-only dry run over AutumnsGarden now (counts only). Ran 2026-12-21 over 2,107 notes;
  results in `docs/BUILD.md` §3.
- **G22 note title:** the filename.
- **G13 logs:** note paths are allowed in the server's logs on the box; note content and secrets still never
  logged.
- **D35 frontmatter:** the app maintains created and updated plus tags and aliases, sorted, unknown keys
  and their order untouched; an automatic rewrite is a version.
- **Editor:** edit a property in place; removing a property is Undo, not a confirm; a deleted margin note
  renumbers the rest; the format bar stays on desktop too; suggestion chips show only while paused; tasks
  stay tickable in Reading mode; note list keeps bookmarks above three tabs (Notes, Folders, Tags).
- **Remote images (G13):** one tap each, one at a time; no same-site allow.
- **Updates screen:** own page under App; Update now is one tap; no dot anywhere outside the page; the build
  is named by its image name (r74.4e8c9f1) as drawn.
- **S4 shape:** one PR, not split.
- **Potato:** yes to checking S3 on the box and updating the homelab docs (already recorded there in
  homelab `bd2c986`; live on `r95.94674d0`).

→ D65, the G6 rules in `docs/BUILD.md` §3, and the log rule in `CLAUDE.md` / `docs/STANDARDS.md`.

## Round 10 — 2026-12-21 — using S4 live

Her report after opening the deployed S4 (`r110.adcc2a7`) and creating notes in `Inbox/`:

> "ok i can create notes. but i cant... remove notes! theres no way to do that lol. ok well at least it
> RENDERS. it orks better than nothing. but it doesnt work super well. i wnat that quick capture
> gesture/movement. i want that."
>
> "also theres no wayt to change the title on a note lol"
>
> "also i cant really.... see the full update panel? lol? also... we dont HAVE to rush to s6. what did we
> just do... s3? is s6 actually next? i want to ensure we are following the plan"

- **Plan check:** confirmed from `PLAN.md` — S4 just landed; the plan's next slices are S6a, then S8a, S8b,
  S10, S3b (v0.1.0). The updates panel was a real bug (panel clipped, no scroll) and is fixed in PR #19.
- **Next session:** a small **note-menu slice first** (rename + delete), then S6a as the plan says.
- **Rename:** the title is the filename (G22); changing the title renames the note, and **incoming basename
  wikilinks in other notes are rewritten now**, not left to S5.
- **Delete:** confirm once, tombstone, Undo in the toast; a Trash screen to browse and restore comes later
  with S8b (G3).

→ D70.

## Round 11 — 2026-12-21 — the S6a capture and slip box gate

Asked with previews before any S6a code, the gate questions the mockups left open:

- **Capture default destination:** **remember the last destination** (New note, Fleeting or Today) on this
  device; a fresh install starts on the note-first New note (D22).
- **Journal toggle:** the "Also log it in today's journal" toggle stays **off by default**; a new note or
  fleeting capture lands only in its own file, and flipping the toggle also appends the dated `- HH:MM`
  line to today's journal.
- **Folder picker:** a new-note capture starts the picker at **Inbox each time**, even after choosing
  another folder last time (destination memory is separate from the folder choice).
- **Empty slip box:** one quiet line ("Nothing waiting here."), no nudge, no count, no streak.
- **Potato:** leave the box where it is for now (no deploy of the merged scroll fix or note menu yet).

→ D74.

## Round 12 — 2026-12-21 — S6a plan review and taste calls

Asked with previews after the S6a plan review, before any S6a code:

- **Today screen:** the drawn dashboard with a live body: day pager, Captured today card, month calendar,
  and the Body card is the live-preview editor for the daily note (the file is created on the first
  keystroke).
- **Desktop shortcut:** `n` opens the capture sheet when focus is not in a field.
- **Slip box actions:** open, Move to folder, Let it go (to `Archive/`), and Send to slip box in the note
  menu; suggestions, Later and Literature wait for S5/S11.
- **Go:** start building S6a.

→ D75.

## Round 13 — 2026-12-22 — the S8a conflict calls and the potato refresh

Asked with previews after S6a landed, before any S8a code:

- **Clean merge (G7):** a conflict with no real clash offers one-tap Merge from the banner; real clashes
  still open the three-way view.
- **"Keep theirs" wording:** the button says "Keep theirs", with the hint "Your version stays in history
  and can be restored." beside it.
- **Conflict view:** the mockup as drawn (Base / Yours / Theirs columns with change marks and Keep mine /
  Keep theirs; Merge opens per-hunk choices and a result preview; Save and sync; phone shows the three as
  tabs).
- **Potato refresh:** refresh the box now with what was merged. Done the same day: `r117.149a2f5` →
  `r136.8ff0e45` (scroll fix, publish guard, note menu and S6a), `/healthz` ok, homelab page and README
  digest updated in the same pass.

→ D77.

## Round 14 — 2026-12-22 — the S8a plan review

Asked after the handoff read and the S8a plan review, before any code:

- **Conflict banner placement:** "Settings > Sync only" — the mockup as drawn; the red dot on Settings is the
  cue to go there.
- **Go:** "Go: build S8a".

→ D78.

## Round 15 — 2026-12-22 — the S8b plan review

Asked after the handoff read and the S8b plan review, before any code:

- **The plan review and step list:** "lets do it. lets do it all please" — plan review accepted as
  presented, including gzip folded into S8b, the in-tree device index for G1, and the judgement calls in
  D79.

→ D79.

## Round 16 — 2026-12-22 — the S8b taste calls

Asked with previews during the S8b build:

- **History placement:** "Both" — a History tab beside Links in the note drawer, and a History row in the
  note's ⋯ menu that opens the same view as its own screen.
- **Trash entry points:** Settings > Your data + the phone's More tab (no list footer button).
- **First-sync screen:** shows automatically on a fresh device, and stays reachable from Settings > Your
  data afterwards.

→ D81.

## Round 17 — 2026-12-23 — the S10 backups go-ahead

Asked after the handoff read and the S10 plan review, while she was under the weather and wanted easy steps:

- **S10 start and Cloudflare:** "thats relatively easy actually. you can use CF for all the cloudflare
  stuff, the cli, its super easy to use and perfect for this. lets make it happen. get started right away"

→ The `ink-backups` bucket, its scoped token and the rclone remotes were created with the `cf` CLI; the
S10 calls (crypt remote and key custody, bundle layout, 04:10 + jitter, `backup_age` tile vital, drill
shape) are D83.

## Round 18 — 2026-12-23 — the phone PWA frame (issue #30)

Her report after S10 went live, when asked what the next slice should be:

> "also once we are done - what is the next slice of work. something i can say we need is that on mobile....
> when i install inky as a PWA, the top and bottom parts of hte ui get kind of blurred and pushed up/down
> like the chrome is stretched a little thin, if that makes sense. its kind of like... the top part isnt
> usable either?? like the UI doesnt fit right i dont know a better way to describe it than that
> unfortunately. but the pwa isnt like... a perfect experience yet"

→ Filed as issue #30 and taken as the next slice before the S3b import: safe-area insets now grow the phone
chrome (top bar, tab bar, toast, note menu) instead of squeezing it, every screen pads its own top and
bottom, the body no longer bounces, and inputs are 16 px so iOS does not zoom on focus (D84).

## Round 19 — 2026-12-23 — the iOS bottom band on the installed app

After the r177 deploy and the stale PWA was reloaded:

> "look at this. these are the new ones. its better, but notice how much space is now empty at the bottom?
> the top looks sright. but now the bottom looks bad."
> "notice how much of the space is now empty at the bottom?"

→ The dead band was the iOS 26 standalone viewport short by the top inset (the `black-translucent` status
bar meta plus `100dvh` at launch). D85 switches the status bar style to `default` and sizes the installed
app with `100vh` in standalone mode, so the bottom sits flush; existing Home Screen icons keep the old meta
until re-added, so the CSS carries them.

## Round 20 — 2026-12-23 — the small PWA update fix

> "lets do the small pwa update please."

→ D86: a cold open silently refreshes and reloads a stale cached shell once (guarded per build in
sessionStorage), a visible "A new version is ready" update bar with an Update button appears on every
screen whenever the shell is stale, reloading flushes any pending save first, and the Settings > Sync
banner and Reload stay. Two things she noticed while testing go on the list: folders in the drawer cannot
be expanded to see their notes, and the app claimed offline with no way to force a reconnect.

## Round 21 — 2026-12-23 — the phone says Offline and the notes will not sync

Her words while testing the installed PWA:

> "for some reason.... the damn app wont sync with the potato? ive got some notes stored locally on the
> phone, right now, adn im like... let me see if theyre synced. and they ARENT!! the app even says its
> offline. there is no way to force it to try and reconnect"

Asked whether Tailscale was connected:

> "yeah tailscale is on. i wouldnt be able to see the app if it wasnt on"

→ The server was healthy and `tailscale serve` had the `:8902` rule; one phone note had reached the server
at 21:17 UTC. The real bug was in the server's JSON: a sync pass with nothing new answered `"ops": null`
instead of `[]`, which crashed the client's `pull()` with a TypeError that the loop reported as Offline.
D87 fixes the empty arrays in the stores/engine, gives Settings > Sync honest reasons (offline vs server
refused vs server error), a **Waiting to send** count and **Sync now** / **Try again** buttons.

## Round 22 — 2026-12-23 — the wikilink picker and dangling links

Her note while planning what comes next:

> "lets add this to the plan. if i have a document [[wiki linked]] and i tap it, and there is no note with its titled, i have... no way to create a note. also there is no way to select files. what if we had an overlay when i tuped in "[[" and it starts like a mini command palette or something under the cursor to show options based on fts5 searched text?"

→ D88: tapping a dangling `[[Note]]` creates and opens it; typing `[[` (or `![[`) opens a mini
command-palette overlay under the cursor searching notes/files via FTS5 (and the replica offline), with a
create-new row when nothing matches. Planned into S5/S6b in PLAN.md and docs/BUILD.md.

## Round 23 — 2026-12-24 — the S5 plan review

Asked after PR #38 merged, before S5 code:

- **Scope:** "Full S5 slice" — everything in the reviewed plan, ahead of S3b import.
- **Offline backlinks on a medium phone:** "Sync full link index" — complete backlinks offline, accepting
  the replica/sync work; not the partial-held-bodies option.
- **`![[Note]]` transclusion:** "Inline in Reading, card in editor" — Reading renders the body inline;
  live preview shows a compact embed card.

→ D89.

## Round 24 — 2026-12-24 — swipes on the phone

Her note while going around the app:

> "there's no way to swipe to go to the previous panel. I feel like that's a super standard feature in Obsidian. ... Being able to swipe to bring in menus, that sort of thing. Swipe down to close things. And yet, I can't do any of that on the app. Let's see if we can add as much of this as we can."

→ D94: swipe right goes back, swipes open and close the note list and links panels, and swipe down closes the
capture sheet without ever dropping typed words.

Later the same day, told that Close dropped typed words:

> "yes, fix the capture sheet so Close doesn't discard typed words"

→ D95.

## Round 25 — 2026-12-24 — #34 folders, and the S3b test folder

Asked via the question tool after verifying the r223 deploy:

- **Next up:** "Issue #34, then S3b" — the Folders tab expansion first, then the real vault import.
- **#34 look:** "Expandable folder rows" — tap a folder to expand its notes inline in the Folders tab,
  keeping Folders and Tags separate, rather than jumping to the Notes tab filtered.
- **S3b first test folder:** "Yes, Desktop Test Vault first" — the Desktop AmberSync Test Vault, then a
  small real folder copy she picks before the real AutumnsGarden pass.

→ D96.

## Round 26 — 2026-12-24 — S3b plan review

Asked via the question tool after #41 was released green:

- **S3b plan:** "Go, full list" — the importer dry-run/apply, CLI, docs, cutover runbook and PR as listed;
  nothing runs against the real vault until she checks the test-folder report.
- **Skip rule:** "All hidden trees + thumbnails/" — skip anything dot-prefixed (`.obsidian`, `.trash`,
  `.claude`, `.wrangler`, `.DS_Store`) and `thumbnails/`.
- **Test folder:** "lets add a few notes of various kinds and states to the test vault as well, its a
  bit sparse right now."

→ D97.

## Round 27 — 2026-12-24 — what comes after v0.1.0, and the S6b plan review

Asked via the question tool after v0.1.0 and the handoff:

- **Which slice first:** "S6b then S3c" — search, quick switcher and command palette, then straight into the
  attachments pass.
- **Quick switcher:** "Notes + short command list" — notes by fuzzy title with a handful of commands under
  them, and the full grouped palette behind a leading `>`.
- **Search filters:** "Add tag: and path: operators" — typed operators on top of the Folder and Tag chips.
- **Related by meaning:** "Include the embedding index ... but we use openrouter thru nova, look at
  projects/nova" — the embeddings decision is pulled forward into S6b, computed through Nova's embed
  contract on OpenRouter rather than a local Ollama.
- **Capture sheet command mode:** "Type / in an empty sheet" — a leading slash turns the empty capture sheet
  into the command list.

Then, on the revised plan and the meaning index:

- **S6b plan:** "Go, both PRs" — the device search/switcher/palette PR first, then the meaning index PR,
  then S3c.
- **Embedding model:** "perplexity/pplx-embed-v1-0.6b" — Nova's own default, 1024 dims, cheap enough for a
  whole-vault backfill.
- **Boundary:** "Yes, write the boundary" — the outbound boundary goes into `homelab/docs/ink.md` with its
  changelog line; she adds `OPENROUTER_KEY` to `~/ink/.env` and triggers the real backfill.

→ D98.

## Round 28 — 2026-12-25 — deploying S6b and the meaning index backfill

Asked via the question tool after #45 and #46 merged:

- **Deploy S6b now?** "Deploy it now" — trigger the watcher on the potato, verify `/healthz` and
  `/api/status`, and record the deploy in the homelab docs.
- **The backfill:** the option asked as "You add the key, I run the backfill" (Autumn adds the key, the
  agent runs the command) — she put `OPENROUTER_KEY` on the box through the paste-window workflow (file →
  file, never in the transcript); the agent ran `ink embed` (dry run), then `-apply`, then verified the
  rerun was a free no-op.

→ D100; deployed `r265.45c07ff`, schema 3, 7,419 chunks embedded for $0.0130.

## Round 29 — 2026-12-25 — the S3c gates and the nightly backup's shape

Asked via the qna tool before the S3c attachments pass and the backup rework began: the handoff's four
S3c gates, plus the backup question that came up once ~1.7 GB of attachments made 30 nights in R2 cost
~54 GB.

- **Image types:** "All four (PNG, JPEG, GIF, WebP)" — matching what sync already accepts for pastes.
- **Path layout:** "Mirrored folder tree" — each image imported at the path it sits at beside its note,
  so every existing link resolves untouched; over flat content-addressed names, which would rewrite
  ~1,277 bare-name links inside the notes.
- **Over 8 MiB:** "Raise the cap to fit them" — so the cap grows to 64 MiB (the largest file is a
  47.1 MiB `.m4a` recording).
- **Voice memos:** "Include m4a now" — audio joins the pass.
- **Backup shape:** "Lean local + incremental R2" — 30 daily db+vault bundles on the potato beside the one
  live `blobs/`, and R2 keeps only the latest bundle plus the blobs copied once by hash; chosen over
  30 full bundles local + 1 full bundle in R2 after the potato's upstream measured ~17 Mbps (a full
  bundle nightly would be ~14 min of uploading).

→ D101 (the S3c calls), D102 (the backup shape).

## Round 30 — 2026-12-25 — the Folders tab in the real vault

Seen in her screenshot of the synced vault and said directly:

> "those folders aren't hiding behind a collapse properly! it should feel like a top view only until i
> open things up."

→ D103: the Folders tab is a real nested tree, closed to the top level until a folder is opened.

## Round 31 — 2026-12-25 — the real attachments apply on the box

Asked via the qna tool after the box dry run over `~/ink-import-stage` (rest of the round 29 gates already
answered):

- **Apply the real attachments pass now?** "Apply now" — with the report in hand (1,356 files, 1,674.6 MiB;
  1,319 png, 7 jpeg, 30 m4a; 0 over the 64 MiB cap; 4 unsupported left behind; 0 collisions). Applied on the
  live vault: 1,356 attachments, 1,335 blobs, 1,732,553,542 bytes; rerun a no-op; dangling attachment
  targets 1,267 → 79. The nightly backup ran right after: `backup ok: ink-2026-12-25.tar.gz (26M), 1198
  note(s), 1335 blob(s), 0 old remote backup(s) removed, 0 old local backup(s) removed, remote r2inkcrypt:`
  with `r2inkcrypt:blobs/` holding all 1,335.

→ D101 landed on the box; deployed `r286.d24f368`.

## Round 32 — 2026-12-26 — the Mac mirror for the camera transcripts

Asked via the qna tool right away after her request for a temporary Mac menu-bar app that mirrors ink into
a folder on the filesystem (so CameraSync's journal transcripts upload themselves):

- **Folder:** "~/InkVault" (user note: "configurable, right now it will be option 1") — a fresh mirror
  folder, with CameraSync's `journal_base_dir` repointed to `~/InkVault/Journal`.
- **Direction:** "Two-way mirror" — downloads server changes and uploads local edits/new files; on a real
  conflict keep both (server head at the path, local words saved beside it as a conflict copy).
- **Attachments:** "Notes only" — just the `.md` files for now.
- **Menu bar look:** "Icon + status text" — short live status beside the icon, menu with Sync now, Open
  folder, Pause, Start at login, Quit.
- **Where the code lives:** "In the ink repo" — new branch, Go sync agent + Swift menu-bar wrapper, tests,
  decision and PR; the early D36 agent.

→ D104.

## Round 33 — 2026-12-25 — the Notes panel's flat tab

Seen in the sidebar and said directly:

> "the notes view on the sidebar. it has the three tabs, two of which make sense but the one that just
> shows a little bit of everything? in a row? feels strange"

Asked which tab it was via the qna tool (previews of all three): "Notes (flat list)". Asked what the panel
should be instead: "Flat tab becomes Recents", with the note: "maybe we just show like 15 and have it
paginated or something?"

→ D105: Recents / Folders / Tags, Recents device-local and paginated 15 at a time; tag drill-down in Tags.

## Round 34 — 2026-12-26 — InkySync's menu bar mark

Asked for a stencil icon of the Inky Letters icon and for the "Synced" text to go, because it was taking
up more room on the bar than she wanted. Shown four cuts at 18 and 22 pt on dark and light bars; picked
"C · page outline + solid i" (confirmed via a re-ask after she answered "the last one"). Asked whether
words stay for the busy states: "Icon-only always".

→ D106.

## Round 35 — 2026-12-26 — the S7 graph gates and plan review

Asked via the qna tool with previews after the #55 deploy started and the Plan/S7 review was presented
(the mockup's three `ask` questions, two findings from counting the real vault, and the full step list):

- **Graph mockup:** "Approved as drawn" — the gate for S7 (side panel with scope, folders, Help me connect
  and Display; the zoomable canvas with a card; the List view).
- **Folder grouping:** "Full folder path" — the real vault is 1,198 notes under `Journal/` (814 at the
  root, 266 in `Journal/2026 Autumn…`, 85 in `Journal/2025 Autumn…`, 31 in `Journal/Trans…`) and 2 in
  `Inbox/`, so top-level grouping would colour one cluster for 1,198 notes; each folder path gets its own
  colour and shape and cross-folder edges become the rarer, weaker ones.
- **Suggested links:** "Selected note only" — the dashed amber lines come from `GET /api/related` for the
  selected note (online only, no server change), not a whole-vault suggestion edge set.
- **Accepting a suggestion:** "One tap adds [[Target]] at the end" — an ordinary edit, its own line at the
  end of the note, one new version, undoable in history.
- **Orphans:** "Keep, off by default" — 468 of 1,200 notes (39%) have no links at all, so the ring is a
  toggle that starts off.
- **One note / empty vault:** "As drawn" — a single lit point and one sentence, first run offers Write the
  first note.
- **S7 steps:** "Go, full list" — every step as listed, no trimming.

→ D107 (the S7 graph calls).

## Round 36 — 2026-12-26 — starting the native desktop app on the side

Asked right away when she said she wanted to start building the desktop app on the side, slowly, as her
first Mac app beyond menu-bar utilities:

- **Build setup:** "Swift Package + build script" — `mac/InkyLetters` with `Package.swift`, `swift build`,
  tests and a `build.sh`; works now with Command Line Tools, Xcode can open it later.
- **First milestone:** "Reader first" — a real window on `~/InkVault`: searchable note list, read a note in
  the Inky Letters look, agent sync status in the header; no writing yet.
- **Sync ownership:** "Decide after the reader" — the Go agent stays the sync worker for now; native Swift
  sync is settled when editing arrives.
- **Workflow:** "Side branch, small PRs" — work in the ink repo on its own slices with tests and docs.

→ D108.

## Round 37 — 2026-12-26 — desktop app UI direction and next slice

Asked via the qna tool with previews after the desktop reader landed (#57), on her steer that the desktop
UI should feel similar to the web UI:

- **Window layout:** "Mac split view" — a permanent sidebar plus the note column, closer to Mac apps than
  the web's rail + slide-over drawer, while keeping the web's tokens, type and sidebar content.
- **Writing surface:** "SwiftUI editor first" — native SwiftUI text editing with saves, reading mode
  separate; embedded CodeMirror or TextKit live preview decided later.
- **Next slice:** "Shell parity first" — reshape the reader into the split-view shell with
  Recents/Folders/Tags tabs (still read-only) before adding writing.

→ D109; design brief written to `docs/DESKTOP.md`.

## Round 38 — 2026-12-26 — the desktop open questions

Asked via the qna tool with previews against the open questions in `docs/DESKTOP.md` (D109):

- **Shell mockup:** "Mockup pass first" — 2-3 frames at real size before polishing the M1 split-view shell.
- **Live preview:** "Native styling, then reassess" — try SwiftUI styling first; TextKit 2 or an embedded
  CodeMirror view only if it is not close enough.
- **Feature order:** "Today + capture first" — after M1 shell parity, Today/daily notes and quick capture
  into today's note or Inbox before general editing.
- **Sync ownership:** "Swift sync client eventually" — at M4 as planned, held to shared fixtures; Go agent
  stays the sync engine until then.
- **Menu bar:** "One app, window + menu bar extra" — the desktop app absorbs InkySync's menu-bar extra.
- **Swift timing:** "At M4 as planned".
- **Attachments:** "After editing lands (M2)" — then extend the agent and render inline (now after the
  editing milestone in the reordered M2/M3 sequence).
- **Xcode:** "Wait for a blocker" — stay on Command Line Tools until a real need appears.

→ D110.

## Round 39 — 2026-12-26 — the M1 shell mockup

Shown `mockups/desktop.html` (three split-view frames at real size, synthetic notes, in the browser) and
asked via qna:

- **Shell variant:** "C · Compact footer status" — 260 pt sidebar, brand alone at the top, soft-pill tabs,
  sync state in the sidebar footer.
- **Wide window column:** "Centered in the detail pane" — 680 pt column centered in the right pane.

→ D111; M1 shell parity implemented in `mac/InkyLetters`.

## Round 40 — 2026-12-26 — the M2 Today + capture mockup

Shown `mockups/desktop-m2.html` (Today screen and two capture sheet frames in the C shell, synthetic
notes, in the browser) and asked via qna:

- **Today screen:** "As drawn: cards + calendar" — web parity cards in the right pane.
- **Capture style:** "Centered modal" — the web-parity raised sheet over a dimmed screen, not the
  floating top panel.
- **Destinations for M2:** "Today + Fleeting (Inbox)" — New note waits for M3.
- **Her note:** "but not build yet. just update the plans and commit everything and we stop here for the
  night after a push. i need to go to sleep" — so M2 is designed and planned only for now.

→ D112.

## Round 41 — 2026-12-26 — the graph look after the real vault

After the S7 graph deployed (`r315.390a3dd`), she looked at it on her real vault:

> "this feels horrible"

Asked via qna with the diagnosis (fit-shrunk positions while the dot radius stayed in layout units; 23
folders cycling seven colours and six shapes; 334 labels on degree ≥ 4 hubs; 593 orphans in a halo):

- **Whole vault:** "Small dots, zoom to read" — dot and label sizes constant on screen, labels on
  focus/hover and when ≤ ~40 notes are in view; local scope draws bigger dots.
- **Grouping:** "Two levels: Journal/2026, …" — cluster by the folder's top two segments so a year's month
  folders share a colour.
- **Orphans:** "Tiny dots always" — always drawn as tiny grey dots; the chip rings them.
- **Shapes:** "Circles, colour only".
- **Plan:** "Go, fix the look".

→ D113.

## Round 42 — 2026-12-27 — the v1.0.0 release gate

After the r338 deploy and the four drills passed, asked via qna:

- **Tag:** "Tag v1.0.0 now" — on `3109759`, the deployed commit; the repo docs PR follows.
- **Changelog:** "Backfill + release line" — the homelab README changelog gets the missing 2026-12-26
  entries (r300, r315) beside the v1.0.0 line.
- **What next:** "S11 ask your notes" — when she is ready; provider, model and scope approved at
  scheduling.

→ D114.

## Round 43 — 2026-12-27 — the D113 graph on the real vault, after deploy

With the graph-look deploy live on the potato (`r338.3109759`, the first time the D113 look reached her
vault), she looked at the Graph screen and sent a screenshot:

> "LOOK AT HOW MUCH COOLER THIS LOOKS"

The real vault drew as 8 clusters (Journal/2024 345, Journal/2025 331, Journal/2026 Auto 266,
Journal/2026 138, Journal/2025 Auto 85, Journal/Trans 31, Inbox 2, Journal 2 — 1,200 notes), with 593
orphans as tiny grey dots. The D113 look stands as built; no follow-up asked.

Note: D113 said the real vault's folders become 7 clusters; the count is 8 (the list above). The rule
stands, only the number was off — corrected in D115.

→ D113 (confirmed on the real vault).

## Round 44 — 2026-12-28 — the S11 gate (ask your notes)

Presented the S11 plan review (the tree vs. the spec): `decide` is the typed-decisions API (a
choice/probability, not prose with citations) while nova v0.5.0's chat seam is `provider/chat` over
`provider/openrouter`; the server has no outbound calls and no secrets today, and `OPENROUTER_KEY` is
only read by `ink embed -apply`; the index stores vectors but not chunk text; notes edited since the
last embed are invisible to retrieval; no caps, citation rule or eval existed yet. Asked via qna:

- **Where the answer runs:** "Server + app panel" — `POST /api/ask`; the key enters the container env
  and the boundary is rewritten in the service doc first; the panel works on web and phone.
- **Answer model:** "Sepia's pin: `deepseek/deepseek-v4.1-flash-1214`" — through OpenRouter, dated and
  pinned, the same key and model Sepia already uses.
- **Retrieval shape:** "Meaning only, top 8 chunks (≤ 5 notes)" — the question embedded with
  `perplexity/pplx-embed-v1-0.6b`, the best 8 chunk matches from at most 5 notes as context.
- **Citations and the panel:** "Search panel, inline `[[links]]` + sources list".
- **The eval:** "Retrieval + citation metrics, no judge" — synthetic fixture corpus (~15 notes, ~10
  questions): recall@8 ≥ 90%, every citation resolves, ≥ 80% cite an expected note; one real run
  recorded.

→ D117.

## Round 45 — 2026-12-28 — the ask panel mockup

Shown `mockups/ask.html` (Search screen with the ask card: desktop variants "under the search bar" and
"at the bottom", phone frames for answered / asking / off). Asked via qna:

- **Layout:** "Tweak it (say what)" → she asked to see the mockup first, it was opened in the browser,
  and then: "oh that looks great. no no that looks perfect."
- **When ask is off:** "Hide the panel (as D117 says)" — offline, no `OPENROUTER_KEY` or an empty
  index, the card is simply absent; Search reads as it does today.

→ D118.

## Round 46 — 2026-12-28 — the capture sheet's missing hand

Reported from the Today page's quick capture (her words):

> "i just typed out a quick note, from the today page in the app. i wanted to link a note. i type in
> "[[" like i can in a real note, and expected the preview thing to come up. no way to do it! also,
> thsi isnt directly related but is in the same surface, there is no way to use formatting tools like
> in our editor, nor upload a photo, in that quick capture gesture!"

Plan review found the capture sheet is a bare textarea, and photo upload exists nowhere in the web app
(not in the note editor either — only imported attachments render). Asked via qna:

- **Photo attach scope:** "Capture + editor" — one shared helper; the FormatBar gets the same photo
  button so notes and captures both get images.
- **Capture toolbar:** "All nine + photo" — exact editor parity (bold, italic, highlight, code, link,
  tag, task, callout, margin note, photo).
- **Desktop app:** "Web now, desktop later" — the Mac InkyLetters capture follows in a desktop pass.

→ D119.

## Round 47 — 2026-12-28 — the capture parity mockup

Shown `mockups/capture-parity.html` (capture sheet with the `[[` picker open; capture sheet with a
photo chip; phone sheet; the editor's FormatBar with ＋ Photo). Asked in chat after she opened it:
"yeah that looks good!"

→ D119 (approved as drawn).

## Round 48 — 2026-12-28 — merge and deploy the ask and capture work

After both PRs went ready:

- **PR #67 (S11 ask your notes):** "merge it in please!" — merged by the agent as a one-off.
- **PR #68 (capture parity):** "merge it and get it deployed on the potato" — merged and deployed:
  `r371.e152769` (S11 + capture parity; the container recreated once from the synced compose so
  `OPENROUTER_KEY` reached the server env, index refreshed with 23 new chunks, ask boundary already in
  `homelab/docs/ink.md`).
- The live ask returned 502; the fix went through #69 (stage logging; `reason=index`) and #70 (sort ask
  chunks in Go; the container's 16 MiB tmpfs could not hold SQLite's sort over vector blobs), deployed
  as `r376.11ec6d2` — three live questions answered with cited sources, memory 8.7 MiB.

→ D119 deployed; S11 done and live.

## Round 49 — 2026-12-28 — the capture sheet jumps with the keyboard

Reported from her phone:

> "so when i open ink on my phone, and i get into the quick capture box, it kind of like... the ui like
> JUMPS up to the top of the screen, with the first box of the quick capture box being like all the way
> at the top of the screen, and then the keyboard appearing jars it again to be like super crushed down
> to the bottom. the navigation in the PWA feels kind of awful around that area. can we investigate and
> see if we can make it feel a bit better? like a proper app? feel free to research online if u need"

→ D120. The sheet was anchored to a full-height layout viewport while iOS shrank only the visual viewport
and panned the page to reveal the focused field. It now tracks the visual viewport, sits on top of the
keyboard, and pre-lifts without a focus scroll.

## Round 50 — 2026-12-29 — the S12 gate (the ingest API)

Presented the S12 plan review (the tree vs. the spec): the `/api/ingest` guard and `TestIngestGuards`
exist and expect 405 because no handler is registered; the single write path (`sync.Engine.ApplyLocal`)
already attributes writes to a device and `versions.device` already names `ingest:<service>`; there is no
token storage, no slug/frontmatter/section code, no integration docs and no homelab boundary. Gaps the
spec left open: §4 "writes/overwrites" vs. D41 managed sections, which folders a service owns, the
response shape, how `{title, body, metadata?}` becomes a file, and slug collisions. Asked via qna:

- **Token storage and rotation:** "look at how harbor does tokens. i wanna do it like that.
  projects/harbor" — hashed tokens in SQLite, minted/rotated/revoked one service at a time, plaintext
  shown once.
- **Which service first, and order:** "Glimmer, then Harbor".
- **Overwrite rule and path ownership:** "Two modes by folder" — `services/<service>/` is the service's
  whole-file note; EXPORT.md folders (`Literature/<App>/`, `Saved/<kind-slug>/`) use D41 frontmatter and
  marked sections, and her edit inside a marked section is a conflict; a token may write only its own
  folders (never `_ink/`).
- **The boundary paragraph in `homelab/docs/ink.md`:** "Write it with this PR" — she reads it before any
  app is wired to send.
- **How far to go outside the ink repo:** "Also adapt the exporter" — Glimmer's exporter is adapted in
  its own repo, worked in a worktree.

→ D122.

## Round 51 — 2026-12-29 — the capture sheet drops behind the keyboard

Reported from her phone, with a screenshot:

> "Issue with our recent work making the keyboard and ui agree. Now, when I open the quick capture method,
> it'll snap up to the top like it should but then it'll snap below the keyboard and I can no longer see it
> at all"

→ D123. The phone sheet hangs from the top and no longer positions itself from the keyboard's height.

## Round 52 — 2026-12-30 — the Harbor notebook export gate

Presented the plan review for Harbor's half of the shared export shape (the second app on the ingest door,
after Glimmer): the door already owns `Literature/Harbor/` and `Saved/`, and Harbor's export today writes
`library.json` / `markdown/NNNN-slug.md` / `bookmarks.html` with no adapter for this shape. Live library at
the time: 1,500 items (1,491 live, 9 soft-deleted) — article 762, video 431, product 211, paper 30, book 22,
movie 14, image 11, podcast 6, recipe 5, tweet 3, place 3, note 2; 937 with reader markdown (19.5 MB),
1,295 summaries, 383 notes, 268 highlights on 98 items, 2,194 tags, 0 media. Asked via qna:

- **Which kinds go under `Literature/Harbor/`:** "Read, listen & watch" — article, book, paper, podcast,
  video and movie; every other kind goes under `Saved/<kind-slug>/`.
- **Which marked sections a note carries:** "All four" — summary, notes (her Harbor note), content
  (reader markdown), highlights.
- **How the export is reached on the CLI:** "A format on export" — `harbor export --format notebook
  [--out DIR] [--push]`: one export command, one contract doc.
- **How far the first rollout goes:** "Deploy and push all" — merge, deploy, mint the `harbor` token into
  `~/Harbor/.env`, and push the whole library into the real vault.
- **After staging the first export — does `content` fall back to the extracted text?** "Reader markdown
  only": 132 videos carry the raw YouTube page script as their extracted text (78 MB), so the staged export
  was 102 MB with the fallback against ~16 MB without it; `content` is the reader's markdown and nothing
  else.

Judge call recorded in D124: a note over the door's 1 MiB cap is written without its `content` section,
never truncated (2 items have reader markdown over 900 KB).

→ D124. Harbor PRs #199 (the export), #200 (reader markdown only).

## Round 53 — 2026-12-30 — the M3 editor mockup

`mockups/desktop-m3.html` (four frames in the C shell, synthetic notes) for the first M3 slice, the
note editor. Asked via qna; for the header control she said "open it for me. i cant answer this before
seeing it", and after it opened:

> "Pill at top right"

- **Where the Reading/Editing switch lives:** the `Reading | Editing` pill at the top right of the note
  header, beside the quiet save word.
- **Writing surface:** serif column, markers visible.
- **Save state:** quiet word in the header (`Saving…` / `Saved`), a banner when the file changes on disk.
- **`⌘N` new note:** the capture sheet with a New note pill first (title, folder chip starting at Inbox,
  also-log), folder rows get `+`.
- **Today Body:** edit in place in the Body card, with the save word in the card head.

→ D125. Designed, not built yet.

## Round 54 — 2026-12-30 — the links and backlinks mockup

`mockups/desktop-links.html` (four frames in the C shell, synthetic notes) for the links slice after the
note editor merged. Asked via qna with the mockup open:

- **Where the Links panel lives:** slide-over from the right (frame 2).
- **`[[` link picker scope:** include the `[[` picker in the editor in this slice (frame 4).
- **Row detail:** kind plus resolved path, as drawn (`wikilink · Inbox/Reading list.md`); dangling rows say
  `not written yet · click to create`.

→ D129. Designed, not built yet.

## Round 55 — 2027-01-01 — the Literature screen mockup

`mockups/literature.html` (synthetic notes; the screen the rail's Literature button still opens as a
placeholder) after the Harbor library landed in the vault — 1,271 notes under `Literature/` and 235 under
`Saved/`. Asked via qna with the mockup open:

- **Scope:** "Literature only" — the shelf is `Literature/`; `Saved/` stays in the folder tree.
- **Shape:** "One list + kind chips", newest saved first.
- **Row detail:** "Snippet + tags" — title, kind, source app and saved date, the summary's first lines, its tags.
- **Progress:** "Show the bar" on Glimmer's items, when the note carries `glimmer_progress` (Glimmer does not
  send it yet).

→ D135. Designed, not built yet.

## Round 56 — 2027-01-01 — the desktop note menu mockup

Asked before drawing, how to take the next desktop slice (the note menu):

- **Scope:** "Note menu, full web parity" — the whole menu in one slice: Rename, Send to slip box,
  History and Delete note, not just Rename + Delete.

Then `mockups/desktop-note-menu.html` (seven frames in the C shell, synthetic notes) opened in her
browser; asked via qna with the mockup open:

- **Where the `⋯` sits:** "Right of the pill" — after the `Reading | Editing` pill at the right of the
  note header, the menu opens under it.
- **Rename:** "In place, in the header" — the title becomes the field and the path line previews the new
  file; Enter renames, Esc cancels.
- **Delete's bytes:** "App trash folder outside the vault" — the file moves into the app's own trash on
  this Mac, so Undo restores it from there and it survives a quit.
- **Undo toast:** "Until the next notice or action" — stays put like the web's, not a timer.
- **History surface:** "Slide-over panel from the right" — the same shape as the Links panel, the note
  stays visible behind it.

→ D137. Designed, not built yet.
