package server

import (
	"context"
	"errors"
	"net/http"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/AutumnsGrove/ink/internal/ask"
)

// askRequestMaxBytes and askDefaultTimeout are the S11 caps (D117): a question request body is at most
// 8 KiB and one answer gets 30 seconds.
const (
	askRequestMaxBytes = 8 << 10
	askDefaultTimeout  = 30 * time.Second
)

// Asker is what /api/ask needs: the ask service, or a test fake. Ask runs one question over the meaning
// index and returns the validated answer; Ready says whether the index has anything current to retrieve.
type Asker interface {
	Ask(ctx context.Context, question string) (ask.Answer, error)
	Ready(ctx context.Context) (bool, error)
}

type askRequest struct {
	Question string `json:"question"`
}

// handleAskAvailable is GET /api/ask: whether ask is configured on this server, so the Search screen
// shows the ask card only when it can actually answer (D117). It never calls a model and never echoes
// anything about the key.
func (s *Server) handleAskAvailable(w http.ResponseWriter, r *http.Request) {
	available := false
	if s.asker != nil {
		// The index check reads one row at most and calls no model; a read failure reads as unavailable
		// (the panel stays hidden, the error content never leaves the server).
		if ready, err := s.asker.Ready(r.Context()); err == nil {
			available = ready
		}
	}
	writeJSON(w, http.StatusOK, map[string]any{"available": available})
}

// handleAsk is POST /api/ask (S11, D117): retrieve the best meaning chunks for the question, answer with
// the chat model, and return the markdown plus the cited notes. Identity, Host and Origin guards apply
// like every other /api route; the question, the excerpts and the answer are never logged or echoed in
// an error. With no asker wired (no OPENROUTER_KEY) it answers 503 and the panel stays hidden.
func (s *Server) handleAsk(w http.ResponseWriter, r *http.Request) {
	var req askRequest
	if !decodeJSON(w, r, askRequestMaxBytes, &req) {
		return
	}
	question := strings.TrimSpace(req.Question)
	if question == "" {
		writeError(w, http.StatusBadRequest, "invalid", "question is required")
		return
	}
	if utf8.RuneCountInString(question) > ask.MaxQuestionChars {
		writeError(w, http.StatusRequestEntityTooLarge, "too_large", "question is too long")
		return
	}
	if s.asker == nil {
		writeError(w, http.StatusServiceUnavailable, "unavailable", "ask is not configured")
		return
	}
	timeout := s.askTimeout
	if timeout <= 0 {
		timeout = askDefaultTimeout
	}
	ctx, cancel := context.WithTimeout(r.Context(), timeout)
	defer cancel()
	out, err := s.asker.Ask(ctx, question)
	if err != nil {
		switch {
		case errors.Is(r.Context().Err(), context.Canceled):
			return
		case errors.Is(ctx.Err(), context.DeadlineExceeded):
			writeError(w, http.StatusGatewayTimeout, "timeout", "the answer took too long")
		case errors.Is(err, ask.ErrQuestion):
			writeError(w, http.StatusBadRequest, "invalid", "question is required")
		case errors.Is(err, ask.ErrNoIndex):
			writeError(w, http.StatusServiceUnavailable, "unavailable", "the meaning index is empty")
		default:
			// Log only the stage class: never the question, a passage, a note or a provider message.
			s.log.Warn("ask failed", "reason", askFailureReason(err))
			writeError(w, http.StatusBadGateway, "upstream", "the answer model failed")
		}
		return
	}
	sources := out.Sources
	if sources == nil {
		sources = []string{}
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"answer":  out.Text,
		"sources": sources,
		"model":   out.Model,
	})
}

// askFailureReason is the log-safe class of an ask error: which stage failed, never any content.
func askFailureReason(err error) string {
	switch {
	case errors.Is(err, ask.ErrIndex):
		return "index"
	case errors.Is(err, ask.ErrNote):
		return "note"
	case errors.Is(err, ask.ErrEmbed):
		return "embed"
	case errors.Is(err, ask.ErrAnswer):
		return "answer"
	case errors.Is(err, context.DeadlineExceeded):
		return "timeout"
	default:
		return "other"
	}
}
