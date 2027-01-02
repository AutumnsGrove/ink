package agent

import (
	"context"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"
	"time"

	"github.com/AutumnsGrove/ink/internal/sync"
)

// writeIntent drops a move intent in the agent's moves/ folder like the desktop app does (D137).
func writeIntent(t *testing.T, dir, from, to string, at time.Time) string {
	t.Helper()
	moves := filepath.Join(dir, MovesDir)
	if err := os.MkdirAll(moves, 0o700); err != nil {
		t.Fatalf("mkdir moves: %v", err)
	}
	name := filepath.Join(moves, itoa(at.UnixMilli())+"-test.json")
	data, err := json.Marshal(MoveIntent{From: from, To: to, At: at.UnixMilli()})
	if err != nil {
		t.Fatalf("encode intent: %v", err)
	}
	if err := os.WriteFile(name, data, 0o600); err != nil {
		t.Fatalf("write intent: %v", err)
	}
	return name
}

func itoa(n int64) string {
	if n == 0 {
		return "0"
	}
	var digits []byte
	for n > 0 {
		digits = append([]byte{byte('0' + n%10)}, digits...)
		n /= 10
	}
	return string(digits)
}

func moveFile(t *testing.T, from, to string) {
	t.Helper()
	if err := os.MkdirAll(filepath.Dir(to), 0o755); err != nil {
		t.Fatalf("mkdir: %v", err)
	}
	if err := os.Rename(from, to); err != nil {
		t.Fatalf("rename %s to %s: %v", from, to, err)
	}
}

func TestLocalRenameWithIntentSyncsAsAServerMove(t *testing.T) {
	ink := newTestInk(t, "epoch-one")
	ink.push(t,
		sync.Op{Kind: sync.KindCreate, Path: "Notes/On small tools.md", Content: "A small tool does one thing.\n"},
		sync.Op{Kind: sync.KindCreate, Path: "Notes/A.md", Content: "See [[On small tools]].\n"},
	)
	folder := filepath.Join(t.TempDir(), "InkVault")
	dir := t.TempDir()
	a, err := New(testConfig(ink.srv.URL, folder), dir)
	if err != nil {
		t.Fatalf("new agent: %v", err)
	}
	defer func() { _ = a.Close() }()
	ctx := context.Background()
	if _, firstErr := a.Sync(ctx); firstErr != nil {
		t.Fatalf("first sync: %v", firstErr)
	}

	// The desktop app: writes the intent first, rewrites the incoming link, moves the file.
	stamp := a.now()
	intent := writeIntent(t, dir, "Notes/On small tools.md", "Notes/The quiet tools.md", stamp)
	writeFile(t, filepath.Join(folder, "Notes/A.md"), "See [[The quiet tools]].\n")
	moveFile(t, filepath.Join(folder, "Notes/On small tools.md"), filepath.Join(folder, "Notes/The quiet tools.md"))

	rep, err := a.Sync(ctx)
	if err != nil {
		t.Fatalf("sync after move: %v", err)
	}
	if _, ok := ink.content(t, "Notes/On small tools.md"); ok {
		t.Fatalf("old path is still live on the server")
	}
	if got, ok := ink.content(t, "Notes/The quiet tools.md"); !ok || got != "A small tool does one thing.\n" {
		t.Fatalf("moved note on server = %q, %v", got, ok)
	}
	kinds := ink.store.VersionKinds("Notes/The quiet tools.md")
	if len(kinds) == 0 || kinds[0] != sync.LogMove {
		t.Fatalf("versions at the new path = %v, want a move first (not create)", kinds)
	}
	if slices.Contains(kinds, sync.LogCreate) {
		t.Fatalf("move reached the server as create: %v", kinds)
	}
	if got, _ := ink.content(t, "Notes/A.md"); got != "See [[The quiet tools]].\n" {
		t.Fatalf("rewritten link note on server = %q", got)
	}
	if _, statErr := os.Stat(intent); !os.IsNotExist(statErr) {
		t.Fatalf("intent file was not consumed: %v", statErr)
	}
	if len(a.state.Outbox) != 0 {
		t.Fatalf("outbox not empty after sync: %+v", a.state.Outbox)
	}
	if rep.Conflicts != 0 {
		t.Fatalf("conflicts = %d, want 0", rep.Conflicts)
	}
}

func TestMoveWithSelfRewriteFollowsUpAfterTheMove(t *testing.T) {
	ink := newTestInk(t, "epoch-one")
	ink.push(t, sync.Op{Kind: sync.KindCreate, Path: "Notes/Old.md", Content: "Self [[Old]].\n"})
	folder := filepath.Join(t.TempDir(), "InkVault")
	dir := t.TempDir()
	a, err := New(testConfig(ink.srv.URL, folder), dir)
	if err != nil {
		t.Fatalf("new agent: %v", err)
	}
	defer func() { _ = a.Close() }()
	ctx := context.Background()
	if _, firstErr := a.Sync(ctx); firstErr != nil {
		t.Fatalf("first sync: %v", firstErr)
	}

	writeIntent(t, dir, "Notes/Old.md", "Notes/New.md", a.now())
	writeFile(t, filepath.Join(folder, "Notes/Old.md"), "Self [[New]].\n")
	moveFile(t, filepath.Join(folder, "Notes/Old.md"), filepath.Join(folder, "Notes/New.md"))

	if _, moveErr := a.Sync(ctx); moveErr != nil {
		t.Fatalf("sync move+rewrite: %v", moveErr)
	}
	if got, ok := ink.content(t, "Notes/New.md"); !ok || got != "Self [[New]].\n" {
		t.Fatalf("server new note = %q, %v", got, ok)
	}
	kinds := ink.store.VersionKinds("Notes/New.md")
	if len(kinds) < 2 || kinds[0] != sync.LogMove || kinds[1] != sync.LogUpdate {
		t.Fatalf("versions = %v, want move then follow-up update", kinds)
	}
	if got := readFile(t, filepath.Join(folder, "Notes/New.md")); got != "Self [[New]].\n" {
		t.Fatalf("local note after pull = %q (the move log replayed over it)", got)
	}

	// Nothing left to push on the next pass.
	rep, nextErr := a.Sync(ctx)
	if nextErr != nil {
		t.Fatalf("second sync: %v", nextErr)
	}
	if rep.Pushed != 0 || rep.Conflicts != 0 {
		t.Fatalf("second sync pushed %d, conflicts %d; want 0, 0", rep.Pushed, rep.Conflicts)
	}
}

func TestUnassignedPendingUpdateFoldsIntoTheMove(t *testing.T) {
	ink := newTestInk(t, "epoch-one")
	ink.push(t, sync.Op{Kind: sync.KindCreate, Path: "A.md", Content: "one\n"})
	folder := filepath.Join(t.TempDir(), "InkVault")
	dir := t.TempDir()
	a, err := New(testConfig(ink.srv.URL, folder), dir)
	if err != nil {
		t.Fatalf("new agent: %v", err)
	}
	defer func() { _ = a.Close() }()
	ctx := context.Background()
	if _, firstErr := a.Sync(ctx); firstErr != nil {
		t.Fatalf("first sync: %v", firstErr)
	}

	// Offline edit, scanned into the outbox as an unassigned update, then renamed before pushing.
	writeFile(t, filepath.Join(folder, "A.md"), "two\n")
	if scanErr := a.scanLocal(); scanErr != nil {
		t.Fatalf("scan edit: %v", scanErr)
	}
	if len(a.state.Outbox) != 1 || a.state.Outbox[0].Kind != sync.KindUpdate {
		t.Fatalf("outbox after edit = %+v", a.state.Outbox)
	}
	writeIntent(t, dir, "A.md", "B.md", a.now())
	moveFile(t, filepath.Join(folder, "A.md"), filepath.Join(folder, "B.md"))
	if _, moveErr := a.Sync(ctx); moveErr != nil {
		t.Fatalf("sync move: %v", moveErr)
	}
	if _, ok := ink.content(t, "A.md"); ok {
		t.Fatalf("old path still live")
	}
	if got, ok := ink.content(t, "B.md"); !ok || got != "two\n" {
		t.Fatalf("moved note = %q, %v; want the edited words", got, ok)
	}
	kinds := ink.store.VersionKinds("B.md")
	if len(kinds) != 2 || kinds[0] != sync.LogMove || kinds[1] != sync.LogUpdate {
		t.Fatalf("versions = %v, want the move then one follow-up update carrying the folded edit", kinds)
	}
}

func TestAssignedPendingUpdatePushesFirstThenTheMoveFollows(t *testing.T) {
	ink := newTestInk(t, "epoch-one")
	ink.push(t, sync.Op{Kind: sync.KindCreate, Path: "A.md", Content: "one\n"})
	folder := filepath.Join(t.TempDir(), "InkVault")
	dir := t.TempDir()
	a, err := New(testConfig(ink.srv.URL, folder), dir)
	if err != nil {
		t.Fatalf("new agent: %v", err)
	}
	defer func() { _ = a.Close() }()
	ctx := context.Background()
	if _, firstErr := a.Sync(ctx); firstErr != nil {
		t.Fatalf("first sync: %v", firstErr)
	}

	writeFile(t, filepath.Join(folder, "A.md"), "two\n")
	if scanErr := a.scanLocal(); scanErr != nil {
		t.Fatalf("scan edit: %v", scanErr)
	}
	// Simulate a push that assigned a mutation id before being interrupted.
	a.state.LastMutationID++
	a.state.Outbox[0].MutationID = a.state.LastMutationID
	if flushErr := a.flush(); flushErr != nil {
		t.Fatalf("flush state: %v", flushErr)
	}
	intent := writeIntent(t, dir, "A.md", "B.md", a.now())
	moveFile(t, filepath.Join(folder, "A.md"), filepath.Join(folder, "B.md"))

	// First sync: the assigned update pushes; the intent waits.
	if _, updateErr := a.Sync(ctx); updateErr != nil {
		t.Fatalf("sync update: %v", updateErr)
	}
	if got, ok := ink.content(t, "A.md"); !ok || got != "two\n" {
		t.Fatalf("server A after update = %q, %v", got, ok)
	}
	if len(a.state.Outbox) != 0 {
		t.Fatalf("outbox after update = %+v, want the deferred intent with no create/delete pair", a.state.Outbox)
	}
	if _, statErr := os.Stat(intent); statErr != nil {
		t.Fatalf("intent was dropped while the assigned update was in flight: %v", statErr)
	}

	// Second sync: the folder still matches the intent, so the move queues on the post-update head.
	rep, err := a.Sync(ctx)
	if err != nil {
		t.Fatalf("sync move: %v", err)
	}
	if rep.Pushed != 1 {
		t.Fatalf("second sync pushed %d, want 1 (the move)", rep.Pushed)
	}
	if _, ok := ink.content(t, "A.md"); ok {
		t.Fatalf("old path still live after the move")
	}
	if got, ok := ink.content(t, "B.md"); !ok || got != "two\n" {
		t.Fatalf("moved note = %q, %v", got, ok)
	}
	if kinds := ink.store.VersionKinds("B.md"); len(kinds) == 0 || kinds[0] != sync.LogMove {
		t.Fatalf("versions at B = %v, want a move", kinds)
	}
	if _, statErr := os.Stat(intent); !os.IsNotExist(statErr) {
		t.Fatalf("intent not consumed after the move: %v", statErr)
	}
}

func TestIntentWaitsForTheFolderAndStaleOnesAreDropped(t *testing.T) {
	ink := newTestInk(t, "epoch-one")
	folder := filepath.Join(t.TempDir(), "InkVault")
	dir := t.TempDir()
	a, err := New(testConfig(ink.srv.URL, folder), dir)
	if err != nil {
		t.Fatalf("new agent: %v", err)
	}
	defer func() { _ = a.Close() }()
	ctx := context.Background()
	if _, err := a.Sync(ctx); err != nil {
		t.Fatalf("first sync: %v", err)
	}
	writeFile(t, filepath.Join(folder, "A.md"), "words\n")
	if _, err := a.Sync(ctx); err != nil {
		t.Fatalf("sync create: %v", err)
	}

	// Intent written, file not moved yet: the scan leaves it alone and queues nothing.
	intent := writeIntent(t, dir, "A.md", "B.md", a.now())
	if err := a.scanLocal(); err != nil {
		t.Fatalf("scan before move: %v", err)
	}
	if _, statErr := os.Stat(intent); statErr != nil {
		t.Fatalf("intent consumed before the folder matched: %v", statErr)
	}
	if len(a.state.Outbox) != 0 {
		t.Fatalf("outbox before move = %+v, want empty", a.state.Outbox)
	}

	// A crashed move leaves an old unmatched intent: it is dropped.
	old := writeIntent(t, dir, "A.md", "B.md", a.now().Add(-31*time.Second))
	if err := a.scanLocal(); err != nil {
		t.Fatalf("scan stale: %v", err)
	}
	if _, statErr := os.Stat(old); !os.IsNotExist(statErr) {
		t.Fatalf("stale intent not dropped: %v", statErr)
	}

	// `from` reappearing beside `to` (a conflict restored the server copy) makes the intent stale.
	moveFile(t, filepath.Join(folder, "A.md"), filepath.Join(folder, "B.md"))
	writeFile(t, filepath.Join(folder, "A.md"), "server copy\n")
	reappeared := writeIntent(t, dir, "A.md", "B.md", a.now())
	if err := a.scanLocal(); err != nil {
		t.Fatalf("scan reappeared: %v", err)
	}
	if _, statErr := os.Stat(reappeared); !os.IsNotExist(statErr) {
		t.Fatalf("stale intent with from beside to not dropped: %v", statErr)
	}
}

func TestIntentForANeverSyncedNoteIsDroppedAndTheCreateStands(t *testing.T) {
	ink := newTestInk(t, "epoch-one")
	folder := filepath.Join(t.TempDir(), "InkVault")
	dir := t.TempDir()
	a, err := New(testConfig(ink.srv.URL, folder), dir)
	if err != nil {
		t.Fatalf("new agent: %v", err)
	}
	defer func() { _ = a.Close() }()
	ctx := context.Background()
	if _, err := a.Sync(ctx); err != nil {
		t.Fatalf("first sync: %v", err)
	}
	writeFile(t, filepath.Join(folder, "New.md"), "words\n")
	intent := writeIntent(t, dir, "New.md", "Renamed.md", a.now())
	moveFile(t, filepath.Join(folder, "New.md"), filepath.Join(folder, "Renamed.md"))
	if _, err := a.Sync(ctx); err != nil {
		t.Fatalf("sync: %v", err)
	}
	if got, ok := ink.content(t, "Renamed.md"); !ok || got != "words\n" {
		t.Fatalf("renamed never-synced note = %q, %v", got, ok)
	}
	if _, statErr := os.Stat(intent); !os.IsNotExist(statErr) {
		t.Fatalf("intent not dropped: %v", statErr)
	}
	if kinds := ink.store.VersionKinds("Renamed.md"); len(kinds) != 1 || kinds[0] != sync.LogCreate {
		t.Fatalf("versions = %v, want a single create", kinds)
	}
}

func TestChainedIntentsCollapseIntoOneMove(t *testing.T) {
	ink := newTestInk(t, "epoch-one")
	ink.push(t, sync.Op{Kind: sync.KindCreate, Path: "A.md", Content: "words\n"})
	folder := filepath.Join(t.TempDir(), "InkVault")
	dir := t.TempDir()
	a, err := New(testConfig(ink.srv.URL, folder), dir)
	if err != nil {
		t.Fatalf("new agent: %v", err)
	}
	defer func() { _ = a.Close() }()
	ctx := context.Background()
	if _, err := a.Sync(ctx); err != nil {
		t.Fatalf("first sync: %v", err)
	}
	now := a.now()
	writeIntent(t, dir, "A.md", "B.md", now)
	moveFile(t, filepath.Join(folder, "A.md"), filepath.Join(folder, "B.md"))
	writeIntent(t, dir, "B.md", "C.md", now.Add(time.Millisecond))
	moveFile(t, filepath.Join(folder, "B.md"), filepath.Join(folder, "C.md"))

	if _, err := a.Sync(ctx); err != nil {
		t.Fatalf("sync chained move: %v", err)
	}
	if got, ok := ink.content(t, "C.md"); !ok || got != "words\n" {
		t.Fatalf("note at C = %q, %v", got, ok)
	}
	if _, ok := ink.content(t, "B.md"); ok {
		t.Fatalf("intermediate B is live on the server")
	}
	if kinds := ink.store.VersionKinds("C.md"); len(kinds) == 0 || kinds[0] != sync.LogMove {
		t.Fatalf("versions at C = %v, want a move", kinds)
	}
	moves := filepath.Join(dir, MovesDir)
	if entries, err := os.ReadDir(moves); err == nil && len(entries) != 0 {
		names := make([]string, 0, len(entries))
		for _, e := range entries {
			names = append(names, e.Name())
		}
		t.Fatalf("intents left behind: %v", names)
	}
}

func TestMoveConflictKeepsTheLocalWordsAtTheDestination(t *testing.T) {
	ink := newTestInk(t, "epoch-one")
	ink.push(t, sync.Op{Kind: sync.KindCreate, Path: "A.md", Content: "one\n"})
	folder := filepath.Join(t.TempDir(), "InkVault")
	dir := t.TempDir()
	a, err := New(testConfig(ink.srv.URL, folder), dir)
	if err != nil {
		t.Fatalf("new agent: %v", err)
	}
	defer func() { _ = a.Close() }()
	ctx := context.Background()
	if _, firstErr := a.Sync(ctx); firstErr != nil {
		t.Fatalf("first sync: %v", firstErr)
	}
	// Another device edits A while this one renames it.
	ink.push(t, sync.Op{Kind: sync.KindUpdate, Path: "A.md", BaseHash: sync.Hash("one\n"), Content: "theirs\n"})

	writeIntent(t, dir, "A.md", "B.md", a.now())
	moveFile(t, filepath.Join(folder, "A.md"), filepath.Join(folder, "B.md"))
	rep, conflictErr := a.Sync(ctx)
	if conflictErr != nil {
		t.Fatalf("sync conflicted move: %v", conflictErr)
	}
	if rep.Conflicts == 0 || len(a.state.Conflicts) == 0 {
		t.Fatalf("expected a conflict notice, got %d / %v", rep.Conflicts, a.state.Conflicts)
	}
	if !strings.Contains(a.state.Conflicts[0].Message, "Moved locally") {
		t.Fatalf("conflict message = %q", a.state.Conflicts[0].Message)
	}
	if got := readFile(t, filepath.Join(folder, "A.md")); got != "theirs\n" {
		t.Fatalf("server copy at A = %q, want the remote words back on disk", got)
	}
	if got, ok := ink.content(t, "B.md"); !ok || got != "one\n" {
		t.Fatalf("moved local words at B on server = %q, %v", got, ok)
	}
	if got := readFile(t, filepath.Join(folder, "B.md")); got != "one\n" {
		t.Fatalf("local file at B = %q", got)
	}
}

func TestMoveWithTagEditSurvivesTheServersSelfRewriteOnPull(t *testing.T) {
	ink := newTestInk(t, "epoch-one")
	ink.push(t, sync.Op{Kind: sync.KindCreate, Path: "Notes/Old.md", Content: "Self [[Old]].\n"})
	folder := filepath.Join(t.TempDir(), "InkVault")
	dir := t.TempDir()
	a, err := New(testConfig(ink.srv.URL, folder), dir)
	if err != nil {
		t.Fatalf("new agent: %v", err)
	}
	defer func() { _ = a.Close() }()
	ctx := context.Background()
	if _, firstErr := a.Sync(ctx); firstErr != nil {
		t.Fatalf("first sync: %v", firstErr)
	}

	// A slip-box style move: the local bytes carry both the self-link rewrite and the new tag, so
	// they differ from the server's move head and from the server's `rename` self-rewrite.
	local := "---\ntags:\n  - fleeting\n---\n\nSelf [[New]].\n"
	writeIntent(t, dir, "Notes/Old.md", "Notes/New.md", a.now())
	moveFile(t, filepath.Join(folder, "Notes/Old.md"), filepath.Join(folder, "Notes/New.md"))
	writeFile(t, filepath.Join(folder, "Notes/New.md"), local)

	if _, moveErr := a.Sync(ctx); moveErr != nil {
		t.Fatalf("sync move with tag: %v", moveErr)
	}
	if got, ok := ink.content(t, "Notes/New.md"); !ok || got != local {
		t.Fatalf("server new note = %q, %v; want the local bytes", got, ok)
	}
	if got := readFile(t, filepath.Join(folder, "Notes/New.md")); got != local {
		t.Fatalf("local note after pull = %q; the rename self-rewrite overwrote the tag", got)
	}
	if got := a.state.Files["Notes/New.md"].HeadHash; got != sync.Hash(local) {
		t.Fatalf("tracked head = %q, want the follow-up update's head %q", got, sync.Hash(local))
	}
	kinds := ink.store.VersionKinds("Notes/New.md")
	if len(kinds) < 3 || kinds[0] != sync.LogMove {
		t.Fatalf("versions = %v, want move then the server self-rewrite then the local follow-up", kinds)
	}

	// Nothing left to push and the local file is untouched by another pass.
	rep, err := a.Sync(ctx)
	if err != nil {
		t.Fatalf("second sync: %v", err)
	}
	if rep.Pushed != 0 || rep.Conflicts != 0 {
		t.Fatalf("second sync pushed %d, conflicts %d", rep.Pushed, rep.Conflicts)
	}
	if got := readFile(t, filepath.Join(folder, "Notes/New.md")); got != local {
		t.Fatalf("local note after second sync = %q", got)
	}

	// A later edit from another device still pulls down over the moved note.
	ink.push(t, sync.Op{
		Kind:     sync.KindUpdate,
		Path:     "Notes/New.md",
		BaseHash: sync.Hash(local),
		Content:  "Their edit.\n",
	})
	if _, remoteErr := a.Sync(ctx); remoteErr != nil {
		t.Fatalf("sync remote edit: %v", remoteErr)
	}
	if got := readFile(t, filepath.Join(folder, "Notes/New.md")); got != "Their edit.\n" {
		t.Fatalf("remote edit after the move did not pull: %q", got)
	}
}

func TestMoveConflictWithExistingDestinationRestoresTheSource(t *testing.T) {
	ink := newTestInk(t, "epoch-one")
	ink.push(t, sync.Op{Kind: sync.KindCreate, Path: "A.md", Content: "one\n"})
	folder := filepath.Join(t.TempDir(), "InkVault")
	dir := t.TempDir()
	a, err := New(testConfig(ink.srv.URL, folder), dir)
	if err != nil {
		t.Fatalf("new agent: %v", err)
	}
	defer func() { _ = a.Close() }()
	ctx := context.Background()
	if _, firstErr := a.Sync(ctx); firstErr != nil {
		t.Fatalf("first sync: %v", firstErr)
	}
	// Another device creates the destination before this one renames A onto it.
	ink.push(t, sync.Op{Kind: sync.KindCreate, Path: "B.md", Content: "dest\n"})

	writeIntent(t, dir, "A.md", "B.md", a.now())
	moveFile(t, filepath.Join(folder, "A.md"), filepath.Join(folder, "B.md"))
	rep, err := a.Sync(ctx)
	if err != nil {
		t.Fatalf("sync move onto existing destination: %v", err)
	}
	if rep.Conflicts == 0 {
		t.Fatalf("expected conflict notices")
	}
	// The source comes back from its own base head, not from the destination's bytes.
	if got := readFile(t, filepath.Join(folder, "A.md")); got != "one\n" {
		t.Fatalf("local source after exists conflict = %q, want the source's own words", got)
	}
	if got, ok := ink.content(t, "A.md"); !ok || got != "one\n" {
		t.Fatalf("server source = %q, %v", got, ok)
	}
	if got, ok := ink.content(t, "B.md"); !ok || got != "dest\n" {
		t.Fatalf("server destination = %q, %v", got, ok)
	}
	if got := readFile(t, filepath.Join(folder, "B.md")); got != "dest\n" {
		t.Fatalf("local destination after the create conflict = %q, want the server's destination", got)
	}
	if got := a.state.Files["A.md"].HeadHash; got != sync.Hash("one\n") {
		t.Fatalf("tracked head of A = %q, want the source's base head", got)
	}
	// The local words survive beside the destination as a conflict copy.
	entries, readErr := os.ReadDir(filepath.Join(folder))
	if readErr != nil {
		t.Fatalf("read folder: %v", readErr)
	}
	found := false
	for _, e := range entries {
		if strings.HasPrefix(e.Name(), "B (conflict ") && strings.HasSuffix(e.Name(), ".md") {
			if readFile(t, filepath.Join(folder, e.Name())) == "one\n" {
				found = true
			}
		}
	}
	if !found {
		t.Fatalf("no conflict copy with the local words found in %v", entries)
	}
}

func TestRemoteMoveThenUpdateInOnePageAppliesOnlyTheNewest(t *testing.T) {
	ink := newTestInk(t, "epoch-one")
	ink.push(t, sync.Op{Kind: sync.KindCreate, Path: "A.md", Content: "one\n"})
	folder := filepath.Join(t.TempDir(), "InkVault")
	dir := t.TempDir()
	a, err := New(testConfig(ink.srv.URL, folder), dir)
	if err != nil {
		t.Fatalf("new agent: %v", err)
	}
	defer func() { _ = a.Close() }()
	ctx := context.Background()
	if _, firstErr := a.Sync(ctx); firstErr != nil {
		t.Fatalf("first sync: %v", firstErr)
	}
	// Another device moves A to B, then edits B, before this agent's next pull.
	ink.push(t,
		sync.Op{Kind: sync.KindMove, Path: "A.md", ToPath: "B.md", BaseHash: sync.Hash("one\n")},
		sync.Op{Kind: sync.KindUpdate, Path: "B.md", BaseHash: sync.Hash("one\n"), Content: "two\n"},
	)
	if _, pullErr := a.Sync(ctx); pullErr != nil {
		t.Fatalf("sync pull: %v", pullErr)
	}
	if _, exists, noteErr := a.readNote("A.md"); noteErr != nil || exists {
		t.Fatalf("source A still on disk: exists=%v err=%v", exists, noteErr)
	}
	if got := readFile(t, filepath.Join(folder, "B.md")); got != "two\n" {
		t.Fatalf("destination B = %q, want the newest entry's body", got)
	}
}

func TestMoveSelfRewriteDoesNotCrossAPageBoundaryOverLocalBytes(t *testing.T) {
	ink := newTestInk(t, "epoch-one")
	// 198 incoming links make the server's move transaction exactly 200 log entries (move + 198
	// rewrites + the rename-attributed self-rewrite): one full pull page. This device's own follow-up
	// update is entry 201, on the next page.
	seed := []sync.Op{{Kind: sync.KindCreate, Path: "Notes/Old.md", Content: "Self [[Old]].\n"}}
	for i := 0; i < 198; i++ {
		seed = append(seed, sync.Op{
			Kind:    sync.KindCreate,
			Path:    fmt.Sprintf("Links/%03d.md", i),
			Content: fmt.Sprintf("See [[Old]] %d.\n", i),
		})
	}
	ink.push(t, seed...)
	folder := filepath.Join(t.TempDir(), "InkVault")
	dir := t.TempDir()
	a, err := New(testConfig(ink.srv.URL, folder), dir)
	if err != nil {
		t.Fatalf("new agent: %v", err)
	}
	defer func() { _ = a.Close() }()
	ctx := context.Background()
	if _, firstErr := a.Sync(ctx); firstErr != nil {
		t.Fatalf("first sync: %v", firstErr)
	}

	// The desktop rewrites every incoming link, adds the tag and self-rewrite, and moves the note.
	local := "---\ntags:\n  - fleeting\n---\n\nSelf [[New]].\n"
	writeIntent(t, dir, "Notes/Old.md", "Notes/New.md", a.now())
	for i := 0; i < 198; i++ {
		writeFile(t, filepath.Join(folder, fmt.Sprintf("Links/%03d.md", i)), fmt.Sprintf("See [[New]] %d.\n", i))
	}
	moveFile(t, filepath.Join(folder, "Notes/Old.md"), filepath.Join(folder, "Notes/New.md"))
	writeFile(t, filepath.Join(folder, "Notes/New.md"), local)

	if _, moveErr := a.Sync(ctx); moveErr != nil {
		t.Fatalf("sync big move: %v", moveErr)
	}
	if got, ok := ink.content(t, "Notes/New.md"); !ok || got != local {
		t.Fatalf("server new note = %q, %v; want the local bytes", got, ok)
	}
	if got := readFile(t, filepath.Join(folder, "Notes/New.md")); got != local {
		t.Fatalf("local note after two-page pull = %q; the cross-page self-rewrite overwrote the tag", got)
	}
	if got := a.state.Files["Notes/New.md"].HeadHash; got != sync.Hash(local) {
		t.Fatalf("tracked head = %q, want the follow-up update's head %q", got, sync.Hash(local))
	}
	rep, againErr := a.Sync(ctx)
	if againErr != nil {
		t.Fatalf("second sync: %v", againErr)
	}
	if rep.Pushed != 0 || rep.Conflicts != 0 {
		t.Fatalf("second sync pushed %d, conflicts %d", rep.Pushed, rep.Conflicts)
	}
	if got := readFile(t, filepath.Join(folder, "Notes/New.md")); got != local {
		t.Fatalf("local note after second sync = %q", got)
	}
}
