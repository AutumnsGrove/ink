package server

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"strings"
	"testing"
	"time"

	"github.com/AutumnsGrove/ink/internal/answerer"
	"github.com/AutumnsGrove/ink/internal/ask"
	"github.com/AutumnsGrove/ink/internal/embedder"
	"github.com/AutumnsGrove/ink/internal/store"
	"github.com/AutumnsGrove/ink/internal/sync"
)

// fakeAsker records the question and answers from its configured result, or blocks until the request's
// context ends (for the timeout test).
type fakeAsker struct {
	answer   ask.Answer
	err      error
	ready    bool
	readyErr error
	block    bool
	calls    int
	question string
}

func (f *fakeAsker) Ready(_ context.Context) (bool, error) {
	if f.readyErr != nil {
		return false, f.readyErr
	}
	return f.ready, nil
}

func (f *fakeAsker) Ask(ctx context.Context, question string) (ask.Answer, error) {
	f.calls++
	f.question = question
	if f.block {
		<-ctx.Done()
		return ask.Answer{}, ctx.Err()
	}
	if f.err != nil {
		return ask.Answer{}, f.err
	}
	return f.answer, nil
}

func newAskServer(t *testing.T, a Asker) (*Server, *store.Store, http.Handler) {
	t.Helper()
	s, err := store.Open(t.Context(), t.TempDir())
	if err != nil {
		t.Fatalf("store.Open: %v", err)
	}
	t.Cleanup(func() { _ = s.Close() })
	eng := sync.New(s)
	log := slog.New(slog.NewTextHandler(io.Discard, nil))
	opts := []Option{WithData(s, eng)}
	if a != nil {
		opts = append(opts, WithAsk(a))
	}
	srv := New("r99.abc1234", log, testStatic(), testConfig(), opts...)
	return srv, s, srv.Handler()
}

func askJSON(t *testing.T, question string) []byte {
	t.Helper()
	b, err := json.Marshal(map[string]string{"question": question})
	if err != nil {
		t.Fatalf("marshal: %v", err)
	}
	return b
}

func TestAsk_HappyReturnsTheAnswerSourcesAndModel(t *testing.T) {
	f := &fakeAsker{answer: ask.Answer{
		Text:    "Calm comes from habits [[Journal/2026/2026-12-23.md]].",
		Sources: []string{"Journal/2026/2026-12-23.md"},
		Model:   "fake/model",
	}}
	_, _, h := newAskServer(t, f)
	rec := requestBody(t, h, http.MethodPost, "/api/ask", askJSON(t, "  what is calm?  "), writeHeaders(nil))
	if rec.Code != http.StatusOK {
		t.Fatalf("ask = %d: %s", rec.Code, rec.Body.String())
	}
	var body struct {
		Answer  string   `json:"answer"`
		Sources []string `json:"sources"`
		Model   string   `json:"model"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &body); err != nil {
		t.Fatalf("ask body: %v", err)
	}
	if f.calls != 1 || f.question != "what is calm?" {
		t.Errorf("asker calls = %d, question = %q; want the trimmed question once", f.calls, f.question)
	}
	if body.Answer != f.answer.Text || body.Model != "fake/model" {
		t.Errorf("body = %+v", body)
	}
	if len(body.Sources) != 1 || body.Sources[0] != "Journal/2026/2026-12-23.md" {
		t.Errorf("sources = %v", body.Sources)
	}
}

func TestAskAvailable_ReportsWhetherTheServerCanAnswer(t *testing.T) {
	_, _, off := newAskServer(t, nil)
	rec := request(t, off, http.MethodGet, "/api/ask", "example.test", authed())
	if rec.Code != http.StatusOK {
		t.Fatalf("GET /api/ask = %d, want 200", rec.Code)
	}
	var body struct {
		Available bool `json:"available"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &body); err != nil {
		t.Fatalf("body: %v", err)
	}
	if body.Available {
		t.Errorf("available = true without an asker")
	}
	_, _, on := newAskServer(t, &fakeAsker{answer: ask.Answer{Text: "ok"}, ready: true})
	rec = request(t, on, http.MethodGet, "/api/ask", "example.test", authed())
	if err := json.Unmarshal(rec.Body.Bytes(), &body); err != nil {
		t.Fatalf("body: %v", err)
	}
	if !body.Available {
		t.Errorf("available = false with an asker wired and an index ready")
	}
	// A wired asker with an empty index is not available: the card stays hidden until there is
	// something to retrieve from (D118).
	_, _, empty := newAskServer(t, &fakeAsker{ready: false})
	rec = request(t, empty, http.MethodGet, "/api/ask", "example.test", authed())
	if err := json.Unmarshal(rec.Body.Bytes(), &body); err != nil {
		t.Fatalf("body: %v", err)
	}
	if body.Available {
		t.Errorf("available = true with an empty meaning index")
	}
	// A ready-check failure reads as unavailable, never as a leaked error.
	_, _, broken := newAskServer(t, &fakeAsker{readyErr: errors.New("db down")})
	rec = request(t, broken, http.MethodGet, "/api/ask", "example.test", authed())
	if rec.Code != http.StatusOK {
		t.Fatalf("GET /api/ask on a ready failure = %d, want 200", rec.Code)
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &body); err != nil {
		t.Fatalf("body: %v", err)
	}
	if body.Available || strings.Contains(rec.Body.String(), "db down") {
		t.Errorf("a ready failure = %s, want available false with no detail", rec.Body.String())
	}
	// Identity holds on the availability probe too.
	rec = request(t, on, http.MethodGet, "/api/ask", "example.test", nil)
	if rec.Code != http.StatusForbidden {
		t.Errorf("unauthenticated GET /api/ask = %d, want 403", rec.Code)
	}
}

func TestAsk_UnconfiguredAnswers503WithNoContent(t *testing.T) {
	_, _, h := newAskServer(t, nil)
	rec := requestBody(t, h, http.MethodPost, "/api/ask", askJSON(t, "anything"), writeHeaders(nil))
	if rec.Code != http.StatusServiceUnavailable {
		t.Fatalf("unconfigured ask = %d, want 503", rec.Code)
	}
	var body apiErrorBody
	if err := json.Unmarshal(rec.Body.Bytes(), &body); err != nil {
		t.Fatalf("error body: %v", err)
	}
	if body.Error.Code != "unavailable" {
		t.Errorf("code = %q, want unavailable", body.Error.Code)
	}
}

func TestAsk_BadRequestsAreRefused(t *testing.T) {
	f := &fakeAsker{answer: ask.Answer{Text: "ok"}}
	_, _, h := newAskServer(t, f)
	cases := []struct {
		name string
		body []byte
		want int
	}{
		{"malformed JSON", []byte("{"), http.StatusBadRequest},
		{"missing question", askJSON(t, "   "), http.StatusBadRequest},
		{"overlong question", askJSON(t, strings.Repeat("a", ask.MaxQuestionChars+1)), http.StatusRequestEntityTooLarge},
		{"oversize body", append([]byte(`{"question":"`), append([]byte(strings.Repeat("a", askRequestMaxBytes)), '"', '}')...), http.StatusRequestEntityTooLarge},
	}
	for _, tc := range cases {
		rec := requestBody(t, h, http.MethodPost, "/api/ask", tc.body, writeHeaders(nil))
		if rec.Code != tc.want {
			t.Errorf("%s: status %d, want %d (%s)", tc.name, rec.Code, tc.want, rec.Body.String())
		}
	}
	if f.calls != 0 {
		t.Errorf("a refused request still called the asker %d time(s)", f.calls)
	}
}

func TestAsk_ErrorMappingNeverEchoesContent(t *testing.T) {
	cases := []struct {
		name string
		err  error
		want int
		code string
	}{
		{"empty index", ask.ErrNoIndex, http.StatusServiceUnavailable, "unavailable"},
		{"bad question", ask.ErrQuestion, http.StatusBadRequest, "invalid"},
		{"upstream failure", errors.New("secret provider detail: prompt text"), http.StatusBadGateway, "upstream"},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			f := &fakeAsker{err: tc.err}
			_, _, h := newAskServer(t, f)
			rec := requestBody(t, h, http.MethodPost, "/api/ask", askJSON(t, "private question text"), writeHeaders(nil))
			if rec.Code != tc.want {
				t.Fatalf("status = %d, want %d (%s)", rec.Code, tc.want, rec.Body.String())
			}
			var body apiErrorBody
			if err := json.Unmarshal(rec.Body.Bytes(), &body); err != nil {
				t.Fatalf("error body: %v", err)
			}
			if body.Error.Code != tc.code {
				t.Errorf("code = %q, want %q", body.Error.Code, tc.code)
			}
			if strings.Contains(rec.Body.String(), "secret provider detail") || strings.Contains(rec.Body.String(), "private question") {
				t.Errorf("the error echoes content: %s", rec.Body.String())
			}
		})
	}
}

func TestAsk_TimeoutAnswers504(t *testing.T) {
	f := &fakeAsker{block: true}
	srv, _, h := newAskServer(t, f)
	srv.askTimeout = 10 * time.Millisecond
	rec := requestBody(t, h, http.MethodPost, "/api/ask", askJSON(t, "a slow one"), writeHeaders(nil))
	if rec.Code != http.StatusGatewayTimeout {
		t.Fatalf("slow ask = %d, want 504 (%s)", rec.Code, rec.Body.String())
	}
	var body apiErrorBody
	if err := json.Unmarshal(rec.Body.Bytes(), &body); err != nil {
		t.Fatalf("error body: %v", err)
	}
	if body.Error.Code != "timeout" {
		t.Errorf("code = %q, want timeout", body.Error.Code)
	}
}

func TestAsk_GuardsHoldLikeEveryOtherRoute(t *testing.T) {
	f := &fakeAsker{answer: ask.Answer{Text: "ok"}}
	_, _, h := newAskServer(t, f)
	// No identity header.
	rec := requestBody(t, h, http.MethodPost, "/api/ask", askJSON(t, "q"), map[string]string{"Origin": "https://example.test"})
	if rec.Code != http.StatusForbidden {
		t.Errorf("unauthenticated ask = %d, want 403", rec.Code)
	}
	// No Origin on a state-changing request.
	rec = requestBody(t, h, http.MethodPost, "/api/ask", askJSON(t, "q"), map[string]string{"Tailscale-User-Login": testOwner})
	if rec.Code != http.StatusForbidden {
		t.Errorf("ask without Origin = %d, want 403", rec.Code)
	}
	if f.calls != 0 {
		t.Errorf("an unauthenticated request reached the asker %d time(s)", f.calls)
	}
	// GET is only the availability probe: it answers whether ask is wired and never calls the asker.
	rec = request(t, h, http.MethodGet, "/api/ask", "example.test", authed())
	if rec.Code != http.StatusOK {
		t.Errorf("GET /api/ask = %d, want 200", rec.Code)
	}
	if f.calls != 0 {
		t.Errorf("the availability probe called the asker %d time(s)", f.calls)
	}
}

// askFakeEmbedder and askFakeAnswerer stand in for the two models in a service-level server test: no
// network, no key.
type askFakeEmbedder struct {
	calls int
}

func (f *askFakeEmbedder) Model() string { return "fake/embed" }

func (f *askFakeEmbedder) Embed(_ context.Context, texts []string) (embedder.Result, error) {
	f.calls++
	vecs := make([][]float32, len(texts))
	for i := range texts {
		vecs[i] = []float32{1, 0}
	}
	return embedder.Result{Vectors: vecs, Model: f.Model(), Dims: 2}, nil
}

func TestAsk_ServiceEndToEndWithFakesValidatesCitations(t *testing.T) {
	srv, s, h := newAskServer(t, nil)
	res := pushNote(t, h, "dev1", 1, "Journal/2026/2026-12-23.md", "Calm comes from small habits.\n")
	if res.Result != sync.ResultOK {
		t.Fatalf("push note: %+v", res)
	}
	seedMeaning(t, s, []store.EmbeddingRow{{
		Path: "Journal/2026/2026-12-23.md", Chunk: 0, ChunkHash: "c0", HeadHash: res.HeadHash,
		Model: "fake/embed", Dims: 2, Vector: []float32{1, 0},
	}})
	emb := &askFakeEmbedder{}
	ans := &answerer.Fake{Reply: "Small habits help [[Journal/2026/2026-12-23.md]] and [[Notes/nope.md]]."}
	srv.asker = ask.NewService(s, emb, ans)

	rec := requestBody(t, h, http.MethodPost, "/api/ask", askJSON(t, "what makes me calm?"), writeHeaders(nil))
	if rec.Code != http.StatusOK {
		t.Fatalf("ask = %d: %s", rec.Code, rec.Body.String())
	}
	var body struct {
		Answer  string   `json:"answer"`
		Sources []string `json:"sources"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &body); err != nil {
		t.Fatalf("ask body: %v", err)
	}
	if emb.calls != 1 || ans.Calls != 1 {
		t.Errorf("model calls: embed %d, answer %d; want 1 each", emb.calls, ans.Calls)
	}
	if !strings.Contains(body.Answer, "[[Journal/2026/2026-12-23.md]]") {
		t.Errorf("answer lost the real citation: %q", body.Answer)
	}
	if strings.Contains(body.Answer, "[[Notes/nope.md]]") {
		t.Errorf("answer kept an invented citation: %q", body.Answer)
	}
	if len(body.Sources) != 1 || body.Sources[0] != "Journal/2026/2026-12-23.md" {
		t.Errorf("sources = %v", body.Sources)
	}
	if !strings.Contains(ans.System, "Calm comes from small habits") {
		t.Errorf("the retrieved excerpt did not reach the prompt: %q", ans.System)
	}
}

func TestAsk_FailureLogsOnlyTheStageClass(t *testing.T) {
	var logged bytes.Buffer
	log := slog.New(slog.NewTextHandler(&logged, nil))
	s, err := store.Open(t.Context(), t.TempDir())
	if err != nil {
		t.Fatalf("store.Open: %v", err)
	}
	t.Cleanup(func() { _ = s.Close() })
	eng := sync.New(s)
	f := &fakeAsker{err: fmt.Errorf("%w: provider secret detail private-question", ask.ErrAnswer)}
	srv := New("r99.abc1234", log, testStatic(), testConfig(), WithData(s, eng), WithAsk(f))
	rec := requestBody(t, srv.Handler(), http.MethodPost, "/api/ask", askJSON(t, "private-question"), writeHeaders(nil))
	if rec.Code != http.StatusBadGateway {
		t.Fatalf("status = %d, want 502", rec.Code)
	}
	text := logged.String()
	if !strings.Contains(text, `reason=answer`) {
		t.Errorf("log = %q, want reason=answer", text)
	}
	if strings.Contains(text, "private-question") || strings.Contains(text, "secret provider detail") {
		t.Errorf("log leaked content: %q", text)
	}
}
