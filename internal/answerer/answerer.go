// Package answerer is the one outbound door for "ask your notes" (S11, D117): one-shot chat completions
// through Nova's chat seam (provider/chat over provider/openrouter) against OpenRouter's
// chat-completions endpoint. The API key reaches this package as a value the operator put in ~/ink/.env;
// it is scrubbed from every error and never printed, logged or returned.
package answerer

import (
	"context"
	"errors"
	"fmt"
	"net/http"
	"strings"

	"github.com/AutumnsGrove/nova/message"
	"github.com/AutumnsGrove/nova/provider"
	"github.com/AutumnsGrove/nova/provider/chat"
	"github.com/AutumnsGrove/nova/provider/openrouter"
)

// DefaultModel is the answer model she picked at the S11 gate (D117): Sepia's dated pin, through
// OpenRouter. It carries no alias (-latest / ~), so behaviour cannot move under us.
const DefaultModel = "deepseek/deepseek-v4.1-flash-1214"

// DefaultMaxTokens is the answer cap (D117): an ask answer is a short prose reply with citations.
const DefaultMaxTokens = 800

// Result is one answer call's outcome, with what it cost.
type Result struct {
	Text    string
	Model   string
	Tokens  int
	CostUSD float64
}

// Answerer turns one system + user prompt into one answer.
type Answerer interface {
	Model() string
	Answer(ctx context.Context, system, user string) (Result, error)
}

// Client is the real answerer: Nova's chat seam over OpenRouter's chat-completions endpoint.
type Client struct {
	model     string
	maxTokens int
	key       string
	inner     provider.Provider
}

var _ Answerer = (*Client)(nil)

// New builds the OpenRouter answerer. An empty model takes DefaultModel.
func New(apiKey, model string) *Client {
	return NewWithEndpoint(apiKey, model, "", DefaultMaxTokens, nil)
}

// NewWithEndpoint is New with the API root, token cap and HTTP client spelled out, for a proxy and for
// tests that point it at a local stand-in server.
func NewWithEndpoint(apiKey, model, baseURL string, maxTokens int, hc *http.Client) *Client {
	if strings.TrimSpace(model) == "" {
		model = DefaultModel
	}
	if maxTokens <= 0 {
		maxTokens = DefaultMaxTokens
	}
	inner := openrouter.New(openrouter.Config{
		APIKey:     apiKey,
		BaseURL:    baseURL,
		HTTPClient: hc,
		Title:      "Inky Letters",
	})
	return &Client{model: model, maxTokens: maxTokens, key: apiKey, inner: inner}
}

// Model is the model id this client sends.
func (c *Client) Model() string { return c.model }

// Answer runs one completion: a system message carrying the rules and excerpts, a user message carrying
// the question, and a hard output cap. A provider failure comes back as an error with the key scrubbed;
// no prompt text is ever included in an error.
func (c *Client) Answer(ctx context.Context, system, user string) (Result, error) {
	resp, err := chat.Complete(ctx, c.inner, chat.Request{
		Model: c.model,
		Messages: []message.Message{
			{Role: message.RoleSystem, Content: system},
			{Role: message.RoleUser, Content: user},
		},
		MaxTokens: c.maxTokens,
	})
	if err != nil {
		if ctxErr := ctx.Err(); ctxErr != nil {
			return Result{}, fmt.Errorf("answerer: %w", ctxErr)
		}
		return Result{}, fmt.Errorf("answerer: %s", scrub(err.Error(), c.key))
	}
	if resp == nil {
		return Result{}, errors.New("answerer: the provider returned no response")
	}
	text := strings.TrimSpace(resp.Message.Content)
	if text == "" {
		return Result{}, errors.New("answerer: the model returned an empty answer")
	}
	return Result{
		Text:    text,
		Model:   c.model,
		Tokens:  resp.Usage.TotalTokens,
		CostUSD: resp.Usage.CostUSD,
	}, nil
}

// scrub removes the key value from a message, so a provider that echoes it (in an error body, a header
// or a URL) still never puts it in an error, a log or a response.
func scrub(msg, key string) string {
	if key == "" {
		return msg
	}
	return strings.ReplaceAll(msg, key, "[redacted]")
}

// Fake is a deterministic in-process Answerer for tests: no network, no clock.
type Fake struct {
	// Reply is the answer text; empty replies with a simple cited sentence.
	Reply string
	// Err, when set, is what every call returns.
	Err error
	// Tokens and CostUSD are what the fake reports as usage.
	Tokens  int
	CostUSD float64
	// Calls counts the calls, and System and User keep the last prompt, for assertions.
	Calls  int
	System string
	User   string
}

var _ Answerer = (*Fake)(nil)

// Model is the fake's model id.
func (f *Fake) Model() string { return "fake/answer-test" }

// Answer returns the configured reply without leaving the process.
func (f *Fake) Answer(_ context.Context, system, user string) (Result, error) {
	f.Calls++
	f.System, f.User = system, user
	if f.Err != nil {
		return Result{}, f.Err
	}
	reply := f.Reply
	if reply == "" {
		reply = "A plain answer."
	}
	return Result{Text: reply, Model: f.Model(), Tokens: f.Tokens, CostUSD: f.CostUSD}, nil
}
