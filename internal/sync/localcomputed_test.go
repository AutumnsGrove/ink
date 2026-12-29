package sync

import (
	"context"
	"errors"
	"maps"
	"testing"
)

// ApplyLocalComputed is the S12 ingest door's write: the bytes come from a callback that sees the live
// head inside the write transaction, the outcome says created/updated/unchanged, the callback's section
// base is saved in the same transaction, and an error from the callback aborts the write untouched.

func TestApplyLocalComputedOutcomes(t *testing.T) {
	st := &trackingStore{MemStore: NewMemStore("epoch")}
	eng := New(st)
	ctx := context.Background()
	path := "services/glimmer/note.md"

	var head LocalHead
	inside := false
	outcome, hash, err := eng.ApplyLocalComputed(ctx, "ingest:glimmer", path, func(h LocalHead) (string, map[string]string, error) {
		inside = st.inUpdate
		head = h
		return "first\n", nil, nil
	})
	if err != nil {
		t.Fatalf("create: %v", err)
	}
	if outcome != LocalCreated || hash != Hash("first\n") {
		t.Fatalf("create = (%q, %q)", outcome, hash)
	}
	if head.Exists || head.HasBase || !inside {
		t.Errorf("create saw head %+v, inside tx %v; want no head, no base, read inside the write transaction", head, inside)
	}

	outcome, hash, err = eng.ApplyLocalComputed(ctx, "ingest:glimmer", path, func(h LocalHead) (string, map[string]string, error) {
		head = h
		return "first\n", nil, nil
	})
	if err != nil || outcome != LocalUnchanged || hash != Hash("first\n") {
		t.Fatalf("unchanged = (%q, %q, %v)", outcome, hash, err)
	}
	if !head.Exists || head.Content != "first\n" {
		t.Errorf("second write saw head %+v, want the live note's content", head)
	}

	outcome, hash, err = eng.ApplyLocalComputed(ctx, "ingest:glimmer", path, func(h LocalHead) (string, map[string]string, error) {
		head = h
		return "second\n", nil, nil
	})
	if err != nil || outcome != LocalUpdated || hash != Hash("second\n") {
		t.Fatalf("update = (%q, %q, %v)", outcome, hash, err)
	}

	// the note is on the cursor, attributed to the service, with one log row per real change
	if err = st.View(ctx, func(tx Tx) error {
		entries, _, logErr := tx.LogSince(ctx, 0, 10)
		if logErr != nil {
			return logErr
		}
		if len(entries) != 2 {
			t.Fatalf("log entries = %d, want 2 (unchanged minted none)", len(entries))
		}
		for _, e := range entries {
			if e.Device != "ingest:glimmer" || e.Path != path {
				t.Errorf("log entry = %+v, want device ingest:glimmer at %s", e, path)
			}
		}
		return nil
	}); err != nil {
		t.Fatalf("view: %v", err)
	}

	// a compute error aborts the write and leaves the head untouched
	boom := errors.New("conflict")
	if _, _, err = eng.ApplyLocalComputed(ctx, "ingest:glimmer", path, func(LocalHead) (string, map[string]string, error) {
		return "", nil, boom
	}); !errors.Is(err, boom) {
		t.Fatalf("compute error = %v, want the callback's error", err)
	}
	if err = st.View(ctx, func(tx Tx) error {
		f, fileErr := tx.File(ctx, path)
		if fileErr != nil {
			return fileErr
		}
		if f == nil || f.HeadHash != Hash("second\n") {
			t.Errorf("head after a refused write = %+v", f)
		}
		return nil
	}); err != nil {
		t.Fatalf("view: %v", err)
	}

	// a tombstoned note is created again, and the callback sees no live head
	if err = eng.ApplyLocal(ctx, DeviceFS, path, nil, false); err != nil {
		t.Fatalf("delete: %v", err)
	}
	outcome, _, err = eng.ApplyLocalComputed(ctx, "ingest:glimmer", path, func(h LocalHead) (string, map[string]string, error) {
		head = h
		return "reborn\n", nil, nil
	})
	if err != nil || outcome != LocalCreated || head.Exists {
		t.Fatalf("after delete = (%q, %+v, %v), want created with no live head", outcome, head, err)
	}

	// a malformed path is refused before any transaction
	if _, _, err = eng.ApplyLocalComputed(ctx, "ingest:glimmer", "../escape.md", func(LocalHead) (string, map[string]string, error) {
		return "x", nil, nil
	}); !errors.Is(err, ErrInvalid) {
		t.Errorf("bad path error = %v, want ErrInvalid", err)
	}
}

// The D41 merge base is the set of marked sections this device last sent, read inside the same write
// transaction as the head and saved in it, so a concurrent re-send can never decide against a stale base
// and her edits in unmentioned sections never become part of it (D122).
func TestApplyLocalComputedBaseRoundTrip(t *testing.T) {
	st := &trackingStore{MemStore: NewMemStore("epoch")}
	eng := New(st)
	ctx := context.Background()
	path := "Literature/Glimmer/the-hobbit.md"

	sent := map[string]string{"summary": "S.\n", "highlights": "H.\n"}
	if _, _, err := eng.ApplyLocalComputed(ctx, "ingest:glimmer", path, func(LocalHead) (string, map[string]string, error) {
		return "file one\n", sent, nil
	}); err != nil {
		t.Fatalf("first write: %v", err)
	}

	var head LocalHead
	inside := false
	next := map[string]string{"summary": "S2.\n", "highlights": "H.\n"}
	if _, _, err := eng.ApplyLocalComputed(ctx, "ingest:glimmer", path, func(h LocalHead) (string, map[string]string, error) {
		head = h
		inside = st.inUpdate
		return "file two\n", next, nil
	}); err != nil {
		t.Fatalf("second write: %v", err)
	}
	if !head.Exists || head.Content != "file one\n" {
		t.Errorf("head = %+v, want the live content", head)
	}
	if !head.HasBase || !maps.Equal(head.Base, sent) {
		t.Errorf("base = (%v, %v), want the sections last sent", head.Base, head.HasBase)
	}
	if !inside {
		t.Errorf("the base was read outside the write transaction")
	}
	// the new base replaced the old one
	if err := st.View(ctx, func(tx Tx) error {
		base, ok, baseErr := tx.IngestBase(ctx, path, "ingest:glimmer")
		if baseErr != nil {
			return baseErr
		}
		if !ok || !maps.Equal(base, next) {
			t.Errorf("stored base = (%v, %v), want %v", base, ok, next)
		}
		return nil
	}); err != nil {
		t.Fatalf("view: %v", err)
	}

	// a device that never wrote the path has no base at all
	var other LocalHead
	if _, _, err := eng.ApplyLocalComputed(ctx, "ingest:harbor", path, func(h LocalHead) (string, map[string]string, error) {
		other = h
		return "other\n", nil, nil
	}); err != nil {
		t.Fatalf("other device: %v", err)
	}
	if other.HasBase || other.Base != nil {
		t.Errorf("a device with no history saw a base: %+v", other)
	}

	// a refused write does not advance the base
	if _, _, err := eng.ApplyLocalComputed(ctx, "ingest:glimmer", path, func(LocalHead) (string, map[string]string, error) {
		return "", map[string]string{"summary": "nope\n"}, errors.New("conflict")
	}); err == nil {
		t.Fatal("a refused write was accepted")
	}
	if err := st.View(ctx, func(tx Tx) error {
		base, ok, baseErr := tx.IngestBase(ctx, path, "ingest:glimmer")
		if baseErr != nil {
			return baseErr
		}
		if !ok || !maps.Equal(base, next) {
			t.Errorf("base after a refused write = (%v, %v), want it unchanged", base, ok)
		}
		return nil
	}); err != nil {
		t.Fatalf("view: %v", err)
	}
}
