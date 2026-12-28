// Package eval is the operator-run evaluation of "ask your notes" (S11, D117): it loads a synthetic
// fixture corpus, builds a throwaway meaning index from it, asks every question through the real ask
// service, and reports retrieval recall, citation validity and whether an expected note was cited.
//
// It is never part of `make check` or CI: the tests here use fakes, and only `ink eval` (`make eval`)
// reaches a real model.
package eval

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strings"

	"github.com/AutumnsGrove/ink/internal/ask"
	"github.com/AutumnsGrove/ink/internal/embedjob"
	"github.com/AutumnsGrove/ink/internal/store"
	"github.com/AutumnsGrove/ink/internal/sync"
)

// Thresholds settled in D117.
const (
	MinRecall      = 0.90
	MinCitationHit = 0.80
)

// Question is one fixture question: the prompt and the note(s) that answer it.
type Question struct {
	Question string   `json:"question"`
	Expected []string `json:"expected"`
}

// Corpus is a synthetic fixture vault: vault-relative note paths and their markdown, plus questions.
type Corpus struct {
	Notes     map[string]string
	Questions []Question
}

// LoadCorpus reads <dir>/notes/**.md into the vault map and <dir>/questions.json into the questions.
// Every expected path must be a note in the corpus, so a renamed fixture note cannot drift silently.
func LoadCorpus(dir string) (Corpus, error) {
	notesDir := filepath.Join(dir, "notes")
	c := Corpus{Notes: map[string]string{}}
	err := filepath.WalkDir(notesDir, func(path string, d fs.DirEntry, walkErr error) error {
		if walkErr != nil {
			return walkErr
		}
		if d.IsDir() || !strings.HasSuffix(path, ".md") {
			return nil
		}
		rel, relErr := filepath.Rel(notesDir, path)
		if relErr != nil {
			return relErr
		}
		// #nosec G122,G304 -- the corpus is operator-owned fixture text under the notes dir; no untrusted symlink
		body, readErr := os.ReadFile(path)
		if readErr != nil {
			return readErr
		}
		c.Notes[filepath.ToSlash(rel)] = string(body)
		return nil
	})
	if err != nil {
		return Corpus{}, fmt.Errorf("eval: read corpus notes: %w", err)
	}
	if len(c.Notes) == 0 {
		return Corpus{}, errors.New("eval: the corpus has no notes")
	}
	body, err := os.ReadFile(filepath.Join(dir, "questions.json")) // #nosec G304 -- operator-owned fixture
	if err != nil {
		return Corpus{}, fmt.Errorf("eval: read questions: %w", err)
	}
	if err := json.Unmarshal(body, &c.Questions); err != nil {
		return Corpus{}, fmt.Errorf("eval: parse questions: %w", err)
	}
	if len(c.Questions) == 0 {
		return Corpus{}, errors.New("eval: the corpus has no questions")
	}
	for i, q := range c.Questions {
		if strings.TrimSpace(q.Question) == "" || len(q.Expected) == 0 {
			return Corpus{}, fmt.Errorf("eval: question %d needs a question and an expected path", i+1)
		}
		for _, p := range q.Expected {
			if _, ok := c.Notes[p]; !ok {
				return Corpus{}, fmt.Errorf("eval: question %d expects %q, which is not a corpus note", i+1, p)
			}
		}
	}
	return c, nil
}

// BuildIndex writes the corpus into a temp data directory, opens a store there, indexes it from the
// vault and embeds every chunk with emb. The returned cleanup closes the store and removes the temp dir.
func BuildIndex(ctx context.Context, c Corpus, emb embedjob.Embedder) (*store.Store, embedjob.Report, func(), error) {
	dir, err := os.MkdirTemp("", "ink-eval-")
	if err != nil {
		return nil, embedjob.Report{}, nil, fmt.Errorf("eval: temp dir: %w", err)
	}
	cleanupDir := func() { _ = os.RemoveAll(dir) }
	vaultDir := store.VaultDir(dir)
	for rel, content := range c.Notes {
		target := filepath.Join(vaultDir, filepath.FromSlash(rel))
		if mkErr := os.MkdirAll(filepath.Dir(target), 0o750); mkErr != nil {
			cleanupDir()
			return nil, embedjob.Report{}, nil, fmt.Errorf("eval: write corpus: %w", mkErr)
		}
		if writeErr := os.WriteFile(target, []byte(content), 0o600); writeErr != nil {
			cleanupDir()
			return nil, embedjob.Report{}, nil, fmt.Errorf("eval: write corpus: %w", writeErr)
		}
	}
	st, err := store.Open(ctx, dir)
	if err != nil {
		cleanupDir()
		return nil, embedjob.Report{}, nil, err
	}
	if _, reindexErr := st.Reindex(ctx, sync.New(st)); reindexErr != nil {
		_ = st.Close()
		cleanupDir()
		return nil, embedjob.Report{}, nil, fmt.Errorf("eval: index corpus: %w", reindexErr)
	}
	idx, err := embedjob.Run(ctx, st, emb, embedjob.Options{Apply: true})
	if err != nil {
		_ = st.Close()
		cleanupDir()
		return nil, embedjob.Report{}, nil, fmt.Errorf("eval: embed corpus: %w", err)
	}
	return st, idx, func() {
		_ = st.Close()
		cleanupDir()
	}, nil
}

// Asker is what the eval runs: the ask service, or a test fake.
type Asker interface {
	Ask(ctx context.Context, question string) (ask.Answer, error)
}

// Failure is one question that missed retrieval or missed citing an expected note.
type Failure struct {
	Question  string
	Expected  []string
	Retrieved []string
	Sources   []string
}

// Outcome is one eval run's counts. Recall is the share of questions whose retrieved passages included
// an expected note; CitationHit the share that cited an expected note; Invalid counts answers that still
// carry a wikilink to a note that was not retrieved (the server strips those, so it should always be 0).
type Outcome struct {
	Questions int
	Recalled  int
	Cited     int
	Invalid   int
	Tokens    int
	CostUSD   float64
	Failures  []Failure
}

// Recall is the retrieval recall over the corpus.
func (o Outcome) Recall() float64 {
	if o.Questions == 0 {
		return 0
	}
	return float64(o.Recalled) / float64(o.Questions)
}

// CitationHit is the share of questions that cited at least one expected note.
func (o Outcome) CitationHit() float64 {
	if o.Questions == 0 {
		return 0
	}
	return float64(o.Cited) / float64(o.Questions)
}

// CitationsResolve is true when every citation left in every answer names a retrieved note.
func (o Outcome) CitationsResolve() bool { return o.Invalid == 0 }

// Pass reports whether the run met the D117 thresholds: recall ≥ 90%, every citation resolves, and ≥ 80%
// of questions cite an expected note.
func (o Outcome) Pass() bool {
	return o.Questions > 0 && o.Recall() >= MinRecall && o.CitationsResolve() && o.CitationHit() >= MinCitationHit
}

// wikiTargets returns the target of every [[...]] citation in an answer (the part before `|` or `#`).
func wikiTargets(text string) []string {
	re := regexp.MustCompile(`\[\[([^[\]\n]*)\]\]`)
	out := []string{}
	for _, m := range re.FindAllStringSubmatch(text, -1) {
		inner := m[1]
		if i := strings.IndexAny(inner, "|#"); i >= 0 {
			inner = inner[:i]
		}
		if target := strings.TrimSpace(inner); target != "" {
			out = append(out, target)
		}
	}
	return out
}

func contains(list []string, want string) bool {
	for _, item := range list {
		if item == want {
			return true
		}
	}
	return false
}

// Run asks every corpus question through svc and tallies the D117 metrics. A question fails the run's
// recorded failure list when no expected note was retrieved or none was cited; the answer text is
// checked for citations that name a note outside the retrieved set.
func Run(ctx context.Context, c Corpus, svc Asker) (Outcome, error) {
	out := Outcome{Questions: len(c.Questions)}
	for _, q := range c.Questions {
		ans, err := svc.Ask(ctx, q.Question)
		if err != nil {
			return out, fmt.Errorf("eval: ask %q: %w", q.Question, err)
		}
		out.Tokens += ans.Tokens
		out.CostUSD += ans.CostUSD
		retrieved := map[string]bool{}
		for _, p := range ans.Retrieved {
			retrieved[p] = true
		}
		recalled := false
		for _, p := range q.Expected {
			if retrieved[p] {
				recalled = true
				break
			}
		}
		if recalled {
			out.Recalled++
		}
		cited := false
		for _, p := range q.Expected {
			if contains(ans.Sources, p) {
				cited = true
				break
			}
		}
		if cited {
			out.Cited++
		}
		bad := false
		for _, target := range wikiTargets(ans.Text) {
			if !retrieved[target] {
				bad = true
				break
			}
		}
		if bad {
			out.Invalid++
		}
		if !recalled || !cited {
			out.Failures = append(out.Failures, Failure{
				Question:  q.Question,
				Expected:  append([]string(nil), q.Expected...),
				Retrieved: append([]string(nil), ans.Retrieved...),
				Sources:   append([]string(nil), ans.Sources...),
			})
		}
	}
	return out, nil
}

// Report writes the run's summary in plain text: counts, percentages, the index and answer costs, and
// the failures.
func Report(w io.Writer, o Outcome, answerModel, embedModel string, idx embedjob.Report) {
	fmt.Fprintf(w, "ask eval (answer: %s; embeddings: %s)\n", answerModel, embedModel)
	fmt.Fprintf(w, "  questions: %d\n", o.Questions)
	fmt.Fprintf(w, "  retrieved an expected note: %d/%d (%.0f%%, need ≥ %.0f%%)\n",
		o.Recalled, o.Questions, 100*o.Recall(), 100*MinRecall)
	fmt.Fprintf(w, "  cited an expected note: %d/%d (%.0f%%, need ≥ %.0f%%)\n",
		o.Cited, o.Questions, 100*o.CitationHit(), 100*MinCitationHit)
	valid := "all resolve"
	if !o.CitationsResolve() {
		valid = fmt.Sprintf("%d answer(s) carry a citation to a non-retrieved note", o.Invalid)
	}
	fmt.Fprintf(w, "  citations: %s\n", valid)
	fmt.Fprintf(w, "  answers: %d tokens, $%.4f; index: %d chunks in %d call(s), %d tokens, $%.4f\n",
		o.Tokens, o.CostUSD, idx.Embedded, idx.Batches, idx.Tokens, idx.CostUSD)
	result := "PASS"
	if !o.Pass() {
		result = "FAIL"
	}
	fmt.Fprintf(w, "  result: %s\n", result)
	if len(o.Failures) > 0 {
		fmt.Fprintf(w, "  misses:\n")
		failures := append([]Failure(nil), o.Failures...)
		sort.SliceStable(failures, func(i, j int) bool { return failures[i].Question < failures[j].Question })
		for _, f := range failures {
			fmt.Fprintf(w, "    - %s\n", f.Question)
			fmt.Fprintf(w, "      expected: %s\n", strings.Join(f.Expected, ", "))
			fmt.Fprintf(w, "      retrieved: %s\n", strings.Join(f.Retrieved, ", "))
			fmt.Fprintf(w, "      cited: %s\n", strings.Join(f.Sources, ", "))
		}
	}
}
