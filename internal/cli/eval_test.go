package cli

import (
	"bytes"
	"context"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"testing"

	"github.com/AutumnsGrove/ink/internal/answerer"
	"github.com/AutumnsGrove/ink/internal/ask"
	"github.com/AutumnsGrove/ink/internal/embedder"
	"github.com/AutumnsGrove/ink/internal/embedjob"
)

// evalFakeEmbedder maps "tomato" text to one direction and everything else to another, with no network.
type evalFakeEmbedder struct{}

func (e *evalFakeEmbedder) Model() string { return "fake/eval-embed" }

func (e *evalFakeEmbedder) Embed(_ context.Context, texts []string) (embedder.Result, error) {
	vecs := make([][]float32, len(texts))
	for i, text := range texts {
		if strings.Contains(strings.ToLower(text), "tomato") {
			vecs[i] = []float32{1, 0}
		} else {
			vecs[i] = []float32{0, 1}
		}
	}
	return embedder.Result{Vectors: vecs, Model: e.Model(), Dims: 2, Tokens: 5, CostUSD: 0.0001}, nil
}

// evalFakeAnswerer cites the first passage header the prompt carries, so a retrieved note is cited.
type evalFakeAnswerer struct {
	reply string
}

var headerRE = regexp.MustCompile(`### \[\[([^\]]+)\]\]`)

func (a *evalFakeAnswerer) Model() string { return "fake/eval-answer" }

func (a *evalFakeAnswerer) Answer(_ context.Context, system, _ string) (answerer.Result, error) {
	reply := a.reply
	if reply == "" {
		m := headerRE.FindStringSubmatch(system)
		if len(m) != 2 {
			reply = "I could not find anything."
		} else {
			reply = "See [[" + m[1] + "]]."
		}
	}
	return answerer.Result{Text: reply, Model: a.Model(), Tokens: 20, CostUSD: 0.0005}, nil
}

func writeEvalFixture(t *testing.T) (corpusDir, envFile string) {
	t.Helper()
	corpusDir = t.TempDir()
	notes := filepath.Join(corpusDir, "notes", "Notes")
	if err := os.MkdirAll(notes, 0o755); err != nil {
		t.Fatalf("mkdir: %v", err)
	}
	if err := os.WriteFile(filepath.Join(notes, "tomato.md"), []byte("How to grow tomatoes in a sunny bed.\n"), 0o600); err != nil {
		t.Fatalf("write note: %v", err)
	}
	if err := os.WriteFile(filepath.Join(notes, "other.md"), []byte("Quiet notes about the weather.\n"), 0o600); err != nil {
		t.Fatalf("write note: %v", err)
	}
	questions := `[{"question":"How do I grow a tomato?","expected":["Notes/tomato.md"]}]`
	if err := os.WriteFile(filepath.Join(corpusDir, "questions.json"), []byte(questions), 0o600); err != nil {
		t.Fatalf("write questions: %v", err)
	}
	envFile = filepath.Join(t.TempDir(), ".env")
	if err := os.WriteFile(envFile, []byte("OPENROUTER_KEY=sk-eval-secret\n"), 0o600); err != nil {
		t.Fatalf("write env: %v", err)
	}
	return corpusDir, envFile
}

func TestRunEvalWith_PassesWhenRetrievalAndCitationHit(t *testing.T) {
	corpusDir, envFile := writeEvalFixture(t)
	factory := func(key, embedModel, answerModel string) (embedjob.Embedder, ask.Answerer) {
		if key != "sk-eval-secret" {
			t.Errorf("factory got key %q, want the env value", key)
		}
		if embedModel != embedder.DefaultModel || answerModel != answerer.DefaultModel {
			t.Errorf("models = %q / %q, want the defaults", embedModel, answerModel)
		}
		return &evalFakeEmbedder{}, &evalFakeAnswerer{}
	}
	var out, errBuf bytes.Buffer
	code := runEvalWith(context.Background(), []string{"-corpus", corpusDir, "-env", envFile}, &out, &errBuf, factory)
	if code != 0 {
		t.Fatalf("eval exit = %d: stderr=%s stdout=%s", code, errBuf.String(), out.String())
	}
	text := out.String()
	for _, want := range []string{
		"ask eval (answer: fake/eval-answer; embeddings: fake/eval-embed)",
		"retrieved an expected note: 1/1 (100%",
		"cited an expected note: 1/1 (100%",
		"citations: all resolve",
		"answers: 20 tokens, $0.0005; index: 2 chunks in 1 call(s), 5 tokens, $0.0001",
		"result: PASS",
	} {
		if !strings.Contains(text, want) {
			t.Errorf("eval report missing %q:\n%s", want, text)
		}
	}
}

func TestRunEvalWith_FailsWhenTheAnswerCitesNothing(t *testing.T) {
	corpusDir, envFile := writeEvalFixture(t)
	factory := func(_, _, _ string) (embedjob.Embedder, ask.Answerer) {
		return &evalFakeEmbedder{}, &evalFakeAnswerer{reply: "I am not sure."}
	}
	var out, errBuf bytes.Buffer
	code := runEvalWith(context.Background(), []string{"-corpus", corpusDir, "-env", envFile}, &out, &errBuf, factory)
	if code != 1 {
		t.Fatalf("eval exit = %d, want 1 (below threshold): %s", code, out.String())
	}
	if !strings.Contains(out.String(), "result: FAIL") {
		t.Errorf("eval report did not say FAIL:\n%s", out.String())
	}
}

func TestRunEvalWith_NeedsTheKeyAndNamesItOnlyInTheError(t *testing.T) {
	corpusDir, _ := writeEvalFixture(t)
	t.Setenv("OPENROUTER_KEY", "")
	called := false
	factory := func(_, _, _ string) (embedjob.Embedder, ask.Answerer) {
		called = true
		return &evalFakeEmbedder{}, &evalFakeAnswerer{}
	}
	var out, errBuf bytes.Buffer
	code := runEvalWith(context.Background(), []string{"-corpus", corpusDir, "-env", filepath.Join(t.TempDir(), "missing.env")}, &out, &errBuf, factory)
	if code != 1 {
		t.Fatalf("eval without a key exit = %d, want 1", code)
	}
	if called {
		t.Error("the factory was called with no key")
	}
	if !strings.Contains(errBuf.String(), "OPENROUTER_KEY") {
		t.Errorf("error should name the missing variable: %s", errBuf.String())
	}
	if strings.Contains(errBuf.String(), "sk-eval-secret") {
		t.Errorf("error echoed a key value: %s", errBuf.String())
	}
}

func TestRunEvalWith_RefusesACorpusThatDoesNotLoad(t *testing.T) {
	var out, errBuf bytes.Buffer
	factory := func(_, _, _ string) (embedjob.Embedder, ask.Answerer) {
		return &evalFakeEmbedder{}, &evalFakeAnswerer{}
	}
	code := runEvalWith(context.Background(), []string{"-corpus", t.TempDir(), "-env", "x"}, &out, &errBuf, factory)
	if code != 1 {
		t.Errorf("eval with no corpus exit = %d, want 1", code)
	}
}
