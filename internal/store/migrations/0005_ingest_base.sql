-- 0005_ingest_base — S12 follow-up (D122): the D41 merge base per path. It records what the ingest service
-- last sent for each marked section — the service's own words, not the merged file — so an edit she made
-- to a section the service did not mention can never become part of the base and be overwritten by a later
-- re-send of it. ingest_paths remembers that a device has written the path at all (a section-less D41 note
-- still counts, and a note the service wrote that was deleted is never silently resurrected); the rows stay
-- when the note is tombstoned. Append-only: never edit this file after it ships.

CREATE TABLE ingest_paths (
  path       TEXT PRIMARY KEY,               -- vault path the service wrote
  device     TEXT NOT NULL,                  -- ingest:<service>
  updated_at INTEGER NOT NULL                -- unix ms, server clock
);

CREATE TABLE ingest_sections (
  path    TEXT NOT NULL,                     -- vault path
  name    TEXT NOT NULL,                     -- the marked section's name (<!-- app:<service> section=<name> -->)
  content TEXT NOT NULL,                     -- exactly what the service last sent for that section
  PRIMARY KEY (path, name)
);
