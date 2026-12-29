package store

import (
	"context"
	"errors"
	"strings"
	"testing"
	"time"

	"github.com/AutumnsGrove/ink/internal/sync"
)

// Token tests: mint/rotate/revoke/list and the authenticate boundary (happy, bad, sad), plus the storage
// rule that no plaintext token is ever in the database.

func TestIngestTokenMintAuthenticateRevoke(t *testing.T) {
	ctx := context.Background()
	s := newTestStore(t)

	token, err := s.MintIngestToken(ctx, "glimmer", "the Glimmer box")
	if err != nil {
		t.Fatalf("Mint: %v", err)
	}
	// happy: the minted token authenticates to its service
	service, ok, err := s.AuthenticateIngestToken(ctx, token)
	if err != nil || !ok || service != "glimmer" {
		t.Fatalf("Authenticate = (%q, %v, %v), want (glimmer, true, nil)", service, ok, err)
	}
	// happy: list shows the row without any secret
	rows, err := s.ListIngestTokens(ctx)
	if err != nil {
		t.Fatalf("List: %v", err)
	}
	if len(rows) != 1 || rows[0].Service != "glimmer" || rows[0].Label != "the Glimmer box" || !rows[0].Active() {
		t.Fatalf("List = %+v", rows)
	}
	if rows[0].LastSeenAt == nil {
		t.Errorf("LastSeenAt was not touched by the authenticated call")
	}

	// bad: a wrong or empty token is simply not recognised
	for _, bad := range []string{"", token + "x", "not-a-token", strings.Repeat("a", 43)} {
		if svc, matched, authErr := s.AuthenticateIngestToken(ctx, bad); matched || authErr != nil || svc != "" {
			t.Errorf("Authenticate(%q) = (%q, %v, %v), want not ok", bad, svc, matched, authErr)
		}
	}
	// bad: minting the same service twice is refused, never a quiet overwrite
	if _, err = s.MintIngestToken(ctx, "glimmer", ""); !errors.Is(err, ErrTokenExists) {
		t.Errorf("second Mint error = %v, want ErrTokenExists", err)
	}

	// happy: revoke stops the token, and the row stays for the record
	if err = s.RevokeIngestToken(ctx, "glimmer"); err != nil {
		t.Fatalf("Revoke: %v", err)
	}
	if _, ok, _ = s.AuthenticateIngestToken(ctx, token); ok {
		t.Errorf("revoked token still authenticates")
	}
	rows, _ = s.ListIngestTokens(ctx)
	if len(rows) != 1 || rows[0].Active() {
		t.Errorf("after revoke: %+v", rows)
	}

	// sad: revoke and rotate on a service that was never minted
	if err = s.RevokeIngestToken(ctx, "harbor"); !errors.Is(err, ErrTokenNotFound) {
		t.Errorf("Revoke unknown = %v, want ErrTokenNotFound", err)
	}
	if _, err = s.RotateIngestToken(ctx, "harbor"); !errors.Is(err, ErrTokenNotFound) {
		t.Errorf("Rotate unknown = %v, want ErrTokenNotFound", err)
	}
}

func TestIngestTokenRotate(t *testing.T) {
	ctx := context.Background()
	s := newTestStore(t)
	old, err := s.MintIngestToken(ctx, "glimmer", "")
	if err != nil {
		t.Fatalf("Mint: %v", err)
	}
	if err = s.RevokeIngestToken(ctx, "glimmer"); err != nil {
		t.Fatalf("Revoke: %v", err)
	}
	// rotate brings a revoked service back with a new token
	fresh, err := s.RotateIngestToken(ctx, "glimmer")
	if err != nil {
		t.Fatalf("Rotate: %v", err)
	}
	if fresh == old || fresh == "" {
		t.Fatalf("rotated token did not change")
	}
	if _, ok, _ := s.AuthenticateIngestToken(ctx, old); ok {
		t.Errorf("old token still authenticates after rotate")
	}
	if svc, ok, _ := s.AuthenticateIngestToken(ctx, fresh); !ok || svc != "glimmer" {
		t.Errorf("new token does not authenticate: (%q, %v)", svc, ok)
	}
	rows, _ := s.ListIngestTokens(ctx)
	if len(rows) != 1 || !rows[0].Active() {
		t.Errorf("after rotate: %+v", rows)
	}
}

func TestIngestTokenDatabaseHoldsOnlyTheHash(t *testing.T) {
	ctx := context.Background()
	s := newTestStore(t)
	token, err := s.MintIngestToken(ctx, "glimmer", "")
	if err != nil {
		t.Fatalf("Mint: %v", err)
	}
	var stored string
	if scanErr := s.readers.QueryRowContext(ctx, `SELECT sha256 FROM ingest_tokens WHERE service = 'glimmer'`).Scan(&stored); scanErr != nil {
		t.Fatalf("select sha256: %v", scanErr)
	}
	if stored != HashToken(token) || len(stored) != 64 {
		t.Errorf("stored digest is not the SHA-256 of the token")
	}
	if stored == token || strings.Contains(stored, token) {
		t.Errorf("the plaintext token reached the database")
	}
	// nothing anywhere in the token table may contain the plaintext
	rows, err := s.readers.QueryContext(ctx, `SELECT service, sha256, label FROM ingest_tokens`)
	if err != nil {
		t.Fatalf("select rows: %v", err)
	}
	defer func() { _ = rows.Close() }()
	for rows.Next() {
		var service, sha, label string
		if scanErr := rows.Scan(&service, &sha, &label); scanErr != nil {
			t.Fatalf("scan: %v", scanErr)
		}
		for _, col := range []string{service, sha, label} {
			if strings.Contains(col, token) {
				t.Errorf("the plaintext token is in a stored column")
			}
		}
	}
}

func TestIngestTokenLastSeenTouchesAtMostEveryFiveMinutes(t *testing.T) {
	ctx := context.Background()
	dir := t.TempDir()
	c := &clock{t: time.UnixMilli(1_800_000_000_000)}
	s, err := Open(ctx, dir, WithClock(c.now))
	if err != nil {
		t.Fatalf("Open: %v", err)
	}
	t.Cleanup(func() { _ = s.Close() })
	token, err := s.MintIngestToken(ctx, "harbor", "")
	if err != nil {
		t.Fatalf("Mint: %v", err)
	}
	first := c.t.UnixMilli()
	if _, ok, _ := s.AuthenticateIngestToken(ctx, token); !ok {
		t.Fatal("token did not authenticate")
	}
	seen := func() int64 {
		rows, listErr := s.ListIngestTokens(ctx)
		if listErr != nil || len(rows) != 1 || rows[0].LastSeenAt == nil {
			t.Fatalf("list: %+v, %v", rows, listErr)
		}
		return *rows[0].LastSeenAt
	}
	if got := seen(); got != first {
		t.Errorf("last_seen_at = %d, want %d", got, first)
	}
	// inside the window: no write
	c.advance(2 * time.Minute)
	if _, ok, _ := s.AuthenticateIngestToken(ctx, token); !ok {
		t.Fatal("token did not authenticate")
	}
	if got := seen(); got != first {
		t.Errorf("last_seen_at moved inside the five-minute window: %d, want %d", got, first)
	}
	// past the window: touched again
	c.advance(4 * time.Minute)
	if _, ok, _ := s.AuthenticateIngestToken(ctx, token); !ok {
		t.Fatal("token did not authenticate")
	}
	if got := seen(); got != c.t.UnixMilli() {
		t.Errorf("last_seen_at = %d, want %d after the window", got, c.t.UnixMilli())
	}
}

func TestLastContentByDevice(t *testing.T) {
	ctx := context.Background()
	s := newTestStore(t)
	eng, _ := newTestEngine(s)
	const path = "Literature/Glimmer/the-hobbit.md"
	// glimmer writes twice (a tombstone cycle too), her device writes between and after
	if err := eng.ApplyLocal(ctx, "ingest:glimmer", path, []byte("v1\n"), true); err != nil {
		t.Fatalf("write v1: %v", err)
	}
	if err := eng.ApplyLocal(ctx, "her-device", path, []byte("v1 plus hers\n"), true); err != nil {
		t.Fatalf("her write: %v", err)
	}
	if err := eng.ApplyLocal(ctx, "ingest:glimmer", path, []byte("v2\n"), true); err != nil {
		t.Fatalf("write v2: %v", err)
	}
	if err := eng.ApplyLocal(ctx, "her-device", path, []byte("v2 plus hers\n"), true); err != nil {
		t.Fatalf("her second write: %v", err)
	}
	if err := s.View(ctx, func(tx sync.Tx) error {
		base, ok, err := tx.LastContentByDevice(ctx, path, "ingest:glimmer")
		if err != nil {
			return err
		}
		if !ok || base != "v2\n" {
			t.Errorf("glimmer base = (%q, %v), want its newest version", base, ok)
		}
		// a device that never wrote it, and a path with no history, have no base
		if none, found, err := tx.LastContentByDevice(ctx, path, "ingest:harbor"); err != nil || found || none != "" {
			t.Errorf("harbor base = (%q, %v, %v), want none", none, found, err)
		}
		if none, found, err := tx.LastContentByDevice(ctx, "Inbox/none.md", "ingest:glimmer"); err != nil || found || none != "" {
			t.Errorf("unknown path base = (%q, %v, %v), want none", none, found, err)
		}
		return nil
	}); err != nil {
		t.Fatalf("view: %v", err)
	}
}
