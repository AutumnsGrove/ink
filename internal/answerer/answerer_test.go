package answerer

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

// fakeServer is a local stand-in for OpenRouter's chat-completions endpoint: it records what it was sent
// and answers in the SSE shape Nova's provider parses. No live provider is ever dialled.
type fakeServer struct {
	*httptest.Server
	calls  int
	path   string
	auth   string
	body   map[string]any
	status int
	reply  string
}

func newFake(t *testing.T) *fakeServer {
	t.Helper()
	f := &fakeServer{status: http.StatusOK}
	f.Server = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		f.calls++
		f.path = r.URL.Path
		f.auth = r.Header.Get("Authorization")
		f.body = nil
		if err := json.NewDecoder(r.Body).Decode(&f.body); err != nil {
			http.Error(w, "bad json", http.StatusBadRequest)
			return
		}
		if f.status != http.StatusOK {
			w.WriteHeader(f.status)
			_, _ = w.Write([]byte(f.reply))
			return
		}
		w.Header().Set("Content-Type", "text/event-stream")
		lines := []string{
			`data: {"choices":[{"delta":{"content":"Calm "}}]}` + "\n\n",
			`data: {"choices":[{"delta":{"content":"is a habit [[Notes/calm.md]]"},"finish_reason":"stop"}]}` + "\n\n",
			`data: {"choices":[],"usage":{"prompt_tokens":10,"completion_tokens":5,"total_tokens":15,"cost":0.0007}}` + "\n\n",
			"data: [DONE]\n\n",
		}
		for _, l := range lines {
			_, _ = w.Write([]byte(l))
		}
	}))
	t.Cleanup(f.Close)
	return f
}

func TestClient_AnswerSendsTheModelKeyAndCapsAndReturnsTextWithUsage(t *testing.T) {
	fake := newFake(t)
	c := NewWithEndpoint("sk-test-key", DefaultModel, fake.URL, 0, nil)
	out, err := c.Answer(context.Background(), "the rules", "what is calm?")
	if err != nil {
		t.Fatalf("Answer: %v", err)
	}
	if fake.path != "/chat/completions" {
		t.Errorf("path = %q, want /chat/completions", fake.path)
	}
	if fake.auth != "Bearer sk-test-key" {
		t.Errorf("authorization header missing or wrong")
	}
	if fake.body["model"] != DefaultModel {
		t.Errorf("model sent = %v, want %s", fake.body["model"], DefaultModel)
	}
	if fake.body["max_tokens"] != float64(DefaultMaxTokens) {
		t.Errorf("max_tokens sent = %v, want %d", fake.body["max_tokens"], DefaultMaxTokens)
	}
	msgs, _ := fake.body["messages"].([]any)
	if len(msgs) != 2 {
		t.Fatalf("messages sent = %d, want system then user", len(msgs))
	}
	first, _ := msgs[0].(map[string]any)
	second, _ := msgs[1].(map[string]any)
	if first["role"] != "system" || first["content"] != "the rules" || second["role"] != "user" || second["content"] != "what is calm?" {
		t.Errorf("messages = %v", msgs)
	}
	if out.Text != "Calm is a habit [[Notes/calm.md]]" {
		t.Errorf("text = %q", out.Text)
	}
	if out.Model != DefaultModel {
		t.Errorf("model = %q, want the configured id", out.Model)
	}
	if out.Tokens != 15 || out.CostUSD != 0.0007 {
		t.Errorf("usage = %d tokens, $%v; want the provider's report passed through", out.Tokens, out.CostUSD)
	}
}

func TestClient_AnswerDefaultModelAndCap(t *testing.T) {
	fake := newFake(t)
	c := NewWithEndpoint("sk-test-key", "", fake.URL, 120, nil)
	if c.Model() != DefaultModel {
		t.Errorf("Model() = %q, want %q", c.Model(), DefaultModel)
	}
	if _, err := c.Answer(context.Background(), "s", "u"); err != nil {
		t.Fatalf("Answer: %v", err)
	}
	if fake.body["max_tokens"] != float64(120) {
		t.Errorf("max_tokens = %v, want the configured cap 120", fake.body["max_tokens"])
	}
}

func TestClient_AnswerScrubsTheKeyFromAProviderError(t *testing.T) {
	fake := newFake(t)
	fake.status = http.StatusUnauthorized
	fake.reply = `{"error":{"message":"bad key sk-test-key"}}`
	c := NewWithEndpoint("sk-test-key", DefaultModel, fake.URL, 0, nil)
	_, err := c.Answer(context.Background(), "the rules", "a question with private note text")
	if err == nil {
		t.Fatal("Answer succeeded on a 401, want an error")
	}
	if strings.Contains(err.Error(), "sk-test-key") {
		t.Errorf("the error echoes the API key: %v", err)
	}
	if strings.Contains(err.Error(), "private note text") || strings.Contains(err.Error(), "the rules") {
		t.Errorf("the error echoes the prompt: %v", err)
	}
}

func TestClient_AnswerRefusesAnEmptyReply(t *testing.T) {
	fake := newFake(t)
	fake.status = http.StatusOK
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		w.Header().Set("Content-Type", "text/event-stream")
		_, _ = w.Write([]byte(`data: {"choices":[{"delta":{"content":""},"finish_reason":"stop"}]}` + "\n\n"))
		_, _ = w.Write([]byte("data: [DONE]\n\n"))
	}))
	t.Cleanup(srv.Close)
	c := NewWithEndpoint("sk-test-key", DefaultModel, srv.URL, 0, nil)
	if _, err := c.Answer(context.Background(), "s", "u"); err == nil {
		t.Fatal("an empty answer succeeded, want an error")
	}
	_ = fake
}

func TestFake_RecordsCalls(t *testing.T) {
	f := &Fake{Reply: "hi [[Notes/a.md]]", Tokens: 9, CostUSD: 0.002}
	out, err := f.Answer(context.Background(), "s", "u")
	if err != nil {
		t.Fatalf("Fake.Answer: %v", err)
	}
	if f.Calls != 1 || f.System != "s" || f.User != "u" {
		t.Errorf("fake recording = %+v", f)
	}
	if out.Text != "hi [[Notes/a.md]]" || out.Tokens != 9 || out.CostUSD != 0.002 {
		t.Errorf("fake result = %+v", out)
	}
}
