package agent

import (
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"time"

	"github.com/AutumnsGrove/ink/internal/sync"
	"github.com/AutumnsGrove/ink/internal/vault"
)

// MovesDir is the folder under the agent directory where the desktop app drops move intents (D137).
// One JSON file per local move: {"from": "...", "to": "...", "at": <epoch millis>}.
const MovesDir = "moves"

// moveIntentMaxAge is how long an intent that does not match the folder yet is kept: a move takes
// milliseconds locally, so an older one is a crashed move or a stale leftover (D137).
const moveIntentMaxAge = 30 * time.Second

// MoveIntent is one local move handed to the agent by the desktop app (D137). It lets the agent queue a
// single server note.move instead of delete + create, so history follows the note and the server's own
// rewrite rules run.
type MoveIntent struct {
	From string `json:"from"`
	To   string `json:"to"`
	At   int64  `json:"at"`
}

type pendingMove struct {
	name string
	path string
	file string
	in   MoveIntent
}

// readMoveIntents lists the intent files in the agent directory, sorted by file name (oldest first).
func (a *Agent) readMoveIntents() ([]pendingMove, error) {
	dir := filepath.Join(a.dir, MovesDir)
	entries, err := os.ReadDir(dir)
	if err != nil {
		if errors.Is(err, os.ErrNotExist) {
			return nil, nil
		}
		return nil, fmt.Errorf("read move intents: %w", err)
	}
	var out []pendingMove
	for _, e := range entries {
		if e.IsDir() || !strings.HasSuffix(e.Name(), ".json") {
			continue
		}
		p := filepath.Join(dir, e.Name())
		b, readErr := os.ReadFile(p)
		if readErr != nil {
			continue
		}
		var in MoveIntent
		if json.Unmarshal(b, &in) != nil {
			// A malformed intent is dropped; the create stands as a normal new note.
			_ = os.Remove(p)
			continue
		}
		out = append(out, pendingMove{name: e.Name(), path: p, file: p, in: in})
	}
	sort.Slice(out, func(i, j int) bool { return out[i].name < out[j].name })
	return out, nil
}

func (a *Agent) removeMoveIntent(it pendingMove) {
	_ = os.Remove(it.path)
}

// entryAge is the intent's age from its `at` stamp, falling back to the file's modification time.
func (it pendingMove) age(now time.Time) time.Duration {
	if it.in.At > 0 {
		return now.Sub(time.UnixMilli(it.in.At))
	}
	info, err := os.Stat(it.file)
	if err != nil {
		return 0
	}
	return now.Sub(info.ModTime())
}

// applyMoveIntents turns the scan's delete + create pairs into single note.move ops for the intents the
// desktop app left in the agent directory (D137). It acts on an intent only once the folder matches it
// (`from` gone, `to` present), waits while the file has not moved yet, drops stale or never-synced
// intents, folds an unassigned pending update for `from` into the move, and lets an assigned update push
// first (the intent waits for the next scan) so no assigned op is ever removed and D57's ids stay
// contiguous. Chained intents (A to B, then B to C before a scan) collapse to A to C.
func (a *Agent) applyMoveIntents(present map[string]localEntry) (bool, error) {
	intents, err := a.readMoveIntents()
	if err != nil || len(intents) == 0 {
		return false, err
	}
	// next[from] is the index of the intent that moves `from` onward.
	next := map[string]int{}
	for i, it := range intents {
		from := vault.Normalize(it.in.From)
		if _, seen := next[from]; !seen {
			next[from] = i
		}
	}
	consumed := make([]bool, len(intents))
	changed := false
	now := a.now()
	for idx := range intents {
		if consumed[idx] {
			continue
		}
		it := intents[idx]
		from := vault.Normalize(it.in.From)
		to := vault.Normalize(it.in.To)
		if from == "" || to == "" || from == to || sync.PathProblem(from, true) != "" || sync.PathProblem(to, true) != "" {
			a.removeMoveIntent(it)
			consumed[idx] = true
			changed = true
			continue
		}

		// Follow a chain while the intermediate path is neither on disk nor pending.
		chain := []int{}
		seenChain := map[int]bool{idx: true}
		for {
			j, ok := next[to]
			if !ok || seenChain[j] {
				break
			}
			if _, onDisk := present[to]; onDisk {
				break
			}
			if a.pendingIndexForPath(to) >= 0 {
				break
			}
			seenChain[j] = true
			chain = append(chain, j)
			to = vault.Normalize(intents[j].in.To)
		}

		_, fromOnDisk := present[from]
		_, toOnDisk := present[to]
		if fromOnDisk || !toOnDisk {
			// The folder does not match the intent yet. A move takes milliseconds; an old unmatched
			// intent is a crash leftover, and `from` reappearing beside `to` is a stale move.
			if fromOnDisk && toOnDisk {
				a.removeMoveIntent(it)
				changed = true
				continue
			}
			if it.age(now) > moveIntentMaxAge {
				a.removeMoveIntent(it)
				changed = true
			}
			continue
		}

		fromUpdateIdx := a.findOutbox(func(op PendingOp) bool {
			return op.Path == from && op.Kind == sync.KindUpdate
		})
		toCreateIdx := a.findOutbox(func(op PendingOp) bool {
			return op.Path == to && op.Kind == sync.KindCreate
		})
		fromDeleteIdx := a.findOutbox(func(op PendingOp) bool {
			return op.Path == from && op.Kind == sync.KindDelete
		})

		// An assigned create/delete for the pair was already sent (or is queued with an id): drop the
		// intent — the pair finishes as delete + create rather than risking a mutation-id gap.
		if (toCreateIdx >= 0 && a.state.Outbox[toCreateIdx].MutationID != 0) ||
			(fromDeleteIdx >= 0 && a.state.Outbox[fromDeleteIdx].MutationID != 0) {
			a.removeMoveIntent(it)
			changed = true
			continue
		}

		// An assigned update for `from` must push first: drop this scan's create/delete so they do not
		// race it, keep the intent, and pick the move up on the next scan with the post-update head.
		if fromUpdateIdx >= 0 && a.state.Outbox[fromUpdateIdx].MutationID != 0 {
			if toCreateIdx >= 0 {
				a.removeOutboxAt(toCreateIdx)
				changed = true
			}
			if di := a.findOutbox(func(op PendingOp) bool {
				return op.Path == from && op.Kind == sync.KindDelete
			}); di >= 0 {
				a.removeOutboxAt(di)
				changed = true
			}
			delete(a.state.Files, to)
			continue
		}

		fsState, tracked := a.state.Files[from]
		if !tracked || fsState.HeadHash == "" {
			// Never synced: there is no server head to move; the create stands as a new note.
			a.removeMoveIntent(it)
			changed = true
			continue
		}

		localHash := present[to].hash
		if toCreateIdx >= 0 {
			if h := a.state.Outbox[toCreateIdx].LocalHash; h != "" {
				localHash = h
			} else if c := a.state.Outbox[toCreateIdx].Content; c != "" {
				localHash = sync.Hash(c)
			}
		}

		// Rebuild the outbox without the pending update/delete for `from` and create for `to`, and
		// append the move at the end so the other notes' rewritten-link updates upload first.
		drop := map[int]bool{}
		if fromUpdateIdx >= 0 {
			drop[fromUpdateIdx] = true
		}
		if fromDeleteIdx >= 0 {
			drop[fromDeleteIdx] = true
		}
		if toCreateIdx >= 0 {
			drop[toCreateIdx] = true
		}
		outbox := make([]PendingOp, 0, len(a.state.Outbox))
		for i, op := range a.state.Outbox {
			if drop[i] {
				continue
			}
			outbox = append(outbox, op)
		}
		outbox = append(outbox, PendingOp{
			Kind:      sync.KindMove,
			Path:      from,
			ToPath:    to,
			BaseHash:  fsState.HeadHash,
			LocalHash: localHash,
		})
		a.state.Outbox = outbox
		delete(a.state.Files, from)
		delete(a.state.Skipped, from)
		delete(a.state.Skipped, to)
		a.state.Files[to] = FileState{HeadHash: fsState.HeadHash, LocalHash: localHash, HeadSeq: fsState.HeadSeq}
		a.removeMoveIntent(it)
		for _, j := range chain {
			consumed[j] = true
			a.removeMoveIntent(intents[j])
		}
		changed = true
	}
	return changed, nil
}

func (a *Agent) findOutbox(match func(PendingOp) bool) int {
	for i := range a.state.Outbox {
		if match(a.state.Outbox[i]) {
			return i
		}
	}
	return -1
}
