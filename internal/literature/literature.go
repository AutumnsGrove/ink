// Package literature derives the Literature shelf's rows from the vault's own notes (D29, D135): the
// frontmatter the apps write (title, kind, source_app, the saved date, Glimmer's progress) and the first
// lines of the summary section. Pure: no store, no clock, no network. The shelf is a view over the vault
// the notes already are; nothing here is stored anywhere.
package literature

import (
	"strconv"
	"strings"

	"github.com/AutumnsGrove/ink/internal/vault"
)

// Prefix is the vault folder the shelf covers: what you read, listened to or watched (D135). Harbor's
// other saves (Saved/<kind>/) are not on the shelf.
const Prefix = "Literature/"

// SnippetMax caps the summary's first lines in one shelf row, in bytes (the caller's copy is cut at a
// word boundary, never mid-word).
const SnippetMax = 280

// Item is one note of the shelf, as GET /api/literature returns it.
type Item struct {
	Path      string   `json:"path"`
	Title     string   `json:"title"`
	Kind      string   `json:"kind"`
	SourceApp string   `json:"source_app"`
	SavedAt   string   `json:"saved_at"`
	Progress  int      `json:"progress,omitempty"`
	Snippet   string   `json:"snippet,omitempty"`
	Tags      []string `json:"tags"`
}

// InShelf reports whether a vault path belongs on the shelf.
func InShelf(path string) bool { return strings.HasPrefix(path, Prefix) }

// Parse reads the shelf's fields from one note's bytes. The title falls back to the file name and the
// saved date to the note's created time; a note without a summary section has no snippet.
func Parse(path, content string) Item {
	item := Item{Path: path, Title: vault.Title(path), Tags: []string{}}
	fm, body := splitFrontmatter(content)
	if v := fm["title"]; v != "" {
		item.Title = v
	}
	item.Kind = strings.ToLower(fm["kind"])
	item.SourceApp = strings.ToLower(fm["source_app"])
	item.SavedAt = fm["harbor_saved_at"]
	if item.SavedAt == "" {
		item.SavedAt = fm["created"]
	}
	item.Progress = progress(fm["glimmer_progress"])
	item.Snippet = summarySnippet(body)
	return item
}

// splitFrontmatter returns the leading `---` block's simple scalar keys (quotes stripped, list values
// left out) and the body after it. An unclosed block is not frontmatter: the whole file is body.
func splitFrontmatter(content string) (map[string]string, string) {
	fm := map[string]string{}
	norm := strings.ReplaceAll(content, "\r\n", "\n")
	if !strings.HasPrefix(norm, "---\n") {
		return fm, norm
	}
	lines := strings.Split(norm, "\n")
	end := -1
	for i := 1; i < len(lines); i++ {
		if strings.TrimSpace(lines[i]) == "---" {
			end = i
			break
		}
	}
	if end < 0 {
		return fm, norm
	}
	for _, line := range lines[1:end] {
		if line == "" || line[0] == ' ' || line[0] == '\t' || line[0] == '-' || line[0] == '#' {
			continue // continuation lines, list items and comments are not scalar keys
		}
		key, value, ok := strings.Cut(line, ":")
		if !ok {
			continue
		}
		key = strings.ToLower(strings.TrimSpace(key))
		value = strings.TrimSpace(value)
		if strings.HasPrefix(value, "[") || strings.HasPrefix(value, "{") {
			continue // lists and maps are not shelf fields
		}
		fm[key] = unquote(value)
	}
	return fm, strings.Join(lines[end+1:], "\n")
}

func unquote(raw string) string {
	if len(raw) >= 2 {
		if (raw[0] == '"' && raw[len(raw)-1] == '"') || (raw[0] == '\'' && raw[len(raw)-1] == '\'') {
			return raw[1 : len(raw)-1]
		}
	}
	return raw
}

// progress reads Glimmer's `glimmer_progress` (a whole number, 0 to 100): anything else is dropped and
// out-of-range values are clamped.
func progress(raw string) int {
	raw = strings.TrimSpace(raw)
	n, err := strconv.Atoi(raw)
	if err != nil || n <= 0 {
		return 0
	}
	if n > 100 {
		return 100
	}
	return n
}

// summarySnippet is the words of the first `section=summary` marked region (docs/EXPORT.md, D41),
// collapsed to one line and cut to SnippetMax bytes at a word boundary. It never contains a marker: an
// unterminated section has no snippet.
func summarySnippet(body string) string {
	lines := strings.Split(body, "\n")
	var (
		want   []string
		inside bool
	)
	for _, line := range lines {
		trimmed := strings.TrimSpace(line)
		if !inside {
			if app, section, ok := startMarker(trimmed); ok && app != "" && section == "summary" {
				inside = true
				want = nil
			}
			continue
		}
		if trimmed == "<!-- /app -->" {
			return clampSnippet(strings.Join(strings.Fields(strings.Join(want, " ")), " "))
		}
		if app, _, ok := startMarker(trimmed); ok && app != "" {
			// A new section started before the summary was closed: malformed, no snippet.
			return ""
		}
		want = append(want, line)
	}
	return ""
}

// startMarker reads `<!-- app:<app> section=<name> -->` on one trimmed line.
func startMarker(line string) (app, section string, ok bool) {
	if !strings.HasPrefix(line, "<!-- app:") || !strings.HasSuffix(line, "-->") {
		return "", "", false
	}
	inner := strings.TrimSpace(strings.TrimSuffix(strings.TrimPrefix(line, "<!--"), "-->"))
	fields := strings.Fields(inner)
	if len(fields) != 2 || !strings.HasPrefix(fields[0], "app:") || !strings.HasPrefix(fields[1], "section=") {
		return "", "", false
	}
	app = strings.TrimPrefix(fields[0], "app:")
	section = strings.TrimPrefix(fields[1], "section=")
	if app == "" || section == "" {
		return "", "", false
	}
	return app, section, true
}

func clampSnippet(s string) string {
	if len(s) <= SnippetMax {
		return s
	}
	cut := s[:SnippetMax]
	if i := strings.LastIndexByte(cut, ' '); i > 0 {
		cut = cut[:i]
	}
	return strings.TrimSpace(cut)
}
