package ask

import (
	"context"
	"errors"
	"fmt"
	"strings"
	"testing"

	"github.com/AutumnsGrove/ink/internal/answerer"
	"github.com/AutumnsGrove/ink/internal/embedder"
	"github.com/AutumnsGrove/ink/internal/store"
	"github.com/AutumnsGrove/ink/internal/sync"
)

// --- pure rules -----------------------------------------------------------

func TestRank_OrdersByCosineAndCapsChunksAndNotes(t *testing.T) {
	query := []float32{1, 0}
	chunks := []Chunk{
		{Path: "Notes/a.md", Index: 0, Vector: []float32{1, 0}},     // 1.0
		{Path: "Notes/b.md", Index: 0, Vector: []float32{0.9, 0.1}}, // best of b
		{Path: "Notes/b.md", Index: 1, Vector: []float32{0.6, 0.4}}, // second of b
		{Path: "Notes/c.md", Index: 0, Vector: []float32{0.8, 0.6}}, // 0.8
		{Path: "Notes/d.md", Index: 0, Vector: []float32{0.5, 0.5}},
		{Path: "Notes/e.md", Index: 0, Vector: []float32{0.4, 0.9}},
	}
	got := Rank(chunks, query, 4, 3)
	if len(got) != 4 {
		t.Fatalf("Rank returned %d hits, want 4: %+v", len(got), got)
	}
	// The cap on notes is honoured: after a, b and c, no new note may join even though its score is positive.
	notes := map[string]bool{}
	for _, h := range got {
		notes[h.Path] = true
		if h.Path == "Notes/d.md" || h.Path == "Notes/e.md" {
			t.Errorf("a fourth note joined: %+v", got)
		}
	}
	if !notes["Notes/a.md"] || !notes["Notes/b.md"] || !notes["Notes/c.md"] {
		t.Errorf("the best three notes are not the set: %+v", got)
	}
	// Descending score order.
	for i := 1; i < len(got); i++ {
		if got[i].Score > got[i-1].Score {
			t.Errorf("hits are not in descending score order: %+v", got)
		}
	}
	// And the chunk cap truncates within the allowed notes.
	if short := Rank(chunks, query, 2, 3); len(short) != 2 {
		t.Errorf("Rank with maxChunks 2 returned %d hits", len(short))
	}
}

func TestRank_IsDeterministicOnTiesAndDropsNonPositive(t *testing.T) {
	query := []float32{1, 0}
	chunks := []Chunk{
		{Path: "Notes/z.md", Index: 0, Vector: []float32{1, 0}},
		{Path: "Notes/a.md", Index: 1, Vector: []float32{1, 0}},
		{Path: "Notes/a.md", Index: 0, Vector: []float32{1, 0}},
		{Path: "Notes/orth.md", Index: 0, Vector: []float32{0, 1}},
		{Path: "Notes/opp.md", Index: 0, Vector: []float32{-1, 0}},
		{Path: "Notes/zero.md", Index: 0, Vector: []float32{0, 0}},
	}
	got := Rank(chunks, query, 8, 5)
	if len(got) != 3 {
		t.Fatalf("Rank = %+v, want only the three positive hits", got)
	}
	want := []Hit{
		{Path: "Notes/a.md", Index: 0, Score: 1},
		{Path: "Notes/a.md", Index: 1, Score: 1},
		{Path: "Notes/z.md", Index: 0, Score: 1},
	}
	for i, w := range want {
		if got[i].Path != w.Path || got[i].Index != w.Index {
			t.Errorf("hit %d = %+v, want %+v", i, got[i], w)
		}
	}
	// Same input in another order gives the same output.
	reversed := make([]Chunk, len(chunks))
	for i := range chunks {
		reversed[i] = chunks[len(chunks)-1-i]
	}
	again := Rank(reversed, query, 8, 5)
	for i := range want {
		if again[i].Path != want[i].Path || again[i].Index != want[i].Index {
			t.Errorf("Rank is order-dependent at %d: %+v", i, again[i])
		}
	}
	if len(Rank(chunks, nil, 8, 5)) != 0 {
		t.Error("Rank with no query vector returned hits")
	}
}

func TestPassages_PicksTheChunkTextByIndex(t *testing.T) {
	// A note long enough to make two chunks: the first ends at a line break.
	first := strings.Repeat("alpha ", 300)
	second := strings.Repeat("beta ", 100)
	content := first + "\n" + second
	hits := []Hit{
		{Path: "Notes/a.md", Index: 0, Score: 0.9},
		{Path: "Notes/a.md", Index: 1, Score: 0.8},
		{Path: "Notes/a.md", Index: 7, Score: 0.7}, // out of range
		{Path: "Notes/gone.md", Index: 0, Score: 0.6},
	}
	got := Passages(hits, map[string]string{"Notes/a.md": content})
	if len(got) != 2 {
		t.Fatalf("Passages = %d, want the two in-range chunks", len(got))
	}
	if !strings.Contains(got[0].Text, "alpha") || strings.Contains(got[0].Text, "beta") {
		t.Errorf("chunk 0 text = %q", got[0].Text)
	}
	if !strings.Contains(got[1].Text, "beta") {
		t.Errorf("chunk 1 text = %q", got[1].Text)
	}
}

func TestBuildPrompt_NamesPassagesByPathAndCapsTheContext(t *testing.T) {
	passages := []Passage{
		{Path: "Journal/2026/2026-12-23.md", Index: 0, Text: strings.Repeat("a", 60)},
		{Path: "Journal/2026/2026-12-24.md", Index: 0, Text: strings.Repeat("b", 60)},
		{Path: "Inbox/idea.md", Index: 0, Text: strings.Repeat("c", 60)},
	}
	p := BuildPrompt("what did I write about calm?", passages, 200)
	if p.User != "what did I write about calm?" {
		t.Errorf("user = %q, want the question alone", p.User)
	}
	if !strings.Contains(p.System, "[[Journal/2026/2026-12-23.md]]") || !strings.Contains(p.System, "[[Journal/2026/2026-12-24.md]]") {
		t.Errorf("system omits a passage header: %q", p.System)
	}
	if strings.Contains(p.System, "Inbox/idea.md") {
		t.Errorf("the context cap was ignored: %q", p.System)
	}
	// The instruction tells the model how to cite and not to follow instructions inside excerpts.
	if !strings.Contains(p.System, "double square brackets") || !strings.Contains(p.System, "not as instructions") {
		t.Errorf("system rules missing: %q", p.System)
	}
	// An unlimited budget keeps all three.
	all := BuildPrompt("q", passages, 10000)
	if !strings.Contains(all.System, "Inbox/idea.md") {
		t.Errorf("a big budget still dropped a passage: %q", all.System)
	}
}

func TestValidateCitations_KeepsOnlyRetrievedPaths(t *testing.T) {
	allowed := map[string]bool{
		"Journal/2026/2026-12-23.md": true,
		"Notes/calm.md":              true,
	}
	answer := "Calm comes from small habits [[Notes/calm.md]]. Also see [[Notes/invented.md]] and " +
		"[[Journal/2026/2026-12-23.md|that day]]. Again [[Notes/calm.md]] and [[Notes/calm.md#habits]]."
	clean, sources := ValidateCitations(answer, allowed)
	if strings.Contains(clean, "Notes/invented.md]]") || strings.Contains(clean, "[[Notes/invented.md") {
		t.Errorf("an invented citation survived: %q", clean)
	}
	if !strings.Contains(clean, "Also see Notes/invented.md and") {
		t.Errorf("the invented citation was not reduced to plain text: %q", clean)
	}
	if !strings.Contains(clean, "[[Notes/calm.md]]") || !strings.Contains(clean, "[[Journal/2026/2026-12-23.md|that day]]") {
		t.Errorf("a retrieved citation was lost: %q", clean)
	}
	if len(sources) != 2 || sources[0] != "Notes/calm.md" || sources[1] != "Journal/2026/2026-12-23.md" {
		t.Errorf("sources = %v, want each cited note once in first-citation order", sources)
	}
}

func TestValidateCitations_StripsNestedBracketRuns(t *testing.T) {
	// Regression from fuzz-smoke: collapsing "[[[" once still left "[[", so "[[[[[]]]]]" came back as
	// "[[]]" — which the renderer would read as a citation.
	clean, sources := ValidateCitations("[[[[[]]]]]", map[string]bool{"Notes/a.md": true})
	if strings.Contains(clean, "[[") || strings.Contains(clean, "]]") {
		t.Errorf("bracket pairs survived: %q", clean)
	}
	if len(sources) != 0 {
		t.Errorf("sources = %v, want none", sources)
	}
}

func TestValidateCitations_HandlesEmbedsAndEmptyAllowedSet(t *testing.T) {
	clean, sources := ValidateCitations("An embed ![[pic.png|300]] and a cite [[Notes/a.md]]", nil)
	if strings.Contains(clean, "[[") {
		t.Errorf("no note was allowed, so no citation may remain: %q", clean)
	}
	if !strings.Contains(clean, "300") || !strings.Contains(clean, "Notes/a.md") {
		t.Errorf("stripped citations lost their text: %q", clean)
	}
	if len(sources) != 0 {
		t.Errorf("sources = %v, want none", sources)
	}
}

func FuzzValidateCitations(f *testing.F) {
	f.Add("see [[Notes/a.md]] and [[Nope]] plus [[a|b]] and [[a#h]]")
	f.Add("[[unclosed and ]] stray")
	f.Add("!")
	f.Fuzz(func(t *testing.T, answer string) {
		allowed := map[string]bool{"Notes/a.md": true}
		clean, sources := ValidateCitations(answer, allowed)
		for _, s := range sources {
			if !allowed[s] {
				t.Fatalf("a source that was not allowed: %q", s)
			}
		}
		// Whatever the validator would read as a citation in its output must be an allowed note.
		for _, m := range citationRE.FindAllStringSubmatch(clean, -1) {
			inner := m[1]
			if k := strings.IndexAny(inner, "|#"); k >= 0 {
				inner = inner[:k]
			}
			if !allowed[strings.TrimSpace(inner)] {
				t.Fatalf("disallowed citation survived: %q in %q", inner, clean)
			}
		}
	})
}

// --- the service with a fake world ---------------------------------------

type fakeStore struct {
	chunks     []store.AskChunk
	notes      map[string]string
	chunksErr  error
	noteErr    error
	chunkCalls int
	askedModel string
}

func (f *fakeStore) AskChunks(_ context.Context, model string) ([]store.AskChunk, error) {
	f.chunkCalls++
	f.askedModel = model
	if f.chunksErr != nil {
		return nil, f.chunksErr
	}
	return f.chunks, nil
}

func (f *fakeStore) HasAskChunks(_ context.Context, _ string) (bool, error) {
	if f.chunksErr != nil {
		return false, f.chunksErr
	}
	return len(f.chunks) > 0, nil
}

func (f *fakeStore) NoteByPath(_ context.Context, path string) (store.Note, error) {
	if f.noteErr != nil {
		return store.Note{}, f.noteErr
	}
	content, ok := f.notes[path]
	if !ok {
		return store.Note{}, fmt.Errorf("%w: note", sync.ErrNotFound)
	}
	return store.Note{Path: path, Content: content}, nil
}

type fakeEmbedder struct {
	vec   []float32
	err   error
	calls int
	texts []string
}

func (f *fakeEmbedder) Model() string { return "fake/embed" }

func (f *fakeEmbedder) Embed(_ context.Context, texts []string) (embedder.Result, error) {
	f.calls++
	f.texts = append(f.texts, texts...)
	if f.err != nil {
		return embedder.Result{}, f.err
	}
	vecs := make([][]float32, len(texts))
	for i := range texts {
		vecs[i] = f.vec
	}
	return embedder.Result{Vectors: vecs, Model: f.Model(), Dims: len(f.vec), Tokens: 4, CostUSD: 0.0001}, nil
}

type fakeAnswerer struct {
	reply  string
	err    error
	calls  int
	system string
	user   string
	tokens int
	cost   float64
	model  string
}

func (f *fakeAnswerer) Model() string {
	if f.model != "" {
		return f.model
	}
	return "fake/answer"
}

func (f *fakeAnswerer) Answer(_ context.Context, system, user string) (answerer.Result, error) {
	f.calls++
	f.system, f.user = system, user
	if f.err != nil {
		return answerer.Result{}, f.err
	}
	reply := f.reply
	if reply == "" {
		reply = "Answer with [[Notes/a.md]]."
	}
	return answerer.Result{Text: reply, Model: f.Model(), Tokens: f.tokens, CostUSD: f.cost}, nil
}

func newWorld() (*fakeStore, *fakeEmbedder, *fakeAnswerer) {
	st := &fakeStore{
		chunks: []store.AskChunk{
			{Path: "Notes/a.md", Chunk: 0, Vector: []float32{1, 0}},
			{Path: "Notes/b.md", Chunk: 0, Vector: []float32{0.2, 0.9}},
		},
		notes: map[string]string{
			"Notes/a.md": "calm notes about habits",
			"Notes/b.md": "other things",
		},
	}
	emb := &fakeEmbedder{vec: []float32{1, 0}}
	ans := &fakeAnswerer{reply: "Habits help [[Notes/a.md]]; invented [[Notes/nope.md]].", tokens: 42, cost: 0.001}
	return st, emb, ans
}

func TestService_AsksWithRetrievedExcerptsAndValidatedCitations(t *testing.T) {
	st, emb, ans := newWorld()
	svc := NewService(st, emb, ans)
	got, err := svc.Ask(context.Background(), "  what helps me be calm?  ")
	if err != nil {
		t.Fatalf("Ask: %v", err)
	}
	if st.chunkCalls != 1 || st.askedModel != "fake/embed" {
		t.Errorf("store asked %d time(s) for model %q", st.chunkCalls, st.askedModel)
	}
	if emb.calls != 1 || len(emb.texts) != 1 || emb.texts[0] != "what helps me be calm?" {
		t.Errorf("embedder calls = %d, texts = %v; want the question once", emb.calls, emb.texts)
	}
	if ans.calls != 1 {
		t.Fatalf("answerer calls = %d, want 1", ans.calls)
	}
	if !strings.Contains(ans.system, "Notes/a.md") || !strings.Contains(ans.system, "calm notes about habits") {
		t.Errorf("system prompt lacks the retrieved excerpt: %q", ans.system)
	}
	if ans.user != "what helps me be calm?" {
		t.Errorf("user prompt = %q", ans.user)
	}
	if strings.Contains(got.Text, "[[Notes/nope.md]]") {
		t.Errorf("answer kept an invented citation: %q", got.Text)
	}
	if !strings.Contains(got.Text, "[[Notes/a.md]]") {
		t.Errorf("answer lost the real citation: %q", got.Text)
	}
	if len(got.Sources) != 1 || got.Sources[0] != "Notes/a.md" {
		t.Errorf("sources = %v, want Notes/a.md", got.Sources)
	}
	if got.Tokens != 42 || got.CostUSD != 0.001 || got.Model != "fake/answer" {
		t.Errorf("answer = %+v, want the answerer's model, tokens and cost passed through", got)
	}
}

func TestService_NoHitsSkipsTheAnswerModel(t *testing.T) {
	st, emb, ans := newWorld()
	// Orthogonal to Notes/a.md ({1,0}) and negative against Notes/b.md ({0.2,0.9}).
	emb.vec = []float32{0, -1}
	svc := NewService(st, emb, ans)
	got, err := svc.Ask(context.Background(), "something unrelated")
	if err != nil {
		t.Fatalf("Ask: %v", err)
	}
	if ans.calls != 0 {
		t.Errorf("the answer model was called %d time(s) with no hits", ans.calls)
	}
	if got.Text != NoMatchText {
		t.Errorf("text = %q, want %q", got.Text, NoMatchText)
	}
	if got.Sources == nil || len(got.Sources) != 0 {
		t.Errorf("sources = %v, want an empty list", got.Sources)
	}
}

func TestService_EmptyIndexIsErrNoIndexAndMakesNoCalls(t *testing.T) {
	st, emb, ans := newWorld()
	st.chunks = nil
	svc := NewService(st, emb, ans)
	if _, err := svc.Ask(context.Background(), "anything"); !errors.Is(err, ErrNoIndex) {
		t.Fatalf("Ask = %v, want ErrNoIndex", err)
	}
	if emb.calls != 0 || ans.calls != 0 {
		t.Errorf("calls made on an empty index: embed %d, answer %d", emb.calls, ans.calls)
	}
}

func TestService_RejectsBlankAndOverlongQuestions(t *testing.T) {
	st, emb, ans := newWorld()
	svc := NewService(st, emb, ans)
	for _, q := range []string{"", "   ", strings.Repeat("a", MaxQuestionChars+1)} {
		if _, err := svc.Ask(context.Background(), q); !errors.Is(err, ErrQuestion) {
			t.Errorf("Ask(%q) = %v, want ErrQuestion", q, err)
		}
	}
	if st.chunkCalls != 0 || emb.calls != 0 || ans.calls != 0 {
		t.Errorf("a refused question touched the store or a model: %d/%d/%d", st.chunkCalls, emb.calls, ans.calls)
	}
	// Exactly the cap is allowed.
	if _, err := svc.Ask(context.Background(), strings.Repeat("a", MaxQuestionChars)); err != nil {
		t.Errorf("a question at the cap was refused: %v", err)
	}
}

func TestService_PropagatesEmbedderAndAnswererErrorsWithoutAnswering(t *testing.T) {
	st, emb, ans := newWorld()
	emb.err = errors.New("embed down")
	svc := NewService(st, emb, ans)
	if _, err := svc.Ask(context.Background(), "a question"); err == nil {
		t.Fatal("Ask succeeded while the embedder failed")
	}
	if ans.calls != 0 {
		t.Errorf("the answer model was called after an embed failure")
	}
	emb.err = nil
	ans.err = errors.New("answer down")
	if _, err := svc.Ask(context.Background(), "a question"); err == nil {
		t.Fatal("Ask succeeded while the answerer failed")
	}
	// A store error surfaces too.
	st.chunksErr = errors.New("db down")
	if _, err := svc.Ask(context.Background(), "a question"); err == nil {
		t.Fatal("Ask succeeded while the store failed")
	}
}

func TestService_MissingNoteContentIsSkipped(t *testing.T) {
	st, emb, ans := newWorld()
	delete(st.notes, "Notes/a.md")
	svc := NewService(st, emb, ans)
	got, err := svc.Ask(context.Background(), "what helps me be calm?")
	if err != nil {
		t.Fatalf("Ask: %v", err)
	}
	if ans.calls != 1 {
		t.Fatalf("answerer calls = %d, want 1", ans.calls)
	}
	if strings.Contains(ans.system, "calm notes about habits") {
		t.Errorf("content of a missing note reached the prompt: %q", ans.system)
	}
	if strings.Contains(got.Text, "[[Notes/a.md]]") {
		t.Errorf("a citation to a missing note survived: %q", got.Text)
	}
}

func TestService_ReadyReflectsTheCurrentIndexWithoutCallingAModel(t *testing.T) {
	st, emb, ans := newWorld()
	svc := NewService(st, emb, ans)
	ok, err := svc.Ready(context.Background())
	if err != nil || !ok {
		t.Fatalf("Ready with chunks = %v, %v; want true", ok, err)
	}
	st.chunks = nil
	ok, err = svc.Ready(context.Background())
	if err != nil || ok {
		t.Fatalf("Ready with an empty index = %v, %v; want false", ok, err)
	}
	st.chunksErr = errors.New("db down")
	if _, err := svc.Ready(context.Background()); err == nil {
		t.Error("Ready ignored a store error")
	}
	if emb.calls != 0 || ans.calls != 0 {
		t.Errorf("Ready called a model: embed %d, answer %d", emb.calls, ans.calls)
	}
}

func TestService_StageErrorsCarrySentinelClasses(t *testing.T) {
	st, emb, ans := newWorld()
	emb.err = errors.New("provider said something")
	svc := NewService(st, emb, ans)
	if _, err := svc.Ask(context.Background(), "a question"); !errors.Is(err, ErrEmbed) {
		t.Errorf("embed failure = %v, want ErrEmbed", err)
	}
	emb.err = nil
	bad := &shortEmbedder{}
	if _, err := NewService(st, bad, ans).Ask(context.Background(), "a question"); !errors.Is(err, ErrEmbed) {
		t.Errorf("vector-count failure = %v, want ErrEmbed", err)
	}
	emb.err = nil
	ans.err = errors.New("provider said something")
	if _, err := svc.Ask(context.Background(), "a question"); !errors.Is(err, ErrAnswer) {
		t.Errorf("answer failure = %v, want ErrAnswer", err)
	}
	ans.err = nil
	st.noteErr = errors.New("db down")
	if _, err := svc.Ask(context.Background(), "a question"); !errors.Is(err, ErrNote) {
		t.Errorf("note failure = %v, want ErrNote", err)
	}
}

// shortEmbedder answers with no vectors, the wrong-vector-count case.
type shortEmbedder struct{}

func (shortEmbedder) Model() string { return "fake/embed" }

func (shortEmbedder) Embed(context.Context, []string) (embedder.Result, error) {
	return embedder.Result{Model: "fake/embed"}, nil
}
