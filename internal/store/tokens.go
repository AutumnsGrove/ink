package store

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"database/sql"
	"encoding/base64"
	"encoding/hex"
	"errors"
	"fmt"
	"strings"
)

// IngestToken is one service's ingest credential row (D121). It never carries the plaintext token or its
// hash: the CLI prints the token once at mint time and the server only ever compares digests.
type IngestToken struct {
	Service    string
	Label      string
	CreatedAt  int64
	LastSeenAt *int64
	RevokedAt  *int64
}

// Active reports whether the token works at all (minted and not revoked).
func (t IngestToken) Active() bool { return t.RevokedAt == nil }

// Errors the token admin surface returns. Neither ever contains a token, a hash or a value.
var (
	ErrTokenExists   = errors.New("store: ingest token already exists")
	ErrTokenNotFound = errors.New("store: ingest token not found")
)

// tokenBytes is the entropy in a minted ingest token: 32 random bytes, 43 base64url characters.
const tokenBytes = 32

// lastSeenWindow is how stale last_seen_at must be before an authenticated request writes it again
// (five minutes, Harbor's rule): a busy door must not write on every request.
const lastSeenWindow = 5 * 60 * 1000

// HashToken is the stored digest of a presented bearer token: lowercase hex SHA-256.
func HashToken(token string) string {
	sum := sha256.Sum256([]byte(token))
	return hex.EncodeToString(sum[:])
}

// newToken mints one plaintext ingest token. It is returned to the caller once and never stored.
func newToken() (string, error) {
	b := make([]byte, tokenBytes)
	if _, err := rand.Read(b); err != nil {
		return "", fmt.Errorf("store: mint token: %w", err)
	}
	return base64.RawURLEncoding.EncodeToString(b), nil
}

// MintIngestToken creates a service's token and returns the plaintext once. An existing service (active
// or revoked) is ErrTokenExists: rotate replaces it, mint never quietly overwrites.
func (s *Store) MintIngestToken(ctx context.Context, service, label string) (string, error) {
	if service == "" {
		return "", errors.New("store: ingest token service is required")
	}
	token, err := newToken()
	if err != nil {
		return "", err
	}
	_, err = s.writer.ExecContext(ctx, `
		INSERT INTO ingest_tokens (service, sha256, label, created_at) VALUES (?, ?, ?, ?)`,
		service, HashToken(token), label, s.now().UnixMilli())
	if err != nil {
		if isUniqueViolation(err) {
			return "", ErrTokenExists
		}
		return "", fmt.Errorf("store: mint ingest token: %w", err)
	}
	return token, nil
}

// RotateIngestToken replaces an existing service's token with a new one and clears revoked_at. The old
// token stops working the moment this commits; the new plaintext is returned once.
func (s *Store) RotateIngestToken(ctx context.Context, service string) (string, error) {
	token, err := newToken()
	if err != nil {
		return "", err
	}
	res, err := s.writer.ExecContext(ctx, `
		UPDATE ingest_tokens SET sha256 = ?, revoked_at = NULL, last_seen_at = NULL WHERE service = ?`,
		HashToken(token), service)
	if err != nil {
		return "", fmt.Errorf("store: rotate ingest token: %w", err)
	}
	n, err := res.RowsAffected()
	if err != nil {
		return "", fmt.Errorf("store: rotate ingest token: %w", err)
	}
	if n == 0 {
		return "", ErrTokenNotFound
	}
	return token, nil
}

// RevokeIngestToken makes a service's token stop working. Revoking twice is fine (revoked_at sticks).
func (s *Store) RevokeIngestToken(ctx context.Context, service string) error {
	res, err := s.writer.ExecContext(ctx, `
		UPDATE ingest_tokens SET revoked_at = COALESCE(revoked_at, ?) WHERE service = ?`,
		s.now().UnixMilli(), service)
	if err != nil {
		return fmt.Errorf("store: revoke ingest token: %w", err)
	}
	n, err := res.RowsAffected()
	if err != nil {
		return fmt.Errorf("store: revoke ingest token: %w", err)
	}
	if n == 0 {
		return ErrTokenNotFound
	}
	return nil
}

// ListIngestTokens returns every token row sorted by service, without hashes or values.
func (s *Store) ListIngestTokens(ctx context.Context) ([]IngestToken, error) {
	rows, err := s.readers.QueryContext(ctx, `
		SELECT service, label, created_at, last_seen_at, revoked_at
		FROM ingest_tokens ORDER BY service`)
	if err != nil {
		return nil, fmt.Errorf("store: list ingest tokens: %w", err)
	}
	defer func() { _ = rows.Close() }()
	out := []IngestToken{}
	for rows.Next() {
		var t IngestToken
		var seen, revoked sql.NullInt64
		if scanErr := rows.Scan(&t.Service, &t.Label, &t.CreatedAt, &seen, &revoked); scanErr != nil {
			return nil, fmt.Errorf("store: list ingest tokens: %w", scanErr)
		}
		if seen.Valid {
			v := seen.Int64
			t.LastSeenAt = &v
		}
		if revoked.Valid {
			v := revoked.Int64
			t.RevokedAt = &v
		}
		out = append(out, t)
	}
	return out, rows.Err()
}

// AuthenticateIngestToken resolves a presented bearer token to its service. It hashes the token, looks
// the digest up among unrevoked rows, and compares the stored digest again in constant time (the lookup
// already proved equality; this keeps the comparison itself constant-time and refuses a row that somehow
// matched without matching). A revoked, unknown or empty token is (", false, nil) — the caller answers
// the same 401 for all of them, so nothing about which services exist leaks. A successful call touches
// last_seen_at at most once every five minutes; that write failure never fails the request.
func (s *Store) AuthenticateIngestToken(ctx context.Context, presented string) (string, bool, error) {
	if presented == "" {
		return "", false, nil
	}
	digest := HashToken(presented)
	var service, stored string
	var seen sql.NullInt64
	err := s.readers.QueryRowContext(ctx, `
		SELECT service, sha256, last_seen_at FROM ingest_tokens
		WHERE sha256 = ? AND revoked_at IS NULL`, digest).Scan(&service, &stored, &seen)
	if errors.Is(err, sql.ErrNoRows) {
		return "", false, nil
	}
	if err != nil {
		return "", false, fmt.Errorf("store: authenticate ingest token: %w", err)
	}
	if subtle.ConstantTimeCompare([]byte(digest), []byte(stored)) != 1 {
		return "", false, nil
	}
	now := s.now().UnixMilli()
	if !seen.Valid || seen.Int64 < now-lastSeenWindow {
		_, _ = s.writer.ExecContext(ctx, `
			UPDATE ingest_tokens SET last_seen_at = ?
			WHERE service = ? AND (last_seen_at IS NULL OR last_seen_at < ?)`,
			now, service, now-lastSeenWindow)
	}
	return service, true, nil
}

// isUniqueViolation reports whether err is SQLite's UNIQUE constraint failure. The driver's error text
// is the stable way to see it without importing driver-specific types into the store's API.
func isUniqueViolation(err error) bool {
	return err != nil && strings.Contains(err.Error(), "UNIQUE constraint")
}

// IngestBase returns the content of the newest version of path written by device (the ingest service's
// own last write to that note), or ("", false, nil) when it has never written it. It is the three-way
// base for a D41 re-send: comparing the head's marked sections against it tells a re-send from her own
// edit (D121).
func (s *Store) IngestBase(ctx context.Context, path, device string) (string, bool, error) {
	var bytes []byte
	err := s.readers.QueryRowContext(ctx, `
		SELECT c.bytes FROM versions v
		JOIN files f ON f.id = v.file_id
		JOIN note_contents c ON c.hash = v.hash
		WHERE f.path = ? AND v.device = ?
		ORDER BY v.id DESC LIMIT 1`, path, device).Scan(&bytes)
	if errors.Is(err, sql.ErrNoRows) {
		return "", false, nil
	}
	if err != nil {
		return "", false, fmt.Errorf("store: ingest base: %w", err)
	}
	return string(bytes), true, nil
}
