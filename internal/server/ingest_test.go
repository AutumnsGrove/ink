package server

import (
	"bytes"
	"encoding/json"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/AutumnsGrove/ink/internal/ingest"
	"github.com/AutumnsGrove/ink/internal/store"
	"github.com/AutumnsGrove/ink/internal/sync"
)

// The ingest door's boundaries (S12, D122): the token (401 / 403), the payload (400 / 413), the two write
// modes (whole-file and D41 sections, conflict 409), and the rule that a token or a note's words never
// reach a log line, an error body or another response.

// newIngestServer builds the data-backed handler and a log buffer so tests can assert on what was logged.
func newIngestServer(t *testing.T) (http.Handler, *store.Store, *bytes.Buffer) {
	t.Helper()
	pushIDs = map[string]int64{} // each test store has its own devices and mutation counters
	s, err := store.Open(t.Context(), t.TempDir())
	if err != nil {
		t.Fatalf("store.Open: %v", err)
	}
	t.Cleanup(func() { _ = s.Close() })
	var logs bytes.Buffer
	log := slog.New(slog.NewTextHandler(&logs, nil))
	h := New("r99.abc1234", log, testStatic(), testConfig(), WithData(s, sync.New(s))).Handler()
	return h, s, &logs
}

func mintToken(t *testing.T, s *store.Store, service string) string {
	t.Helper()
	token, err := s.MintIngestToken(t.Context(), service, "")
	if err != nil {
		t.Fatalf("MintIngestToken(%q): %v", service, err)
	}
	return token
}

func ingestHeaders(token string) map[string]string {
	return map[string]string{"Authorization": "Bearer " + token}
}

func postIngest(t *testing.T, h http.Handler, token string, payload any) *httptest.ResponseRecorder {
	t.Helper()
	body, err := json.Marshal(payload)
	if err != nil {
		t.Fatalf("marshal payload: %v", err)
	}
	return requestBody(t, h, http.MethodPost, "/api/ingest", body, ingestHeaders(token))
}

type ingestResponse struct {
	Path   string `json:"path"`
	Hash   string `json:"hash"`
	Size   int    `json:"size"`
	Result string `json:"result"`
}

func decodeIngestResponse(t *testing.T, rec *httptest.ResponseRecorder) ingestResponse {
	t.Helper()
	var out ingestResponse
	if err := json.Unmarshal(rec.Body.Bytes(), &out); err != nil {
		t.Fatalf("response body %q: %v", rec.Body.String(), err)
	}
	return out
}

type errorBody struct {
	Error struct {
		Code    string `json:"code"`
		Message string `json:"message"`
	} `json:"error"`
}

func decodeErrorBody(t *testing.T, rec *httptest.ResponseRecorder) errorBody {
	t.Helper()
	var out errorBody
	if err := json.Unmarshal(rec.Body.Bytes(), &out); err != nil {
		t.Fatalf("error body %q: %v", rec.Body.String(), err)
	}
	return out
}

func TestIngestHappyWholeFileLandsOnCursor(t *testing.T) {
	h, s, _ := newIngestServer(t)
	token := mintToken(t, s, ingest.Glimmer)

	rec := postIngest(t, h, token, map[string]any{
		"title": "Weekly Notes", "body": "Hello from the service.", "metadata": map[string]any{"source": "test"},
	})
	if rec.Code != http.StatusOK {
		t.Fatalf("status = %d: %s", rec.Code, rec.Body.String())
	}
	resp := decodeIngestResponse(t, rec)
	if resp.Path != "services/glimmer/weekly-notes.md" || resp.Result != "created" || resp.Hash == "" {
		t.Fatalf("response = %+v", resp)
	}
	if got := rec.Header().Get(sync.EpochHeader); got != s.Epoch() {
		t.Errorf("epoch header = %q, want %q", got, s.Epoch())
	}

	// the note is visible through the API with the composed frontmatter and the body verbatim
	note := request(t, h, http.MethodGet, "/api/notes/"+resp.Path, "example.test", authed())
	if note.Code != http.StatusOK {
		t.Fatalf("GET note = %d: %s", note.Code, note.Body.String())
	}
	var noteBody struct {
		Content string `json:"content"`
	}
	if err := json.Unmarshal(note.Body.Bytes(), &noteBody); err != nil {
		t.Fatalf("note body: %v", err)
	}
	wantContent := "---\ntitle: \"Weekly Notes\"\nsource: \"test\"\n---\nHello from the service."
	if noteBody.Content != wantContent {
		t.Errorf("stored content =\n%q\nwant\n%q", noteBody.Content, wantContent)
	}

	// it landed on the sync cursor, attributed to ingest:glimmer
	since := request(t, h, http.MethodGet, "/api/sync/since?seq=0", "example.test", authed())
	if since.Code != http.StatusOK {
		t.Fatalf("since = %d: %s", since.Code, since.Body.String())
	}
	var logResp sync.SinceResponse
	if err := json.Unmarshal(since.Body.Bytes(), &logResp); err != nil {
		t.Fatalf("since body: %v", err)
	}
	if len(logResp.Ops) != 1 || logResp.Ops[0].Path != resp.Path || logResp.Ops[0].Device != "ingest:glimmer" {
		t.Fatalf("sync log = %+v", logResp.Ops)
	}

	// a re-send of identical bytes is a no-op: unchanged, no new version, cursor does not move
	rec = postIngest(t, h, token, map[string]any{
		"title": "Weekly Notes", "body": "Hello from the service.", "metadata": map[string]any{"source": "test"},
	})
	if rec.Code != http.StatusOK || decodeIngestResponse(t, rec).Result != "unchanged" {
		t.Fatalf("identical re-send = %d %s", rec.Code, rec.Body.String())
	}
	status := request(t, h, http.MethodGet, "/api/status", "example.test", authed())
	var st struct {
		HeadSeq int64 `json:"head_seq"`
	}
	_ = json.Unmarshal(status.Body.Bytes(), &st)
	if st.HeadSeq != 1 {
		t.Errorf("head_seq after unchanged re-send = %d, want 1", st.HeadSeq)
	}

	// a changed re-send replaces the note (the service owns its whole-file path) and is attributed the same
	rec = postIngest(t, h, token, map[string]any{
		"title": "Weekly Notes", "body": "Edited by the service.", "metadata": map[string]any{"source": "test"},
	})
	if rec.Code != http.StatusOK || decodeIngestResponse(t, rec).Result != "updated" {
		t.Fatalf("changed re-send = %d %s", rec.Code, rec.Body.String())
	}
	versions := request(t, h, http.MethodGet, "/api/versions/"+resp.Path, "example.test", authed())
	if versions.Code != http.StatusOK {
		t.Fatalf("versions = %d: %s", versions.Code, versions.Body.String())
	}
	var versionBody struct {
		Versions []struct {
			Device string `json:"device"`
			Kind   string `json:"kind"`
		} `json:"versions"`
	}
	_ = json.Unmarshal(versions.Body.Bytes(), &versionBody)
	if len(versionBody.Versions) != 2 {
		t.Fatalf("versions = %+v", versionBody.Versions)
	}
	for _, v := range versionBody.Versions {
		if v.Device != "ingest:glimmer" {
			t.Errorf("version device = %q, want ingest:glimmer", v.Device)
		}
	}
}

// pushIDs is each test device's next contiguous mutation id for pushUpdate (a replayed id is answered
// from the ledger, not applied).
var pushIDs = map[string]int64{}

// pushUpdate pushes one note.update as the operator's device, the way her editor's save would arrive.
func pushUpdate(t *testing.T, h http.Handler, device, path, baseHash, content string) sync.Result {
	t.Helper()
	pushIDs[device]++
	body, _ := json.Marshal(sync.PushRequest{
		Device: sync.Device{ID: device, Name: device},
		Ops: []sync.Op{{
			MutationID: pushIDs[device], Kind: sync.KindUpdate, Path: path, BaseHash: baseHash, Content: content,
		}},
	})
	rec := requestBody(t, h, http.MethodPost, "/api/sync/push", body, writeHeaders(nil))
	if rec.Code != http.StatusOK {
		t.Fatalf("push update status = %d: %s", rec.Code, rec.Body.String())
	}
	var resp sync.PushResponse
	if err := json.Unmarshal(rec.Body.Bytes(), &resp); err != nil {
		t.Fatalf("push response: %v", err)
	}
	if len(resp.Results) != 1 || resp.Results[0].Result != sync.ResultOK {
		t.Fatalf("push update result = %+v", resp.Results)
	}
	return resp.Results[0]
}

func headHash(t *testing.T, h http.Handler, path string) string {
	t.Helper()
	rec := request(t, h, http.MethodGet, "/api/notes/"+path, "example.test", authed())
	if rec.Code != http.StatusOK {
		t.Fatalf("GET %s = %d: %s", path, rec.Code, rec.Body.String())
	}
	var body struct {
		Hash string `json:"hash"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &body); err != nil {
		t.Fatalf("note body: %v", err)
	}
	return body.Hash
}

func noteContent(t *testing.T, h http.Handler, path string) string {
	t.Helper()
	rec := request(t, h, http.MethodGet, "/api/notes/"+path, "example.test", authed())
	if rec.Code != http.StatusOK {
		t.Fatalf("GET %s = %d: %s", path, rec.Code, rec.Body.String())
	}
	var body struct {
		Content string `json:"content"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &body); err != nil {
		t.Fatalf("note body: %v", err)
	}
	return body.Content
}

func glimmerItem(path, summary string) map[string]any {
	return map[string]any{
		"path":  path,
		"title": "The Hobbit",
		"body":  "<!-- app:glimmer section=summary -->\n" + summary + "\n<!-- /app -->\n",
		"metadata": map[string]any{
			"source_app": "glimmer", "source_id": "book-1", "kind": "book", "export_version": 1,
			"tags": []string{"fiction"}, "glimmer_progress": "42",
		},
	}
}

func TestIngestHappySectionsMergeAndHerWordsSurvive(t *testing.T) {
	h, s, _ := newIngestServer(t)
	token := mintToken(t, s, ingest.Glimmer)
	path := "Literature/Glimmer/the-hobbit.md"

	rec := postIngest(t, h, token, glimmerItem(path, "A book about a hobbit."))
	if rec.Code != http.StatusOK {
		t.Fatalf("create = %d: %s", rec.Code, rec.Body.String())
	}
	created := noteContent(t, h, path)
	// the fixed key order, defaults, the app's extra key and the marked section
	for _, want := range []string{
		"title: \"The Hobbit\"", "aliases: []", "tags: [\"fiction\"]", "source_app: \"glimmer\"",
		"source_id: \"book-1\"", "kind: \"book\"", "deleted: false", "export_version: 1",
		"glimmer_progress: \"42\"", "<!-- app:glimmer section=summary -->\nA book about a hobbit.\n<!-- /app -->\n",
	} {
		if !strings.Contains(created, want) {
			t.Errorf("created note is missing %q:\n%s", want, created)
		}
	}
	// she adds her own words outside the markers and her own frontmatter key
	hers := created + "\nMy own chapter notes.\nrating: 5\n"
	pushUpdate(t, h, "her-device", path, headHash(t, h, path), hers)

	// re-send: only the marked section changes; her words and key stay
	rec = postIngest(t, h, token, glimmerItem(path, "A better summary."))
	if rec.Code != http.StatusOK || decodeIngestResponse(t, rec).Result != "updated" {
		t.Fatalf("re-send = %d %s", rec.Code, rec.Body.String())
	}
	merged := noteContent(t, h, path)
	if !strings.Contains(merged, "A better summary.") || strings.Contains(merged, "A book about a hobbit.") {
		t.Errorf("marked section was not replaced:\n%s", merged)
	}
	if !strings.Contains(merged, "\nMy own chapter notes.\n") {
		t.Errorf("her words outside the markers were lost:\n%s", merged)
	}
	if !strings.Contains(merged, "rating: 5") {
		t.Errorf("her frontmatter key was lost:\n%s", merged)
	}

	// she edits inside the marked section: the re-send is a 409 and writes nothing
	edited := strings.Replace(merged, "A better summary.", "A better summary, she wrote.", 1)
	pushUpdate(t, h, "her-device", path, headHash(t, h, path), edited)
	before := headHash(t, h, path)
	rec = postIngest(t, h, token, glimmerItem(path, "A third summary."))
	if rec.Code != http.StatusConflict {
		t.Fatalf("conflicting re-send = %d: %s", rec.Code, rec.Body.String())
	}
	if body := decodeErrorBody(t, rec); body.Error.Code != "conflict" || body.Error.Message != "section_changed" {
		t.Errorf("conflict body = %+v", body)
	}
	if after := headHash(t, h, path); after != before {
		t.Errorf("a refused re-send changed the note")
	}
	if got := noteContent(t, h, path); !strings.Contains(got, "A better summary, she wrote.") {
		t.Errorf("her edit inside the section was lost:\n%s", got)
	}
}

func TestIngestSectionsAppendToHerOwnNote(t *testing.T) {
	h, s, _ := newIngestServer(t)
	token := mintToken(t, s, ingest.Glimmer)
	path := "Literature/Glimmer/beloved.md"

	// she already wrote a note at the path this service will send to
	pushNote(t, h, "her-device", 1, path, "Her own note about a beloved book.\n")

	rec := postIngest(t, h, token, glimmerItem(path, "A summary."))
	if rec.Code != http.StatusOK || decodeIngestResponse(t, rec).Result != "updated" {
		t.Fatalf("ingest = %d %s", rec.Code, rec.Body.String())
	}
	got := noteContent(t, h, path)
	if !strings.Contains(got, "Her own note about a beloved book.\n") {
		t.Errorf("her prose was lost:\n%s", got)
	}
	if !strings.HasSuffix(got, "<!-- app:glimmer section=summary -->\nA summary.\n<!-- /app -->\n") {
		t.Errorf("section was not appended:\n%s", got)
	}
}

func TestIngestHarborSavedUsesKindSlugFolder(t *testing.T) {
	h, s, _ := newIngestServer(t)
	token := mintToken(t, s, ingest.Harbor)
	path := "Saved/" + ingest.KindSlug("product reviews") + "/widget.md"
	rec := postIngest(t, h, token, map[string]any{
		"path":  path,
		"title": "Widget",
		"body":  "<!-- app:harbor section=summary -->\nA saved thing.\n<!-- /app -->\n",
		"metadata": map[string]any{
			"source_app": "harbor", "source_id": "item-1", "export_version": 1,
		},
	})
	if rec.Code != http.StatusOK {
		t.Fatalf("harbor ingest = %d: %s", rec.Code, rec.Body.String())
	}
	if path != "Saved/product-reviews/widget.md" {
		t.Fatalf("kind slug path = %q", path)
	}
	if got := decodeIngestResponse(t, rec); got.Path != path {
		t.Errorf("response path = %q, want %q", got.Path, path)
	}
}

func TestIngestUnauthorized(t *testing.T) {
	h, s, _ := newIngestServer(t)
	token := mintToken(t, s, ingest.Glimmer)
	revoked := mintToken(t, s, ingest.Sepia)
	if err := s.RevokeIngestToken(t.Context(), ingest.Sepia); err != nil {
		t.Fatalf("revoke: %v", err)
	}
	payload, _ := json.Marshal(map[string]any{"title": "t", "body": "b"})

	tests := []struct {
		name    string
		headers map[string]string
	}{
		{"absent token", nil},
		{"bare bearer", map[string]string{"Authorization": "Bearer"}},
		{"wrong scheme", map[string]string{"Authorization": "Basic " + token}},
		{"wrong token", map[string]string{"Authorization": "Bearer " + token + "x"}},
		{"revoked token", map[string]string{"Authorization": "Bearer " + revoked}},
		{"identity header is not a token", map[string]string{"Tailscale-User-Login": testOwner}},
		{"token in wrong header", map[string]string{"X-Ingest-Token": token}},
	}
	for _, tc := range tests {
		t.Run(tc.name, func(t *testing.T) {
			rec := requestBody(t, h, http.MethodPost, "/api/ingest", payload, tc.headers)
			if rec.Code != http.StatusUnauthorized {
				t.Fatalf("status = %d, want 401 (%s)", rec.Code, rec.Body.String())
			}
			body := decodeErrorBody(t, rec)
			if body.Error.Code != "unauthorized" {
				t.Errorf("code = %q, want unauthorized", body.Error.Code)
			}
			// every refusal looks the same: no hint about which services exist
			if rec.Body.String() != `{"error":{"code":"unauthorized","message":"unauthorized"}}`+"\n" {
				t.Errorf("refusal body = %q", rec.Body.String())
			}
		})
	}
}

func TestIngestForbidden(t *testing.T) {
	h, s, _ := newIngestServer(t)
	glimmer := mintToken(t, s, ingest.Glimmer)
	harbor := mintToken(t, s, ingest.Harbor)
	bogus := mintToken(t, s, "bogus")

	tests := []struct {
		name    string
		token   string
		payload map[string]any
		message string
	}{
		{"someone else's literature folder", glimmer, glimmerItem("Literature/Harbor/x.md", "s"), "path_not_owned"},
		{"saved is harbor's", glimmer, glimmerItem("Saved/recipes/x.md", "s"), "path_not_owned"},
		{"journal is hers", glimmer, map[string]any{"path": "Journal/2026/x.md", "title": "t", "body": ""}, "path_not_owned"},
		{"_ink is never writable", glimmer, map[string]any{"path": "_ink/settings.md", "title": "t", "body": ""}, "path_not_owned"},
		{"attachments are not a note folder", glimmer, map[string]any{"path": "attachments/x.md", "title": "t", "body": ""}, "path_not_owned"},
		{"harbor cannot write glimmer's folder", harbor, harborItem("Literature/Glimmer/x.md"), "path_not_owned"},
		{"another service's name in metadata", glimmer, map[string]any{
			"path": "Literature/Glimmer/x.md", "title": "t", "body": "",
			"metadata": map[string]any{"source_app": "harbor", "source_id": "id"},
		}, "service_mismatch"},
		{"unknown service with a token", bogus, map[string]any{"title": "t", "body": ""}, "unknown_service"},
	}
	for _, tc := range tests {
		t.Run(tc.name, func(t *testing.T) {
			rec := postIngest(t, h, tc.token, tc.payload)
			if rec.Code != http.StatusForbidden {
				t.Fatalf("status = %d, want 403 (%s)", rec.Code, rec.Body.String())
			}
			body := decodeErrorBody(t, rec)
			if body.Error.Code != "forbidden" || body.Error.Message != tc.message {
				t.Errorf("body = %+v, want forbidden/%s", body, tc.message)
			}
		})
	}
}

func harborItem(path string) map[string]any {
	return map[string]any{
		"path":  path,
		"title": "Widget",
		"body":  "<!-- app:harbor section=summary -->\nA saved thing.\n<!-- /app -->\n",
		"metadata": map[string]any{
			"source_app": "harbor", "source_id": "item-1", "export_version": 1,
		},
	}
}

func TestIngestBadPayload(t *testing.T) {
	h, s, _ := newIngestServer(t)
	token := mintToken(t, s, ingest.Glimmer)

	tests := []struct {
		name    string
		body    []byte
		code    string
		message string
	}{
		{"malformed json", []byte(`{"title":`), "invalid", "malformed_json"},
		{"not an object", []byte(`[]`), "invalid", "malformed_json"},
		{"empty body", nil, "invalid", "malformed_json"},
		{"missing title", []byte(`{"body":"b"}`), "invalid", "title"},
		{"blank title", []byte(`{"title":"  ","body":"b"}`), "invalid", "title"},
		{"title too long", []byte(`{"title":"` + strings.Repeat("t", 201) + `","body":"b"}`), "invalid", "title_too_long"},
		{"missing body", []byte(`{"title":"t"}`), "invalid", "body"},
		{"dot path", []byte(`{"path":"services/glimmer/../x.md","title":"t","body":"b"}`), "invalid", "path_dot_segment"},
		{"not markdown", []byte(`{"path":"services/glimmer/x.txt","title":"t","body":"b"}`), "invalid", "path_not_markdown"},
		{"non-nfc path", []byte(`{"path":"services/glimmer/cafe\u0301.md","title":"t","body":"b"}`), "invalid", "path_not_nfc"},
		{"metadata bad key", []byte(`{"title":"t","body":"b","metadata":{"a b":"v"}}`), "invalid", "metadata_key"},
		{"metadata nested", []byte(`{"title":"t","body":"b","metadata":{"a":{"b":1}}}`), "invalid", "metadata_value"},
		{"d41 missing source_app", []byte(`{"path":"Literature/Glimmer/x.md","title":"t","body":"","metadata":{"source_id":"i"}}`), "invalid", "source_app"},
		{"d41 missing source_id", []byte(`{"path":"Literature/Glimmer/x.md","title":"t","body":"","metadata":{"source_app":"glimmer"}}`), "invalid", "source_id"},
		{"d41 export_version 2", []byte(`{"path":"Literature/Glimmer/x.md","title":"t","body":"","metadata":{"source_app":"glimmer","source_id":"i","export_version":2}}`), "invalid", "export_version"},
		{"d41 unclosed section", []byte(`{"path":"Literature/Glimmer/x.md","title":"t","body":"<!-- app:glimmer section=summary -->\nno end\n","metadata":{"source_app":"glimmer","source_id":"i"}}`), "invalid", "section_markup"},
		{"d41 duplicate section", []byte(`{"path":"Literature/Glimmer/x.md","title":"t","body":"<!-- app:glimmer section=a -->\n1\n<!-- /app -->\n<!-- app:glimmer section=a -->\n2\n<!-- /app -->\n","metadata":{"source_app":"glimmer","source_id":"i"}}`), "invalid", "duplicate_section"},
		{"d41 other app's section", []byte(`{"path":"Literature/Glimmer/x.md","title":"t","body":"<!-- app:harbor section=a -->\n1\n<!-- /app -->\n","metadata":{"source_app":"glimmer","source_id":"i"}}`), "invalid", "section_app"},
	}
	for _, tc := range tests {
		t.Run(tc.name, func(t *testing.T) {
			rec := requestBody(t, h, http.MethodPost, "/api/ingest", tc.body, ingestHeaders(token))
			if rec.Code != http.StatusBadRequest {
				t.Fatalf("status = %d, want 400 (%s)", rec.Code, rec.Body.String())
			}
			body := decodeErrorBody(t, rec)
			if body.Error.Code != tc.code || body.Error.Message != tc.message {
				t.Errorf("body = %+v, want %s / %s", body, tc.code, tc.message)
			}
		})
	}
}

func TestIngestTooLarge(t *testing.T) {
	h, s, _ := newIngestServer(t)
	token := mintToken(t, s, ingest.Glimmer)

	// a body over the 1 MiB note cap, still inside the 4 MiB JSON limit
	big, _ := json.Marshal(map[string]any{"title": "t", "body": strings.Repeat("x", ingest.MaxBodyBytes+1)})
	rec := requestBody(t, h, http.MethodPost, "/api/ingest", big, ingestHeaders(token))
	if rec.Code != http.StatusRequestEntityTooLarge {
		t.Fatalf("oversize body status = %d, want 413 (%s)", rec.Code, rec.Body.String())
	}
	if body := decodeErrorBody(t, rec); body.Error.Code != "too_large" {
		t.Errorf("code = %q, want too_large", body.Error.Code)
	}
	// a request over the 4 MiB JSON cap
	huge := append([]byte(`{"title":"t","body":"`), bytes.Repeat([]byte("x"), maxJSONBody+1)...)
	rec = requestBody(t, h, http.MethodPost, "/api/ingest", append(huge, '"', '}'), ingestHeaders(token))
	if rec.Code != http.StatusRequestEntityTooLarge {
		t.Fatalf("oversize request status = %d, want 413 (%s)", rec.Code, rec.Body.String())
	}
}

func TestIngestGuardsStillHold(t *testing.T) {
	h, s, _ := newIngestServer(t)
	token := mintToken(t, s, ingest.Glimmer)
	payload, _ := json.Marshal(map[string]any{"title": "t", "body": "b"})

	// foreign Origin is refused even with a valid token
	rec := requestBody(t, h, http.MethodPost, "/api/ingest", payload, map[string]string{
		"Authorization": "Bearer " + token, "Origin": "https://evil.example",
	})
	if rec.Code != http.StatusForbidden {
		t.Errorf("foreign origin = %d, want 403", rec.Code)
	}
	// a matching Origin is fine (the guard allows it, the token authenticates)
	rec = requestBody(t, h, http.MethodPost, "/api/ingest", payload, map[string]string{
		"Authorization": "Bearer " + token, "Origin": "https://example.test",
	})
	if rec.Code != http.StatusOK {
		t.Errorf("matching origin = %d, want 200 (%s)", rec.Code, rec.Body.String())
	}
	// foreign Host is refused before the token ever matters
	rec = requestBody(t, h, http.MethodPost, "/api/ingest", payload, ingestHeaders(token))
	if rec.Code != http.StatusOK {
		t.Fatalf("setup: request helper host changed")
	}
	req := httptest.NewRequestWithContext(t.Context(), http.MethodPost, "/api/ingest", bytes.NewReader(payload))
	req.Host = "evil.example"
	req.Header.Set("Authorization", "Bearer "+token)
	foreign := httptest.NewRecorder()
	h.ServeHTTP(foreign, req)
	if foreign.Code != http.StatusMisdirectedRequest {
		t.Errorf("foreign host = %d, want 421", foreign.Code)
	}
	// only POST is allowed on the route
	rec = requestBody(t, h, http.MethodDelete, "/api/ingest", nil, ingestHeaders(token))
	if rec.Code != http.StatusMethodNotAllowed {
		t.Errorf("DELETE = %d, want 405", rec.Code)
	}
}

func TestIngestNeverLogsOrEchoesSecretsOrWords(t *testing.T) {
	h, s, logs := newIngestServer(t)
	token := mintToken(t, s, ingest.Glimmer)
	const marker = "synthetic-marker-not-for-logs-42"

	// happy request: the response names the path and result only, and the log names the service only
	rec := postIngest(t, h, token, map[string]any{"title": "Marker title", "body": marker})
	if rec.Code != http.StatusOK {
		t.Fatalf("happy ingest = %d: %s", rec.Code, rec.Body.String())
	}
	if strings.Contains(rec.Body.String(), token) || strings.Contains(rec.Body.String(), marker) {
		t.Errorf("response echoed the token or the note content: %s", rec.Body.String())
	}

	// bad token, bad payload, conflicting re-send: none of them may echo the token or the words
	rec = postIngest(t, h, token+"-wrong", map[string]any{"title": "t", "body": marker})
	if rec.Code != http.StatusUnauthorized {
		t.Fatalf("wrong token = %d", rec.Code)
	}
	if strings.Contains(rec.Body.String(), token) {
		t.Errorf("401 body echoed the token")
	}
	rec = postIngest(t, h, token, map[string]any{"title": "t", "body": marker, "path": "Journal/" + marker + ".md"})
	if rec.Code != http.StatusForbidden {
		t.Fatalf("forbidden path = %d", rec.Code)
	}
	if strings.Contains(rec.Body.String(), marker) {
		t.Errorf("403 body echoed the payload: %s", rec.Body.String())
	}

	logged := logs.String()
	if strings.Contains(logged, token) {
		t.Errorf("the token reached the log: %s", logged)
	}
	if strings.Contains(logged, marker) {
		t.Errorf("note content reached the log: %s", logged)
	}
	if !strings.Contains(logged, "glimmer") {
		t.Errorf("the log does not name the service: %s", logged)
	}
}

func TestIngestSadStoreClosed(t *testing.T) {
	h, s, _ := newIngestServer(t)
	token := mintToken(t, s, ingest.Glimmer)
	if err := s.Close(); err != nil {
		t.Fatalf("close: %v", err)
	}
	rec := postIngest(t, h, token, map[string]any{"title": "t", "body": "b"})
	if rec.Code != http.StatusInternalServerError {
		t.Fatalf("closed store = %d, want 500 (%s)", rec.Code, rec.Body.String())
	}
	if body := decodeErrorBody(t, rec); body.Error.Code != "internal" {
		t.Errorf("code = %q, want internal", body.Error.Code)
	}
}

// pi-review on #73: her edit in a marked section the service did not mention must survive an unrelated
// re-send and still conflict when the service later re-sends that section — never be overwritten.
func TestIngestSectionsEditInUnmentionedSectionThenResendConflicts(t *testing.T) {
	h, s, _ := newIngestServer(t)
	token := mintToken(t, s, ingest.Glimmer)
	path := "Literature/Glimmer/the-hobbit.md"
	both := func(summary, highlights string) map[string]any {
		item := glimmerItem(path, summary)
		item["body"] = "<!-- app:glimmer section=summary -->\n" + summary + "\n<!-- /app -->\n\n" +
			"<!-- app:glimmer section=highlights -->\n" + highlights + "\n<!-- /app -->\n"
		return item
	}

	if rec := postIngest(t, h, token, both("S1", "H1")); rec.Code != http.StatusOK {
		t.Fatalf("create = %d: %s", rec.Code, rec.Body.String())
	}
	created := noteContent(t, h, path)
	// she edits the highlights section
	edited := strings.Replace(created, "\nH1\n", "\nH1, hers\n", 1)
	if edited == created {
		t.Fatalf("test setup: her edit did not apply:\n%s", created)
	}
	pushUpdate(t, h, "her-device", path, headHash(t, h, path), edited)

	// the service re-sends only the summary: no conflict, her highlights stay
	rec := postIngest(t, h, token, glimmerItem(path, "S2"))
	if rec.Code != http.StatusOK {
		t.Fatalf("unrelated re-send = %d: %s", rec.Code, rec.Body.String())
	}
	after := noteContent(t, h, path)
	if !strings.Contains(after, "S2") || !strings.Contains(after, "H1, hers") {
		t.Fatalf("unrelated re-send lost words:\n%s", after)
	}

	// now the service re-sends highlights with new text: a 409, and her edit stays
	onlyHighlights := glimmerItem(path, "unused")
	onlyHighlights["body"] = "<!-- app:glimmer section=highlights -->\nH2\n<!-- /app -->\n"
	before := headHash(t, h, path)
	rec = postIngest(t, h, token, onlyHighlights)
	if rec.Code != http.StatusConflict {
		t.Fatalf("re-send of the edited section = %d, want 409 (%s)", rec.Code, rec.Body.String())
	}
	if body := decodeErrorBody(t, rec); body.Error.Code != "conflict" || body.Error.Message != "section_changed" {
		t.Errorf("conflict body = %+v", body)
	}
	if headHash(t, h, path) != before {
		t.Errorf("a refused re-send changed the note")
	}
	if got := noteContent(t, h, path); !strings.Contains(got, "H1, hers") {
		t.Errorf("her edit was overwritten:\n%s", got)
	}
}

// pi-review on #73: a composed note may not exceed the vault's 1 MiB note cap, even when the body itself
// is at the limit — the frontmatter composed here (or her preserved prose in a D41 merge) pushes it over.
func TestIngestNoteTooLarge(t *testing.T) {
	h, s, _ := newIngestServer(t)
	token := mintToken(t, s, ingest.Glimmer)

	// a whole-file body at the 1 MiB body cap plus the composed frontmatter is over the note cap
	rec := postIngest(t, h, token, map[string]any{"title": "Big", "body": strings.Repeat("x", ingest.MaxBodyBytes)})
	if rec.Code != http.StatusRequestEntityTooLarge {
		t.Fatalf("oversize composed note = %d, want 413 (%s)", rec.Code, rec.Body.String())
	}
	if body := decodeErrorBody(t, rec); body.Error.Code != "too_large" || body.Error.Message != "note_too_large" {
		t.Errorf("body = %+v, want too_large / note_too_large", body)
	}

	// a D41 note whose preserved prose is near the cap: appending a section pushes it over
	path := "Literature/Glimmer/big.md"
	prose := strings.Repeat("her words ", (ingest.MaxNoteBytes-100)/10)
	pushNote(t, h, "her-device", 1, path, prose)
	rec = postIngest(t, h, token, glimmerItem(path, "S"))
	if rec.Code != http.StatusRequestEntityTooLarge {
		t.Fatalf("oversize merged note = %d, want 413 (%s)", rec.Code, rec.Body.String())
	}
	// nothing was written by the refused send
	if got := noteContent(t, h, path); got != prose {
		t.Errorf("a refused oversize send changed her note (len %d, want %d)", len(got), len(prose))
	}
}
