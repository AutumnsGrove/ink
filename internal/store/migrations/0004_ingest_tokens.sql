-- 0004_ingest_tokens — S12 (D122): per-service ingest credentials, Harbor's shape. The bearer token is
-- never stored: only its SHA-256 hex lives here, so a dump of the database is a list of service names,
-- not a list of keys. One row per service; rotate replaces the hash and clears revoked_at; revoke sets
-- revoked_at and leaves the row so "last seen" stays readable. Never edit this file after it ships.

CREATE TABLE ingest_tokens (
  service      TEXT PRIMARY KEY,             -- glimmer|harbor|sepia|pixelsort-go|outpost
  sha256       TEXT NOT NULL UNIQUE,         -- hex of the bearer token (never the token)
  label        TEXT NOT NULL DEFAULT '',     -- free note for the operator (never a secret)
  created_at   INTEGER NOT NULL,             -- unix ms, server clock
  last_seen_at INTEGER,                      -- unix ms, touched at most every five minutes
  revoked_at   INTEGER                       -- unix ms; NULL while the token works
);
