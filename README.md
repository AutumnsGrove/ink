<div align="center">

<img width="180" height="180" src="web/static/icon-512.png" alt="Inky Letters' icon: a dark page lit by one amber point, the dot of a lowercase i, with rings spreading out like lamplight and an amber bookmark at the corner">

# Inky Letters

</div>

A personal markdown notebook with only the good parts: live-preview writing, wikilinks and backlinks, tags,
full-text search, daily notes, and a force-directed graph — offline-first, with its own sync engine, as one
Go binary with an embedded SvelteKit PWA.

The display name is **Inky Letters**; the repo, module, binary and service names are `ink` (D47).

- **What and why:** [`PLAN.md`](PLAN.md) (source of truth)
- **Settled calls:** [`docs/DECISIONS.md`](docs/DECISIONS.md)
- **The survey behind the design:** [`docs/RESEARCH.md`](docs/RESEARCH.md)
- **Q&A log:** [`docs/qa-log.md`](docs/qa-log.md)
- **Rules for agents:** [`CLAUDE.md`](CLAUDE.md) (constraints) and [`AGENTS.md`](AGENTS.md) (workflow)
- **Build brief (invariants, data model, API, limits, gates, slice acceptance):** [`docs/BUILD.md`](docs/BUILD.md)
- **Standards, testing, CI:** [`docs/STANDARDS.md`](docs/STANDARDS.md), [`docs/TESTING.md`](docs/TESTING.md),
  [`docs/CI.md`](docs/CI.md)
- **Dependencies:** [`STACK.md`](STACK.md)

Status: **`v1.0.0` released 2026-12-27** — live on the potato on port **8902**
(`homelab/docs/ink.md`), deployed from `main` and updated by its own watcher. Landed: the way in and the
release cycle (S1, S9), the sync spike and data layer (X1, S3), writing on the Mac and the phone (S4, S4b,
S6a, S8a, S8b), backups and the real vault import (S10, S3b), the good parts (S5 links and tags, S6b
search, switcher, palette and meaning index, S7 the graph, S3c attachments, S11 ask your notes) and early
desktop (S13: the mirror agent, the reader and Today + capture), and S12 the ingest door (hashed per-service
tokens, `docs/INGEST.md`, Glimmer wired and pushing its library into `Literature/Glimmer/`). `v0.1.0` was
tagged 2026-12-24; `v1.0.0` is tagged on `3109759`, the commit the deployed image was built from. Next: the
later phases (S12b the capture door, Harbor next on the ingest door, the rest of S13). pi-review is
installed on the repo.

## How to run it

```bash
make check        # fmt, vet, lint, tests, guard — the only command to remember
make web          # build the PWA into the embed directory
make build        # build bin/ink
```

## Layout

```
cmd/ink/             thin entry point (serve, version, healthcheck, snapshot, reindex, doctor, import, embed, eval)
internal/            all logic: server, vault, store, sync, cli, importer, agent, meaning, embedder, config
web/                 SvelteKit PWA, built into internal/webui/dist and embedded
mac/                 InkySync (menu bar mirror) and InkyLetters (SwiftUI reader)
deploy/              install, watcher, backup, Meridian tile snippet
scripts/             measurement and repo helpers
docs/                build brief, research, decisions, qa log, standards, testing, CI
```
