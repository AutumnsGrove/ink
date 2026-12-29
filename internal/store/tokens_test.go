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

func TestIngestBaseRoundTrip(t *testing.T) {
	ctx := context.Background()
	s := newTestStore(t)
	const path = "Literature/Glimmer/the-hobbit.md"
	const device = "ingest:glimmer"

	// a path nobody wrote has no base
	if err := s.View(ctx, func(tx sync.Tx) error {
		base, ok, err := tx.IngestBase(ctx, path, device)
		if err != nil || ok || base != nil {
			t.Errorf("fresh IngestBase = (%v, %v, %v), want none", base, ok, err)
		}
		return nil
	}); err != nil {
		t.Fatalf("view: %v", err)
	}
	// saving an empty (non-nil) section map still records that the device wrote the path
	if err := s.Update(ctx, func(tx sync.Tx) error {
		return tx.SaveIngestBase(ctx, path, device, map[string]string{}, 1000)
	}); err != nil {
		t.Fatalf("save empty: %v", err)
	}
	if err := s.View(ctx, func(tx sync.Tx) error {
		base, ok, readErr := tx.IngestBase(ctx, path, device)
		if readErr != nil || !ok || len(base) != 0 {
			t.Errorf("after empty save = (%v, %v, %v), want an empty base that exists", base, ok, readErr)
		}
		return nil
	}); err != nil {
		t.Fatalf("view: %v", err)
	}
	// a second save replaces the sections wholesale
	want := map[string]string{"summary": "S2.\n", "highlights": "H.\n"}
	if err := s.Update(ctx, func(tx sync.Tx) error {
		return tx.SaveIngestBase(ctx, path, device, want, 2000)
	}); err != nil {
		t.Fatalf("save: %v", err)
	}
	if err := s.View(ctx, func(tx sync.Tx) error {
		base, ok, err := tx.IngestBase(ctx, path, device)
		if err != nil || !ok || len(base) != 2 || base["summary"] != "S2.\n" || base["highlights"] != "H.\n" {
			t.Errorf("IngestBase = (%v, %v, %v), want %v", base, ok, err, want)
		}
		// another device never sees this base
		if other, found, err := tx.IngestBase(ctx, path, "ingest:harbor"); err != nil || found || other != nil {
			t.Errorf("other device base = (%v, %v, %v), want none", other, found, err)
		}
		return nil
	}); err != nil {
		t.Fatalf("view: %v", err)
	}
	// the base survives a fresh open of the same database (it is in SQLite, not memory)
	dir := t.TempDir()
	s2, err := Open(ctx, dir)
	if err != nil {
		t.Fatalf("Open: %v", err)
	}
	defer func() { _ = s2.Close() }()
	if err = s2.Update(ctx, func(tx sync.Tx) error {
		return tx.SaveIngestBase(ctx, path, device, want, 3000)
	}); err != nil {
		t.Fatalf("save on real store: %v", err)
	}
	if err = s2.Close(); err != nil {
		t.Fatalf("close: %v", err)
	}
	s3, err := Open(ctx, dir)
	if err != nil {
		t.Fatalf("reopen: %v", err)
	}
	defer func() { _ = s3.Close() }()
	if err = s3.View(ctx, func(tx sync.Tx) error {
		base, ok, readErr := tx.IngestBase(ctx, path, device)
		if readErr != nil || !ok || base["highlights"] != "H.\n" {
			t.Errorf("after reopen = (%v, %v, %v)", base, ok, readErr)
		}
		return nil
	}); err != nil {
		t.Fatalf("view reopened: %v", err)
	}
}
