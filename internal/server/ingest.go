package server

import (
	"errors"
	"io"
	"net/http"
	"regexp"
	"strings"

	"github.com/AutumnsGrove/ink/internal/ingest"
	"github.com/AutumnsGrove/ink/internal/sync"
)

// bearerRE is the one Authorization shape the ingest door accepts: "Bearer <token>", the scheme in any
// case, one whitespace run, no spaces inside the token.
var bearerRE = regexp.MustCompile(`(?i)^Bearer\s+(\S+)$`)

// bearerToken pulls the token out of an Authorization header, or "" when it is absent or malformed.
func bearerToken(header string) string {
	m := bearerRE.FindStringSubmatch(strings.TrimSpace(header))
	if m == nil {
		return ""
	}
	return m[1]
}

// handleIngest is POST /api/ingest (S12, D121): the write-only, per-service bearer door.
//
// The guards in serveHTTP already checked the Host and refused a mismatched Origin; identity is a
// hashed service token here instead of Tailscale-User-Login. A request without a working token gets the
// same 401 whether the token is missing, wrong or revoked, so nothing about which services exist leaks;
// the token is never logged or echoed. The write goes through the sync engine's single write path
// attributed to ingest:<service>, so it lands on the sync cursor like any other note, and a D41 re-send
// whose marked section she edited is a 409 that writes nothing.
func (s *Server) handleIngest(w http.ResponseWriter, r *http.Request) {
	token := bearerToken(r.Header.Get("Authorization"))
	service, ok, err := s.data.AuthenticateIngestToken(r.Context(), token)
	if err != nil {
		s.log.Warn("ingest: token lookup failed", "reason", "store")
		writeError(w, http.StatusInternalServerError, "internal", "internal error")
		return
	}
	if !ok {
		w.Header().Set("WWW-Authenticate", `Bearer realm="ink"`)
		writeError(w, http.StatusUnauthorized, "unauthorized", "unauthorized")
		return
	}

	body, readOK := readLimitedBody(w, r, maxJSONBody)
	if !readOK {
		return
	}
	payload, err := ingest.Decode(body)
	if err != nil {
		writeIngestError(w, err)
		return
	}
	plan, err := ingest.Apply(service, payload)
	if err != nil {
		writeIngestError(w, err)
		return
	}

	device := "ingest:" + service
	// A D41 re-send merges against the service's own last write. Versions are immutable, so reading the
	// base outside the transaction is safe; the live head is read inside it by ApplyLocalComputed.
	base := ""
	if plan.Mode == ingest.Sections {
		last, found, baseErr := s.data.IngestBase(r.Context(), plan.Path, device)
		if baseErr != nil {
			s.log.Warn("ingest: base lookup failed", "reason", "store")
			writeError(w, http.StatusInternalServerError, "internal", "internal error")
			return
		}
		if found {
			base = last
		}
	}

	composed := ""
	outcome, hash, err := s.eng.ApplyLocalComputed(r.Context(), device, plan.Path, func(head sync.LocalHead) (string, error) {
		content, composeErr := plan.Compose(head.Content, base, head.Exists)
		if composeErr != nil {
			return "", composeErr
		}
		composed = content
		return content, nil
	})
	if err != nil {
		if writeIngestError(w, err) {
			return
		}
		s.log.Warn("ingest: write failed", "service", service, "reason", "write")
		writeError(w, http.StatusInternalServerError, "internal", "internal error")
		return
	}

	s.log.Info("ingest", "service", service, "result", string(outcome))
	writeJSON(w, http.StatusOK, map[string]any{
		"path":   plan.Path,
		"hash":   hash,
		"size":   len(composed),
		"result": string(outcome),
	})
}

// readLimitedBody reads a request body up to limit bytes, answering 413 for one that is too large and
// 400 for one that cannot be read, so the caller only has to check the bool.
func readLimitedBody(w http.ResponseWriter, r *http.Request, limit int64) ([]byte, bool) {
	r.Body = http.MaxBytesReader(w, r.Body, limit)
	data, err := io.ReadAll(r.Body)
	if err != nil {
		var tooBig *http.MaxBytesError
		if errors.As(err, &tooBig) {
			writeError(w, http.StatusRequestEntityTooLarge, "too_large", "request too large")
			return nil, false
		}
		writeError(w, http.StatusBadRequest, "invalid", "malformed JSON")
		return nil, false
	}
	return data, true
}

// writeIngestError maps the door's own refusals to the contract's statuses and reason tokens. It reports
// whether err belonged to the ingest rules; anything else is the caller's store mapping.
func writeIngestError(w http.ResponseWriter, err error) bool {
	switch {
	case errors.Is(err, ingest.ErrInvalid):
		writeError(w, http.StatusBadRequest, "invalid", reasonToken(err, "invalid request"))
	case errors.Is(err, ingest.ErrForbidden):
		writeError(w, http.StatusForbidden, "forbidden", reasonToken(err, "forbidden"))
	case errors.Is(err, ingest.ErrConflict):
		writeError(w, http.StatusConflict, "conflict", reasonToken(err, "conflict"))
	case errors.Is(err, ingest.ErrTooLarge):
		writeError(w, http.StatusRequestEntityTooLarge, "too_large", "body too large")
	default:
		return false
	}
	return true
}

// reasonToken is the short, safe reason after the last ": " of an error: lowercase letters, digits,
// underscores and hyphens only. Anything else falls back, so a message can never carry a path, a token or
// note content into a response.
func reasonToken(err error, fallback string) string {
	msg := err.Error()
	if i := strings.LastIndex(msg, ": "); i >= 0 {
		msg = msg[i+2:]
	}
	msg = strings.TrimSpace(msg)
	if msg == "" || len(msg) > 64 {
		return fallback
	}
	for i := 0; i < len(msg); i++ {
		c := msg[i]
		if (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '_' || c == '-' {
			continue
		}
		return fallback
	}
	return msg
}
