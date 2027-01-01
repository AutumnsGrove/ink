package literature

import (
	"strings"
	"testing"
	"unicode/utf8"
)

func TestParseReadsTheShelfFieldsFromFrontmatterAndSummary(t *testing.T) {
	content := `---
title: "The quiet web"
aliases: []
created: "2025-03-12T10:00:00Z"
updated: "2025-03-12T10:00:00Z"
tags: ["web", "reading"]
source_app: "harbor"
source_id: "0190-item"
source_url: "https://example.test/quiet"
kind: "article"
deleted: false
export_version: 1
harbor_saved_at: "2025-03-12T10:00:00Z"
---
<!-- app:harbor section=summary -->
A short argument that the small, slow sites are still being written.
<!-- /app -->

<!-- app:harbor section=notes -->
Her own note.
<!-- /app -->
`
	item := Parse("Literature/Harbor/the-quiet-web.md", content)
	if item.Path != "Literature/Harbor/the-quiet-web.md" {
		t.Errorf("path = %q", item.Path)
	}
	if item.Title != "The quiet web" {
		t.Errorf("title = %q", item.Title)
	}
	if item.Kind != "article" || item.SourceApp != "harbor" {
		t.Errorf("kind = %q, source_app = %q", item.Kind, item.SourceApp)
	}
	if item.SavedAt != "2025-03-12T10:00:00Z" {
		t.Errorf("saved_at = %q", item.SavedAt)
	}
	if item.Snippet != "A short argument that the small, slow sites are still being written." {
		t.Errorf("snippet = %q", item.Snippet)
	}
	if item.Progress != 0 {
		t.Errorf("progress = %d, want 0 for a Harbor note", item.Progress)
	}
}

func TestParseFallsBackToTheFileNameAndTheCreatedDate(t *testing.T) {
	content := `---
aliases: []
created: "2026-12-24T02:48:39Z"
tags: []
source_app: "glimmer"
source_id: "3264f5bc79e5d8f1"
kind: "epub"
deleted: false
export_version: 1
glimmer_progress: "42"
glimmer_author: "J. R. R. Tolkien"
---
<!-- app:glimmer section=highlights -->
> One. Two.
<!-- /app -->
`
	item := Parse("Literature/Glimmer/a-sonnet.md", content)
	if item.Title != "a-sonnet" {
		t.Errorf("title = %q, want the file name when the frontmatter has none", item.Title)
	}
	if item.SavedAt != "2026-12-24T02:48:39Z" {
		t.Errorf("saved_at = %q, want created when harbor_saved_at is absent", item.SavedAt)
	}
	if item.Progress != 42 {
		t.Errorf("progress = %d, want 42", item.Progress)
	}
	if item.Snippet != "" {
		t.Errorf("snippet = %q, want empty without a summary section", item.Snippet)
	}
}

func TestParseSummarySnippetEdgeCases(t *testing.T) {
	// Only the summary section is the snippet: notes and content sections are not.
	content := "---\ntitle: \"x\"\n---\n" +
		"<!-- app:harbor section=notes -->\nNot the summary.\n<!-- /app -->\n" +
		"<!-- app:harbor section=summary -->\nFirst line,\n\nsecond   line   here.\n<!-- /app -->\n" +
		"<!-- app:harbor section=content -->\nThe article.\n<!-- /app -->\n"
	if got := Parse("Literature/Harbor/x.md", content).Snippet; got != "First line, second line here." {
		t.Errorf("snippet = %q, want the summary collapsed to one line", got)
	}

	// Bytes that are not valid UTF-8 read as U+FFFD, never as an invalid snippet (FuzzParse found this:
	// a short summary holding a raw 0xff byte came straight through).
	bad := "---\ntitle: \"x\"\n---\n<!-- app:harbor section=summary -->\n\xff bad bytes \xfe\n<!-- /app -->\n"
	gotBad := Parse("Literature/Harbor/bad.md", bad).Snippet
	if !utf8.ValidString(gotBad) {
		t.Errorf("snippet with raw bytes is not valid UTF-8: %q", gotBad)
	}
	if gotBad != "\uFFFD bad bytes \uFFFD" {
		t.Errorf("snippet with raw bytes = %q, want the invalid bytes as U+FFFD", gotBad)
	}

	// A snippet over the cap with no space to cut at (a long URL, CJK text) is cut at a rune boundary.
	wide := "---\ntitle: \"x\"\n---\n<!-- app:harbor section=summary -->\n" + strings.Repeat("字", 200) + "\n<!-- /app -->\n"
	gotWide := Parse("Literature/Harbor/wide.md", wide).Snippet
	if !utf8.ValidString(gotWide) {
		t.Errorf("wide snippet is not valid UTF-8: %q", gotWide)
	}
	if n := len([]rune(gotWide)); n != SnippetMax/3 {
		t.Errorf("wide snippet runes = %d, want %d (cut at a rune boundary)", n, SnippetMax/3)
	}

	// A snippet over the cap is cut at a word boundary, never mid-word.
	long := "---\ntitle: \"x\"\n---\n<!-- app:harbor section=summary -->\n" + strings.Repeat("word ", 200) + "\n<!-- /app -->\n"
	got := Parse("Literature/Harbor/x.md", long).Snippet
	if len(got) > SnippetMax {
		t.Errorf("snippet length = %d, want at most %d", len(got), SnippetMax)
	}
	if !strings.HasSuffix(got, "word") {
		t.Errorf("snippet = %q, want a whole-word cut", got[len(got)-12:])
	}

	// No frontmatter, no markers, nothing: an empty item, never a panic.
	empty := Parse("Literature/Harbor/bare.md", "Just words.\n")
	if empty.Title != "bare" || empty.Kind != "" || empty.SourceApp != "" || empty.SavedAt != "" || empty.Snippet != "" {
		t.Errorf("bare note = %+v", empty)
	}
	if empty.Tags == nil {
		t.Error("tags = nil, want an empty list so the JSON is [] not null")
	}

	// A progress that is not a number, or outside 0..100, is clamped or dropped.
	for _, tc := range []struct {
		raw  string
		want int
	}{
		{`glimmer_progress: "lots"`, 0},
		{`glimmer_progress: "0"`, 0},
		{`glimmer_progress: "150"`, 100},
		{`glimmer_progress: "-3"`, 0},
		{`glimmer_progress: 63`, 63},
	} {
		c := "---\n" + tc.raw + "\n---\nbody\n"
		if got := Parse("Literature/Glimmer/b.md", c).Progress; got != tc.want {
			t.Errorf("%s: progress = %d, want %d", tc.raw, got, tc.want)
		}
	}
}

func TestParseDecodesQuotedScalarsTheWayIngestWritesThem(t *testing.T) {
	// ingest's quoteYAML double-quotes a title and escapes ", \, newlines, tabs and control runes.
	content := "---\ntitle: \"The \\\"Best\\\" Bread\"\nkind: \"article\"\nsource_app: \"harbor\"\n---\nBody.\n"
	item := Parse("Literature/Harbor/bread.md", content)
	if item.Title != `The "Best" Bread` {
		t.Errorf("title = %q, want the escapes decoded", item.Title)
	}
	if item.Kind != "article" || item.SourceApp != "harbor" {
		t.Errorf("kind = %q, source_app = %q", item.Kind, item.SourceApp)
	}

	// A backslash, a tab and a \uXXXX control rune in a value all come back as written.
	esc := "---\ntitle: \"a\\\\b\\tc\\u0001d\"\n---\nBody.\n"
	if got := Parse("Literature/Harbor/esc.md", esc).Title; got != "a\\b\tc\x01d" {
		t.Errorf("title = %q, want the escapes decoded", got)
	}

	// Single-quoted YAML doubles its own quote; unreadable double-quoted text is left as its inside.
	if got := Parse("Literature/Harbor/sq.md", "---\ntitle: 'It''s a note'\n---\n").Title; got != "It's a note" {
		t.Errorf("single-quoted title = %q", got)
	}
	if got := Parse("Literature/Harbor/bad.md", "---\ntitle: \"broken \\q escape\"\n---\n").Title; got != `broken \q escape` {
		t.Errorf("badly escaped title = %q, want the inside of the quotes", got)
	}
}

func TestParseHandlesMalformedFrontmatter(t *testing.T) {
	// An unclosed block is not frontmatter: the file is read as a body only.
	unclosed := "---\ntitle: \"x\"\nkind: \"article\"\nno closing fence"
	item := Parse("Literature/Harbor/unclosed.md", unclosed)
	if item.Title != "unclosed" || item.Kind != "" {
		t.Errorf("unclosed frontmatter item = %+v", item)
	}

	// An unterminated summary marker has no snippet, and the next section is not swallowed into it.
	open := "---\ntitle: \"x\"\n---\n<!-- app:harbor section=summary -->\nNo end marker.\n"
	if got := Parse("Literature/Harbor/open.md", open).Snippet; got != "" {
		t.Errorf("snippet = %q, want empty for an unterminated section", got)
	}

	// Windows line endings and a quoted title containing a colon both read cleanly.
	crlf := "---\r\ntitle: \"Notes: on keeping\"\r\nkind: \"article\"\r\n---\r\n<!-- app:harbor section=summary -->\r\nOne line.\r\n<!-- /app -->\r\n"
	item = Parse("Literature/Harbor/crlf.md", crlf)
	if item.Title != "Notes: on keeping" || item.Kind != "article" || item.Snippet != "One line." {
		t.Errorf("crlf item = %+v", item)
	}
}

func TestInShelfCoversLiteratureOnly(t *testing.T) {
	for _, p := range []string{"Literature/Harbor/a.md", "Literature/Glimmer/b.md", "Literature/c.md"} {
		if !InShelf(p) {
			t.Errorf("InShelf(%q) = false, want true", p)
		}
	}
	for _, p := range []string{"Saved/product/a.md", "Notes/literature/x.md", "literature/x.md", "literature.md"} {
		if InShelf(p) {
			t.Errorf("InShelf(%q) = true, want false", p)
		}
	}
}

func FuzzParse(f *testing.F) {
	f.Add("Literature/Harbor/x.md", "---\ntitle: \"x\"\nkind: \"article\"\n---\n<!-- app:harbor section=summary -->\nWords.\n<!-- /app -->\n")
	f.Add("Literature/Glimmer/y.md", "---\nglimmer_progress: \"42\"\n---\n")
	f.Add("Literature/Harbor/z.md", "---\n")
	f.Add("Literature/Harbor/raw.md", "---\ntitle: \"x\"\n---\n<!-- app:harbor section=summary -->\n\xff\n<!-- /app -->\n")
	f.Fuzz(func(t *testing.T, path, content string) {
		item := Parse(path, content)
		if len(item.Snippet) > SnippetMax {
			t.Errorf("snippet length %d over the cap %d", len(item.Snippet), SnippetMax)
		}
		if item.Progress < 0 || item.Progress > 100 {
			t.Errorf("progress %d out of range", item.Progress)
		}
		// The snippet is valid UTF-8 and one line: a `<!--` in the summary's own words is just text the
		// renderer escapes, not a marker (the marker must be a whole line of its own).
		if !utf8.ValidString(item.Snippet) {
			t.Errorf("snippet is not valid UTF-8: %q", item.Snippet)
		}
		if strings.ContainsAny(item.Snippet, "\n\r\t") {
			t.Errorf("snippet not clean: %q", item.Snippet)
		}
	})
}
