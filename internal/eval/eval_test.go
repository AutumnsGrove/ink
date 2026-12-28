package eval

import (
	"bytes"
	"context"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/AutumnsGrove/ink/internal/ask"
	"github.com/AutumnsGrove/ink/internal/embedder"
	"github.com/AutumnsGrove/ink/internal/embedjob"
)

// fakeAsker answers each question from a map, so the metrics can be asserted without a model.
type fakeAsker struct {
	answers map[string]ask.Answer
}

func (f *fakeAsker) Ask(_ context.Context, question string) (ask.Answer, error) {
	return f.answers[question], nil
}

func TestLoadCorpus_ReadsTheFixtureCorpusAndValidatesExpectedPaths(t *testing.T) {
	c, err := LoadCorpus(filepath.Join("..", "..", "eval", "corpus"))
	if err != nil {
		t.Fatalf("LoadCorpus: %v", err)
	}
	if len(c.Notes) < 10 {
		t.Errorf("fixture corpus has %d notes, want at least 10", len(c.Notes))
	}
	if len(c.Questions) < 10 {
		t.Errorf("fixture corpus has %d questions, want at least 10", len(c.Questions))
	}
	for _, q := range c.Questions {
		if strings.TrimSpace(q.Question) == "" || len(q.Expected) == 0 {
			t.Errorf("fixture question incomplete: %+v", q)
		}
	}
}

func TestLoadCorpus_RefusesAMissingExpectedNote(t *testing.T) {
	dir := t.TempDir()
	if err := os.MkdirAll(filepath.Join(dir, "notes"), 0o755); err != nil {
		t.Fatalf("mkdir: %v", err)
	}
	if err := os.WriteFile(filepath.Join(dir, "notes", "a.md"), []byte("alpha\n"), 0o600); err != nil {
		t.Fatalf("write: %v", err)
	}
	if err := os.WriteFile(filepath.Join(dir, "questions.json"), []byte(`[{"question":"q","expected":["notes/missing.md"]}]`), 0o600); err != nil {
		t.Fatalf("write questions: %v", err)
	}
	if _, err := LoadCorpus(dir); err == nil {
		t.Fatal("LoadCorpus accepted a question expecting a note that is not in the corpus")
	}
}

func TestLoadCorpus_RefusesAnEmptyOrMissingCorpus(t *testing.T) {
	if _, err := LoadCorpus(t.TempDir()); err == nil {
		t.Fatal("LoadCorpus accepted a directory with no notes")
	}
}

func TestRun_TalliesRecallCitationsAndInvalidLeftovers(t *testing.T) {
	c := Corpus{
		Notes: map[string]string{
			"a.md": "a", "b.md": "b", "c.md": "c", "d.md": "d", "e.md": "e",
		},
		Questions: []Question{
			{Question: "q1", Expected: []string{"a.md"}},
			{Question: "q2", Expected: []string{"c.md"}},
			{Question: "q3", Expected: []string{"e.md"}},
		},
	}
	svc := &fakeAsker{answers: map[string]ask.Answer{
		"q1": {Text: "see [[a.md]]", Sources: []string{"a.md"}, Retrieved: []string{"a.md", "b.md"}, Tokens: 10, CostUSD: 0.001},
		"q2": {Text: "nothing", Sources: []string{}, Retrieved: []string{"d.md"}, Tokens: 12, CostUSD: 0.002},
		"q3": {Text: "see [[e.md]] and [[ghost.md]]", Sources: []string{"e.md"}, Retrieved: []string{"e.md"}, Tokens: 14, CostUSD: 0.003},
	}}
	out, err := Run(context.Background(), c, svc)
	if err != nil {
		t.Fatalf("Run: %v", err)
	}
	if out.Questions != 3 || out.Recalled != 2 || out.Cited != 2 {
		t.Errorf("counts = %+v, want 3 questions, 2 recalled, 2 cited", out)
	}
	if out.Invalid != 1 {
		t.Errorf("Invalid = %d, want 1 (q3 leaves a citation to a non-retrieved note)", out.Invalid)
	}
	if out.CitationsResolve() {
		t.Error("CitationsResolve = true while an answer carries a non-retrieved citation")
	}
	if out.Tokens != 36 || out.CostUSD != 0.006 {
		t.Errorf("usage = %d tokens, $%v; want the sum of the answers", out.Tokens, out.CostUSD)
	}
	if out.Pass() {
		t.Error("Pass = true below the thresholds")
	}
	if len(out.Failures) != 1 || out.Failures[0].Question != "q2" {
		t.Errorf("failures = %+v, want only q2", out.Failures)
	}
}

func TestOutcome_PassThresholds(t *testing.T) {
	// 10 questions: recall 9/10 = 90%, citation hit 8/10 = 80% — exactly the thresholds, passes.
	ok := Outcome{Questions: 10, Recalled: 9, Cited: 8}
	if !ok.Pass() {
		t.Error("exactly at the thresholds should pass")
	}
	// One below either threshold fails.
	if (Outcome{Questions: 10, Recalled: 8, Cited: 10}).Pass() {
		t.Error("recall below 90% passed")
	}
	if (Outcome{Questions: 10, Recalled: 10, Cited: 7}).Pass() {
		t.Error("citation hit below 80% passed")
	}
	if (Outcome{Questions: 10, Recalled: 10, Cited: 10, Invalid: 1}).Pass() {
		t.Error("an invalid citation passed")
	}
	if (Outcome{}).Pass() {
		t.Error("an empty outcome passed")
	}
}

func TestBuildIndex_IndexesAndEmbedsTheCorpusThenCleansUp(t *testing.T) {
	c := Corpus{
		Notes: map[string]string{
			"Notes/a.md": "tomato growing guide\n",
			"Notes/b.md": "quiet other things\n",
		},
		Questions: []Question{{Question: "q", Expected: []string{"Notes/a.md"}}},
	}
	emb := &keywordEmbedder{}
	st, idx, cleanup, err := BuildIndex(context.Background(), c, emb)
	if err != nil {
		t.Fatalf("BuildIndex: %v", err)
	}
	defer cleanup()
	rows, err := st.AskChunks(context.Background(), emb.Model())
	if err != nil {
		t.Fatalf("AskChunks: %v", err)
	}
	if len(rows) != 2 {
		t.Errorf("index holds %d chunks, want 2 (one per corpus note)", len(rows))
	}
	note, err := st.NoteByPath(context.Background(), "Notes/a.md")
	if err != nil {
		t.Fatalf("NoteByPath: %v", err)
	}
	if !strings.Contains(note.Content, "tomato") {
		t.Errorf("note content = %q, want the corpus note", note.Content)
	}
	if emb.Model() == "" {
		t.Error("fake embedder has no model")
	}
	if idx.Embedded != 2 || idx.Notes != 2 {
		t.Errorf("index report = %+v, want 2 notes embedded", idx)
	}
}

func TestReport_WritesTheSummaryAndMisses(t *testing.T) {
	out := Outcome{
		Questions: 2,
		Recalled:  1,
		Cited:     1,
		Failures: []Failure{{
			Question:  "How do I mend a sock?",
			Expected:  []string{"Notes/sewing.md"},
			Retrieved: []string{"Notes/other.md"},
			Sources:   []string{},
		}},
	}
	var buf bytes.Buffer
	Report(&buf, out, "fake/answer", "fake/embed", embedjob.Report{Embedded: 3, Batches: 1, Tokens: 40, CostUSD: 0.0002})
	text := buf.String()
	for _, want := range []string{
		"ask eval (answer: fake/answer; embeddings: fake/embed)",
		"questions: 2",
		"retrieved an expected note: 1/2 (50%",
		"cited an expected note: 1/2 (50%",
		"citations: all resolve",
		"result: FAIL",
		"How do I mend a sock?",
		"expected: Notes/sewing.md",
	} {
		if !strings.Contains(text, want) {
			t.Errorf("report missing %q:\n%s", want, text)
		}
	}
}

// keywordEmbedder is a local fake: tomato text embeds one way, everything else another. No network.
type keywordEmbedder struct{}

func (e *keywordEmbedder) Model() string { return "fake/eval-embed" }

func (e *keywordEmbedder) Embed(_ context.Context, texts []string) (embedder.Result, error) {
	vecs := make([][]float32, len(texts))
	for i, text := range texts {
		if strings.Contains(strings.ToLower(text), "tomato") {
			vecs[i] = []float32{1, 0}
		} else {
			vecs[i] = []float32{0, 1}
		}
	}
	return embedder.Result{Vectors: vecs, Model: e.Model(), Dims: 2}, nil
}
