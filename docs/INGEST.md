# Ingest: other apps writing into the notebook

Status: built in S12 (D122, D14, D41, D49). One write-only door, `POST /api/ingest`, lets a homelab app
write notes into the vault through the server's single write path. Nothing else about the API changes for
it: the app cannot read notes, list folders or touch anything it does not own.

## The door

| Line | What it means here |
|---|---|
| Route | `POST /api/ingest` on the notebook's tailnet URL (`https://lepotato.taild95077.ts.net:8902/api/ingest`) or loopback on the box (`http://127.0.0.1:8902/api/ingest`) |
| Auth | `Authorization: Bearer <token>` — one hashed token per service. No `Tailscale-User-Login`, no cookie, no Origin for server-to-server calls (an absent Origin is accepted, a mismatched one is refused) |
| Host | Must be in the notebook's `INK_ALLOWED_HOSTS` like every other route |
| Body | JSON: `{"path": "…", "title": "…", "body": "…", "metadata": {…}}` — `path` and `metadata` optional, limits below |
| Response | `200 {"path", "hash", "size", "result": "created" \| "updated" \| "unchanged"}` |
| Attribution | Every write is a normal version and `sync_log` row with device `ingest:<service>`, so the note arrives on the sync cursor and shows in history |
| Never | The token, the note's words or another note's path in a log line, an error body or a response. Logs carry the service and the result only |

Errors use the API's usual shape `{"error":{"code":"…","message":"…"}}`, with a short reason token in
`message`:

| Status | Code | Reason tokens |
|---|---|---|
| 400 | `invalid` | `malformed_json`, `title`, `title_too_long`, `title_control`, `body`, `path_too_long`, `path_dot_segment`, `path_not_markdown`, `path_not_nfc`, `path_nul`, `path_backslash`, `path_slash`, `path_empty_segment`, `path_empty_name`, `metadata_key`, `metadata_value`, `source_app`, `source_id`, `export_version`, `section_markup`, `section_app`, `duplicate_section`, `frontmatter_too_large` |
| 401 | `unauthorized` | always the same body: the token is absent, wrong or revoked |
| 403 | `forbidden` | `path_not_owned`, `service_mismatch`, `unknown_service` |
| 405 | `method_not_allowed` | only `POST` |
| 409 | `conflict` | `section_changed`, `section_removed`, `deleted`, `head_section_markup` |
| 413 | `too_large` | request over 4 MiB, or `body` over 1 MiB |

## Tokens

Tokens are stored **hashed** (SHA-256 hex) in `ink.db`, one row per service, and are managed from the
box with the CLI (Harbor's shape, D122). The plaintext is printed once at mint time and never stored,
logged or returned; a dump of the database is a list of service names, not keys.

```bash
cd ~/ink
docker compose run --rm --entrypoint /ink ink ingest-token list
docker compose run --rm --entrypoint /ink ink ingest-token -label "the Glimmer box" mint glimmer
docker compose run --rm --entrypoint /ink ink ingest-token rotate glimmer   # new token; the old one dies
docker compose run --rm --entrypoint /ink ink ingest-token revoke glimmer   # requests with it get 401
```

- Put the printed token in **the calling app's own config** (for Glimmer, its `~/Glimmer/.env`), never in
  Inky's `.env`, a doc, a commit or a chat message.
- `rotate` replaces the hash and clears revocation: the old token stops working at once, the new one works
  immediately. `list` shows service, state, created and last seen (touched at most every five minutes) and
  never a hash or a value.
- Known services: `glimmer`, `harbor`, `sepia`, `pixelsort-go`, `outpost`.
- **Glimmer's OpenRouter key and Harbor's token from an earlier session still need rotating** before either
  service is wired; rotate them in their own repos/configs, not here.

## Where a service may write

Each service owns `services/<service>/` plus, for an app that follows `docs/EXPORT.md` (D41), its
literature folders. A valid token naming any other path, or `_ink/`, is `403 forbidden`.

| Service | Owned folders | Mode |
|---|---|---|
| `glimmer` | `services/glimmer/`, `Literature/Glimmer/` | whole-file in `services/`; D41 marked sections in `Literature/Glimmer/` |
| `harbor` | `services/harbor/`, `Literature/Harbor/`, `Saved/` | whole-file in `services/`; D41 marked sections in `Literature/Harbor/` and `Saved/` |
| `sepia`, `pixelsort-go`, `outpost` | `services/<service>/` | whole-file |

Without `path`, the canonical path is `services/<service>/<slug>.md`: the title lowercased, runs outside
`a-z0-9` collapsed to one `-`, trimmed, at most 80 characters, `untitled` when nothing is left. The path
is the item's identity for that default, so an app with stable ids or colliding titles sends `path`
(`Saved/<kind-slug>/…` uses EXPORT.md's kind slug: ≤ 40 characters, `other` when empty).

## Whole-file notes (`services/<service>/…`)

The service owns the note: a re-send replaces it. The file is frontmatter (`title` then `metadata` keys
sorted) plus `body` verbatim. Identical bytes are `unchanged` (no new version, the cursor does not move).

```bash
curl -sS -X POST http://127.0.0.1:8902/api/ingest \
  -H "Authorization: Bearer $INGEST_TOKEN" \
  -H 'Content-Type: application/json' \
  -d '{"title":"Weekly Notes","body":"Hello from the service.","metadata":{"source":"cron"}}'
```

```markdown
---
title: "Weekly Notes"
source: "cron"
---
Hello from the service.
```

## D41 notes (`Literature/<App>/…`, `Saved/<kind-slug>/…`)

These follow `docs/EXPORT.md`. The server composes the frontmatter and merges the body by marked section.

- **Frontmatter** keys in EXPORT.md's fixed order — `title`, `aliases`, `created`, `updated`, `tags`,
  `source_app`, `source_id`, `source_url`, `kind`, `deleted`, `export_version` — then the app's extra keys
  (`glimmer_progress`) sorted. `title` comes from the payload's `title`; `aliases` and `tags` default to
  `[]`, `deleted` to `false`, `export_version` to `1` (any other version is refused). Strings are
  double-quoted, lists are inline `["a", "b"]`. On a re-send the payload's keys are rewritten in that order
  and every other existing key (hers included) is kept verbatim after them.
- **`source_app` must equal the service**, else `403 service_mismatch`; `source_id` is required. The id is
  the item's identity; the file name is a slug of the title with the id when two collide (EXPORT.md).
- **`body` carries marked sections**:

  ```markdown
  <!-- app:glimmer section=summary -->
  A book about a hobbit.
  <!-- /app -->
  ```

  Only regions marked for this service are written. On a re-send the incoming region replaces the region
  in the note byte for byte; everything outside them (her prose, other apps' sections) is untouched. A
  section the service never wrote before is appended at the end. Sections the payload does not mention are
  left as they are.
- **Her edit is a conflict, never an overwrite.** The base is per section: the server keeps what the
  service last sent for each marked section (`0005_ingest_base`), cumulative across sends — a re-send that
  mentions only `summary` keeps the service's last `highlights` base, never her edited highlights — and
  saves it in the same transaction as the note. If the note's marked region differs from that base and
  from the incoming region, or a region the service had written is gone from the note, the whole re-send
  answers `409 conflict` (`section_changed`, `section_removed`) and nothing is written. A note the service
  had written that was deleted is not resurrected either (`409 deleted`). Malformed markers in the note
  itself (`409 head_section_markup`) refuse the merge rather than guess.

```bash
curl -sS -X POST http://127.0.0.1:8902/api/ingest \
  -H "Authorization: Bearer $INGEST_TOKEN" \
  -H 'Content-Type: application/json' \
  -d '{
    "path": "Literature/Glimmer/the-hobbit.md",
    "title": "The Hobbit",
    "body": "<!-- app:glimmer section=summary -->\nA book about a hobbit.\n<!-- /app -->\n",
    "metadata": {
      "source_app": "glimmer", "source_id": "book-0190", "kind": "book", "export_version": 1,
      "tags": ["fiction", "classic"], "created": "2026-11-18T18:00:00Z", "updated": "2026-11-20T18:00:00Z",
      "glimmer_progress": "42"
    }
  }'
```

```markdown
---
title: "The Hobbit"
aliases: []
created: "2026-11-18T18:00:00Z"
updated: "2026-11-20T18:00:00Z"
tags: ["fiction", "classic"]
source_app: "glimmer"
source_id: "book-0190"
kind: "book"
deleted: false
export_version: 1
glimmer_progress: "42"
---
<!-- app:glimmer section=summary -->
A book about a hobbit.
<!-- /app -->
```

Her own words live outside the markers (or in frontmatter keys the app does not own) and survive every
re-send.

## Limits

| Limit | Value |
|---|---|
| `title` | required, ≤ 200 characters, no control characters |
| `body` | required (may be empty), ≤ 1 MiB UTF-8; the composed note (frontmatter + body, or the merged D41 file) is also ≤ 1 MiB (`413 note_too_large`) |
| `path` | ≤ 512 bytes, the vault path rules (no `.`/`..`, no `\` or NUL, NFC, ends `.md`) |
| `metadata` | flat map of strings, booleans, numbers and string lists; keys `[A-Za-z0-9_-]+`; composed frontmatter ≤ 16 KiB |
| Request | ≤ 4 MiB JSON |

## Wired services

### Glimmer (first)

- **Token:** mint with `ingest-token … mint glimmer`; the plaintext goes in Glimmer's own env as
  `GLIMMER_INGEST_TOKEN` beside `GLIMMER_INGEST_URL` (default `http://127.0.0.1:8902`, Glimmer's host
  network reaches Inky's loopback directly on the potato). Never in Inky's `.env`.
- **Folders:** `Literature/Glimmer/<slug>.md` for documents; D41 shape as above. The one section Glimmer
  sends is `highlights`: every annotation in text order under its chapter heading (`### Chapter`), each a
  blockquote, its `hl` comment (`<!-- hl id=… color=… -->`, with `stale=true` on a mark whose text moved)
  and her note as the paragraph after it (a note line that would read as a section marker has its `<`
  written as `&lt;`, so it renders the same and never breaks the block). A document with no annotations has
  no section. Frontmatter is the fixed key order with one app key, `glimmer_author`, when the document names
  an author; there is no `source_url`, because Glimmer keeps the fetched page, not the address.
- **Paths:** the file name is a slug of the document title; two documents with the same title append the
  short id (EXPORT.md's collision rule). The id is the document's stable id, so a re-export updates the same
  note.
- **Exporter:** Glimmer's `glimmer export` (its own repo, its docs/EXPORT.md): `-out DIR` writes one
  standalone file per document in this shape plus `manifest.json` into a new or empty directory (no
  network), `-push` sends each item to `/api/ingest` with `GLIMMER_INGEST_TOKEN`, and `-out DIR -push` does
  both. A 409 is reported per item and leaves the note untouched; a 401 stops the run.
- **Idempotence:** a re-export of unchanged data sends identical sections and the server answers
  `unchanged`; only changed regions become new versions.
- **As built (2026-12-29):** Glimmer's r481.f8e2ea7 (`glimmer export -push` inside its container:
  `cd ~/Glimmer && docker compose run --rm --no-deps --entrypoint /app/glimmer glimmer export -data /data -push`)
  created its real library in the notebook as 6 notes under `Literature/Glimmer/`, one with highlights, all
  attributed `ingest:glimmer`; a second and third run answered 6 `unchanged` with the cursor still. The
  token is `GLIMMER_INGEST_TOKEN` in `~/Glimmer/.env` (label "the Glimmer box"), `GLIMMER_INGEST_URL`
  `http://127.0.0.1:8902`.

### Harbor (second)

- **Token:** mint with `ingest-token … mint harbor` (label "the Harbor box"); the plaintext lives in
  Harbor's own `~/Harbor/.env` as `HARBOR_INGEST_TOKEN` beside `HARBOR_INGEST_URL`
  (`http://127.0.0.1:8902`, reached from a one-off `docker run --network host --env-file ~/Harbor/.env`
  on the potato: Harbor's compose is bridge-networked).
  Never in Inky's `.env`.
- **Folders:** `Literature/Harbor/<slug>.md` for things read, listened to or watched (`article`, `book`,
  `paper`, `podcast`, `video`, `movie`) and `Saved/<kind-slug>/<slug>.md` for every other kind (`product`,
  `image`, `recipe`, `tweet`, `place`, `note`), D41 shape. The file stem is a slug of the item's title (at
  most 80 characters, `untitled` when nothing is left); a collision inside a folder appends the item's
  short id (`-0190bbbb`), then the whole id. Items go in Harbor's `seq` order, so the tree is
  deterministic.
- **Sections:** up to four, in this order, each only when it has words: `summary` (the model's), `notes`
  (her own note on the item), `content` (the reader's markdown only — no extracted-text fallback, which
  for a video page would be the raw page script) and
  `highlights` (each quote a blockquote, its `hl` comment with id and colour, `stale=true` on a detached
  mark, her annotation as the paragraph after it). Any line of a page's or a highlight's words that would
  read as a marker has its `<` written `&lt;`.
- **Frontmatter:** the fixed key order, with `source_url` when the item has a link, and one app key,
  `harbor_saved_at`. Soft-deleted items are sent with `deleted: true`.
- **Exporter:** Harbor's `harbor export --format notebook` (Harbor's `docs/export.md`, plan 18):
  `--out DIR` writes the notes and `manifest.json` into a new or empty directory (no network), `--push`
  sends the same notes to `/api/ingest`, and `--out DIR --push` does both. A 409 is reported per item and
  the run continues; a 401 stops the run; an interrupted run reports the interruption rather than a batch
  of failed items. `notebook` is its own format, given alone and not part of Harbor's `all`.
- **The 1 MiB note cap:** a Harbor note that would exceed it is written without its `content` section
  rather than truncated; summary, note and highlights still go.
- **Idempotence:** a re-export of unchanged data sends identical sections and the server answers
  `unchanged`; only changed regions become new versions.

- **As built (2026-12-30):** Harbor `r637.6cec16d` (image `sha256:4764bc21…`), plan 18 / PRs #199–#201.
  The token was minted on the box (`ingest-token -label "the Harbor box" mint harbor`) and written straight
  into `~/Harbor/.env` as `HARBOR_INGEST_TOKEN` beside `HARBOR_INGEST_URL=http://127.0.0.1:8902` (never
  printed); the push ran from a snapshot copy of `pre-update.db` in a scratch directory through a one-off
  `docker run --network host --env-file ~/Harbor/.env -e HARBOR_DATA_DIR=/data -v …:/data "$img" export
  --format notebook --push` (Harbor's compose is bridge-networked, so host networking reaches Inky's
  loopback). The staged export was 1,500 notes (18.1 MiB, largest 1,028,688 bytes under the 1 MiB cap; 936
  with `content`, 1,295 `summary`, 383 `notes`, 98 `highlights`, no extracted-text fallback). The first
  push created 1,496 notes and refused 4 `title_too_long` (Harbor titles over the door's 200 characters —
  fixed in #201 by collapsing control characters and cutting to 200); after that deploy the push created
  those 4 and answered 1,496 `unchanged`, and a third run answered all 1,500 `unchanged`. The vault now
  holds 1,265 notes under `Literature/Harbor/`, 211 under `Saved/product/`, 11 `Saved/image/`, 5
  `Saved/recipe/`, 3 `Saved/tweet/`, 3 `Saved/place/` and 2 `Saved/note/` (2,710 notes in total),
  attributed `ingest:harbor`; doctor all checks passed.
