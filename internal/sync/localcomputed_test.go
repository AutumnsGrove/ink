package sync

import (
	"context"
	"errors"
	"testing"
)

// ApplyLocalComputed is the S12 ingest door's write: the bytes come from a callback that sees the live
// head inside the write transaction, the outcome says created/updated/unchanged, and an error from the
// callback aborts the write untouched.

func TestApplyLocalComputedOutcomes(t *testing.T) {
	st := &trackingStore{MemStore: NewMemStore("epoch")}
	eng := New(st)
	ctx := context.Background()
	path := "services/glimmer/note.md"

	var head LocalHead
	inside := false
	outcome, hash, err := eng.ApplyLocalComputed(ctx, "ingest:glimmer", path, func(h LocalHead) (string, error) {
		inside = st.inUpdate
		head = h
		return "first\n", nil
	})
	if err != nil {
		t.Fatalf("create: %v", err)
	}
	if outcome != LocalCreated || hash != Hash("first\n") {
		t.Fatalf("create = (%q, %q)", outcome, hash)
	}
	if head.Exists || !inside {
		t.Errorf("create saw head %+v, inside tx %v; want no head, read inside the write transaction", head, inside)
	}

	outcome, hash, err = eng.ApplyLocalComputed(ctx, "ingest:glimmer", path, func(h LocalHead) (string, error) {
		head = h
		return "first\n", nil
	})
	if err != nil || outcome != LocalUnchanged || hash != Hash("first\n") {
		t.Fatalf("unchanged = (%q, %q, %v)", outcome, hash, err)
	}
	if !head.Exists || head.Content != "first\n" {
		t.Errorf("second write saw head %+v, want the live note's content", head)
	}

	outcome, hash, err = eng.ApplyLocalComputed(ctx, "ingest:glimmer", path, func(h LocalHead) (string, error) {
		head = h
		return "second\n", nil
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
	if _, _, err = eng.ApplyLocalComputed(ctx, "ingest:glimmer", path, func(LocalHead) (string, error) {
		return "", boom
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
	outcome, _, err = eng.ApplyLocalComputed(ctx, "ingest:glimmer", path, func(h LocalHead) (string, error) {
		head = h
		return "reborn\n", nil
	})
	if err != nil || outcome != LocalCreated || head.Exists {
		t.Fatalf("after delete = (%q, %+v, %v), want created with no live head", outcome, head, err)
	}

	// a malformed path is refused before any transaction
	if _, _, err = eng.ApplyLocalComputed(ctx, "ingest:glimmer", "../escape.md", func(LocalHead) (string, error) {
		return "x", nil
	}); !errors.Is(err, ErrInvalid) {
		t.Errorf("bad path error = %v, want ErrInvalid", err)
	}
}

// The D41 merge base is the newest version the same device wrote, read inside the same write transaction
// as the head so a concurrent same-service re-send can never decide against a stale base.
func TestApplyLocalComputedReadsTheBaseInsideTheTransaction(t *testing.T) {
	st := &trackingStore{MemStore: NewMemStore("epoch")}
	eng := New(st)
	ctx := context.Background()
	path := "Literature/Glimmer/the-hobbit.md"

	if _, _, err := eng.ApplyLocalComputed(ctx, "ingest:glimmer", path, func(LocalHead) (string, error) {
		return "v1\n", nil
	}); err != nil {
		t.Fatalf("first write: %v", err)
	}
	// she edits the note afterwards: the head moves on, the service's own base does not
	if err := eng.ApplyLocal(ctx, "her-device", path, []byte("v1\nplus her words\n"), true); err != nil {
		t.Fatalf("her edit: %v", err)
	}
	var head LocalHead
	inside := false
	if _, _, err := eng.ApplyLocalComputed(ctx, "ingest:glimmer", path, func(h LocalHead) (string, error) {
		head = h
		inside = st.inUpdate
		return "v2\n", nil
	}); err != nil {
		t.Fatalf("re-send: %v", err)
	}
	if !head.Exists || head.Content != "v1\nplus her words\n" {
		t.Errorf("head = %+v, want the live content", head)
	}
	if !head.HasBase || head.Base != "v1\n" {
		t.Errorf("base = (%q, %v), want this device's last version", head.Base, head.HasBase)
	}
	if !inside {
		t.Errorf("the base was read outside the write transaction")
	}

	// a device that never wrote the path has no base at all
	var other LocalHead
	if _, _, err := eng.ApplyLocalComputed(ctx, "ingest:harbor", path, func(h LocalHead) (string, error) {
		other = h
		return "other\n", nil
	}); err != nil {
		t.Fatalf("other device: %v", err)
	}
	if other.HasBase || other.Base != "" {
		t.Errorf("a device with no history saw a base: %+v", other)
	}
}
