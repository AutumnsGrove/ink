package ingest

import (
	"encoding/json"
	"errors"
	"slices"
	"strings"
	"testing"

	"github.com/AutumnsGrove/ink/internal/sync"
)

func TestSlug(t *testing.T) {
	tests := []struct{ title, want string }{
		{"Sourdough pancakes", "sourdough-pancakes"},
		{"  Hello, World!! ", "hello-world"},
		{"a/b", "a-b"},
		{"..", "untitled"},
		{"", "untitled"},
		{"Café au lait", "caf-au-lait"},
		{"---already---", "already"},
		{"Report 2026 Q1", "report-2026-q1"},
	}
	for _, tc := range tests {
		got := Slug(tc.title)
		if got != tc.want {
			t.Errorf("Slug(%q) = %q, want %q", tc.title, got, tc.want)
		}
		if len(got) > MaxSlugChars {
			t.Errorf("Slug(%q) is %d chars, over the cap", tc.title, len(got))
		}
		if strings.HasSuffix(got, "-") || strings.HasPrefix(got, "-") {
			t.Errorf("Slug(%q) = %q has a dangling dash", tc.title, got)
		}
	}
	// the cap never leaves a dangling dash
	long := Slug(strings.Repeat("x", 79) + " y")
	if len(long) > MaxSlugChars || strings.HasSuffix(long, "-") {
		t.Errorf("Slug over the cap = %q", long)
	}
}

func TestKindSlug(t *testing.T) {
	tests := []struct{ kind, want string }{
		{"product reviews", "product-reviews"},
		{"a/b", "a-b"},
		{"..", "other"},
		{"Recipe", "recipe"},
		{strings.Repeat("k", 60), strings.Repeat("k", 40)},
	}
	for _, tc := range tests {
		if got := KindSlug(tc.kind); got != tc.want {
			t.Errorf("KindSlug(%q) = %q, want %q", tc.kind, got, tc.want)
		}
	}
}

func TestKnownServicesAndFolders(t *testing.T) {
	if got := Services(); !slices.Equal(got, []string{"glimmer", "harbor", "outpost", "pixelsort-go", "sepia"}) {
		t.Errorf("Services() = %v", got)
	}
	for _, s := range Services() {
		if !KnownService(s) {
			t.Errorf("KnownService(%q) = false", s)
		}
	}
	if KnownService("bogus") || KnownService("") || KnownService("Glimmer") {
		t.Errorf("unknown services were accepted")
	}
	if got := OwnedFolders(Glimmer); !slices.Equal(got, []string{"services/glimmer/", "Literature/Glimmer/"}) {
		t.Errorf("Glimmer folders = %v", got)
	}
	if got := OwnedFolders(Harbor); !slices.Equal(got, []string{"services/harbor/", "Literature/Harbor/", "Saved/"}) {
		t.Errorf("Harbor folders = %v", got)
	}
	if got := OwnedFolders(Sepia); !slices.Equal(got, []string{"services/sepia/"}) {
		t.Errorf("Sepia folders = %v", got)
	}
}

func decode(t *testing.T, body string) Payload {
	t.Helper()
	p, err := Decode([]byte(body))
	if err != nil {
		t.Fatalf("Decode: %v", err)
	}
	return p
}

func TestDecodeHappy(t *testing.T) {
	p := decode(t, `{"title":"A note","body":"hello","metadata":{"tags":["a","b"],"count":2,"ok":true,"z":"text"}}`)
	if p.Title != "A note" || p.Body != "hello" || p.Path != "" {
		t.Fatalf("payload = %+v", p)
	}
	if p.Metadata["count"] != json.Number("2") {
		t.Errorf("numbers should decode as json.Number, got %T %v", p.Metadata["count"], p.Metadata["count"])
	}
	// an empty body is a valid payload
	if _, err := Decode([]byte(`{"title":"t","body":""}`)); err != nil {
		t.Errorf("empty body refused: %v", err)
	}
}

func TestDecodeBad(t *testing.T) {
	tests := []struct {
		name string
		body string
		want error
	}{
		{"malformed", `{"title":`, ErrInvalid},
		{"trailing", `{"title":"t","body":"b"} {}`, ErrInvalid},
		{"not an object", `[]`, ErrInvalid},
		{"missing title", `{"body":"b"}`, ErrInvalid},
		{"blank title", `{"title":"   ","body":"b"}`, ErrInvalid},
		{"title too long", `{"title":"` + strings.Repeat("t", 201) + `","body":"b"}`, ErrInvalid},
		{"title newline", `{"title":"a\nb","body":"b"}`, ErrInvalid},
		{"title control", `{"title":"a\u0007b","body":"b"}`, ErrInvalid},
		{"missing body", `{"title":"t"}`, ErrInvalid},
		{"body wrong type", `{"title":"t","body":3}`, ErrInvalid},
		{"body too large", `{"title":"t","body":"` + strings.Repeat("x", MaxBodyBytes+1) + `"}`, ErrTooLarge},
		{"metadata not a map", `{"title":"t","body":"b","metadata":[]}`, ErrInvalid},
		{"metadata bad key", `{"title":"t","body":"b","metadata":{"bad key":"v"}}`, ErrInvalid},
		{"metadata empty key", `{"title":"t","body":"b","metadata":{"":"v"}}`, ErrInvalid},
		{"metadata nested", `{"title":"t","body":"b","metadata":{"a":{"b":1}}}`, ErrInvalid},
		{"metadata null", `{"title":"t","body":"b","metadata":{"a":null}}`, ErrInvalid},
		{"metadata numbers in a list", `{"title":"t","body":"b","metadata":{"a":[1,2]}}`, ErrInvalid},
		{"metadata bad number", `{"title":"t","body":"b","metadata":{"a":01}}`, ErrInvalid},
		{"path wrong type", `{"title":"t","body":"b","path":7}`, ErrInvalid},
	}
	for _, tc := range tests {
		t.Run(tc.name, func(t *testing.T) {
			_, err := Decode([]byte(tc.body))
			if !errors.Is(err, tc.want) {
				t.Fatalf("Decode error = %v, want %v", err, tc.want)
			}
		})
	}
}

func TestDecodeReasonNeverEchoesTheBody(t *testing.T) {
	secret := "synthetic-secret-marker-xyz"
	_, err := Decode([]byte(`{"title":"t","body":"b","metadata":{"a":{"` + secret + `":1}}}`))
	if err == nil {
		t.Fatal("nested metadata accepted")
	}
	if strings.Contains(err.Error(), secret) {
		t.Errorf("error echoed the payload: %v", err)
	}
}

func d41Payload(path string) Payload {
	return Payload{
		Path:  path,
		Title: "The Hobbit",
		Body:  "<!-- app:glimmer section=summary -->\nA book.\n<!-- /app -->\n",
		Metadata: map[string]any{
			"source_app":     "glimmer",
			"source_id":      "book-0190",
			"kind":           "book",
			"export_version": json.Number("1"),
			"tags":           []any{"fiction", "classic"},
		},
	}
}

func TestApplyHappyWholeFile(t *testing.T) {
	plan, err := Apply(Glimmer, Payload{Title: "Weekly Notes!", Body: "body text", Metadata: map[string]any{"b": "two", "a": "one"}})
	if err != nil {
		t.Fatalf("Apply: %v", err)
	}
	if plan.Path != "services/glimmer/weekly-notes.md" || plan.Mode != WholeFile {
		t.Fatalf("plan = %+v", plan)
	}
	got := mustCompose(t, plan, "", nil, false)
	want := "---\ntitle: \"Weekly Notes!\"\na: \"one\"\nb: \"two\"\n---\nbody text"
	if got != want {
		t.Errorf("composed =\n%q\nwant\n%q", got, want)
	}
}

func TestApplyHappySections(t *testing.T) {
	plan, err := Apply(Glimmer, d41Payload("Literature/Glimmer/the-hobbit.md"))
	if err != nil {
		t.Fatalf("Apply: %v", err)
	}
	if plan.Path != "Literature/Glimmer/the-hobbit.md" || plan.Mode != Sections {
		t.Fatalf("plan = %+v", plan)
	}
	if len(plan.Sections) != 1 || plan.Sections[0].Name != "summary" || plan.Sections[0].Content != "A book.\n" {
		t.Fatalf("sections = %+v", plan.Sections)
	}
	got := mustCompose(t, plan, "", nil, false)
	want := "---\ntitle: \"The Hobbit\"\naliases: []\ntags: [\"fiction\", \"classic\"]\nsource_app: \"glimmer\"\nsource_id: \"book-0190\"\nkind: \"book\"\ndeleted: false\nexport_version: 1\n---\n<!-- app:glimmer section=summary -->\nA book.\n<!-- /app -->\n"
	if got != want {
		t.Errorf("composed =\n%s\nwant\n%s", got, want)
	}
}

func TestApplyPathsAndOwnership(t *testing.T) {
	tests := []struct {
		name    string
		service string
		payload Payload
		want    string
		wantErr error
	}{
		{"glimmer default", Glimmer, Payload{Title: "A Book", Body: ""}, "services/glimmer/a-book.md", nil},
		{"glimmer literature", Glimmer, d41Payload("Literature/Glimmer/the-hobbit.md"), "Literature/Glimmer/the-hobbit.md", nil},
		{"glimmer own services folder", Glimmer, Payload{Path: "services/glimmer/x.md", Title: "x", Body: ""}, "services/glimmer/x.md", nil},
		{"harbor saved", Harbor, harborPayload("Saved/product-reviews/widget.md"), "Saved/product-reviews/widget.md", nil},
		{"harbor literature", Harbor, harborPayload("Literature/Harbor/article.md"), "Literature/Harbor/article.md", nil},
		{"sepia services", Sepia, Payload{Path: "services/sepia/x.md", Title: "x", Body: ""}, "services/sepia/x.md", nil},
		{"glimmer in harbor's folder", Glimmer, harborPayload("Literature/Harbor/x.md"), "", ErrForbidden},
		{"harbor in glimmer's folder", Harbor, d41Payload("Literature/Glimmer/x.md"), "", ErrForbidden},
		{"saved is harbor's only", Glimmer, harborPayload("Saved/recipes/x.md"), "", ErrForbidden},
		{"sepia in literature", Sepia, harborPayload("Literature/Sepia/x.md"), "", ErrForbidden},
		{"journal is hers", Glimmer, Payload{Path: "Journal/2026/x.md", Title: "x", Body: ""}, "", ErrForbidden},
		{"_ink is never writable", Glimmer, Payload{Path: "_ink/settings.md", Title: "x", Body: ""}, "", ErrForbidden},
		{"escape attempt", Glimmer, Payload{Path: "services/glimmer/../harbor/x.md", Title: "x", Body: ""}, "", ErrInvalid},
		{"not markdown", Glimmer, Payload{Path: "services/glimmer/x.txt", Title: "x", Body: ""}, "", ErrInvalid},
		{"absolute", Glimmer, Payload{Path: "/services/glimmer/x.md", Title: "x", Body: ""}, "", ErrInvalid},
		{"empty name", Glimmer, Payload{Path: "services/glimmer/.md", Title: "x", Body: ""}, "", ErrInvalid},
		{"too long", Glimmer, Payload{Path: "services/glimmer/" + strings.Repeat("a", 512) + ".md", Title: "x", Body: ""}, "", ErrInvalid},
		{"unknown service", "bogus", Payload{Title: "x", Body: ""}, "", ErrForbidden},
	}
	for _, tc := range tests {
		t.Run(tc.name, func(t *testing.T) {
			plan, err := Apply(tc.service, tc.payload)
			if tc.wantErr != nil {
				if !errors.Is(err, tc.wantErr) {
					t.Fatalf("Apply error = %v, want %v", err, tc.wantErr)
				}
				return
			}
			if err != nil {
				t.Fatalf("Apply: %v", err)
			}
			if plan.Path != tc.want {
				t.Errorf("path = %q, want %q", plan.Path, tc.want)
			}
		})
	}
}

func harborPayload(path string) Payload {
	return Payload{
		Path:  path,
		Title: "Widget",
		Body:  "<!-- app:harbor section=summary -->\nSaved thing.\n<!-- /app -->\n",
		Metadata: map[string]any{
			"source_app":     "harbor",
			"source_id":      "item-1",
			"export_version": json.Number("1"),
		},
	}
}

func TestApplyBad(t *testing.T) {
	tests := []struct {
		name    string
		service string
		payload Payload
		wantErr error
	}{
		{"other service names itself", Harbor, d41Payload("Literature/Harbor/x.md"), ErrForbidden},
		{"source_app not a string", Glimmer, Payload{Path: "Literature/Glimmer/x.md", Title: "x", Body: "", Metadata: map[string]any{"source_app": true}}, ErrInvalid},
		{"d41 missing source_app", Glimmer, Payload{Path: "Literature/Glimmer/x.md", Title: "x", Body: "", Metadata: map[string]any{"source_id": "id"}}, ErrInvalid},
		{"d41 missing source_id", Glimmer, Payload{Path: "Literature/Glimmer/x.md", Title: "x", Body: "", Metadata: map[string]any{"source_app": "glimmer"}}, ErrInvalid},
		{"d41 blank source_id", Glimmer, Payload{Path: "Literature/Glimmer/x.md", Title: "x", Body: "", Metadata: map[string]any{"source_app": "glimmer", "source_id": "  "}}, ErrInvalid},
		{"d41 export_version 2", Glimmer, Payload{Path: "Literature/Glimmer/x.md", Title: "x", Body: "", Metadata: map[string]any{"source_app": "glimmer", "source_id": "id", "export_version": json.Number("2")}}, ErrInvalid},
		{"section of another app", Glimmer, Payload{Path: "Literature/Glimmer/x.md", Title: "x", Body: "<!-- app:harbor section=summary -->\nno\n<!-- /app -->\n", Metadata: map[string]any{"source_app": "glimmer", "source_id": "id"}}, ErrInvalid},
		{"unclosed section", Glimmer, Payload{Path: "Literature/Glimmer/x.md", Title: "x", Body: "<!-- app:glimmer section=summary -->\nno\n", Metadata: map[string]any{"source_app": "glimmer", "source_id": "id"}}, ErrInvalid},
		{"nested section", Glimmer, Payload{Path: "Literature/Glimmer/x.md", Title: "x", Body: "<!-- app:glimmer section=a -->\n<!-- app:glimmer section=b -->\n<!-- /app -->\n", Metadata: map[string]any{"source_app": "glimmer", "source_id": "id"}}, ErrInvalid},
		{"duplicate section", Glimmer, Payload{Path: "Literature/Glimmer/x.md", Title: "x", Body: "<!-- app:glimmer section=a -->\n1\n<!-- /app -->\n<!-- app:glimmer section=a -->\n2\n<!-- /app -->\n", Metadata: map[string]any{"source_app": "glimmer", "source_id": "id"}}, ErrInvalid},
		{"frontmatter too large", Glimmer, Payload{Path: "services/glimmer/x.md", Title: "x", Body: "", Metadata: map[string]any{"big": strings.Repeat("x", 8<<10), "big2": strings.Repeat("y", 8<<10)}}, ErrInvalid},
		{"metadata value not renderable", Glimmer, Payload{Path: "services/glimmer/x.md", Title: "x", Body: "", Metadata: map[string]any{"a": struct{}{}}}, ErrInvalid},
	}
	for _, tc := range tests {
		t.Run(tc.name, func(t *testing.T) {
			_, err := Apply(tc.service, tc.payload)
			if !errors.Is(err, tc.wantErr) {
				t.Fatalf("Apply error = %v, want %v", err, tc.wantErr)
			}
		})
	}
}

func mustCompose(t *testing.T, plan Plan, head string, base map[string]string, exists bool) string {
	t.Helper()
	out, err := plan.Compose(head, base, exists)
	if err != nil {
		t.Fatalf("Compose: %v", err)
	}
	return out
}

func d41Apply(t *testing.T, body string, md map[string]any) Plan {
	t.Helper()
	if md == nil {
		md = map[string]any{}
	}
	base := map[string]any{"source_app": "glimmer", "source_id": "book-0190"}
	for k, v := range md {
		base[k] = v
	}
	plan, err := Apply(Glimmer, Payload{Path: "Literature/Glimmer/the-hobbit.md", Title: "The Hobbit", Body: body, Metadata: base})
	if err != nil {
		t.Fatalf("Apply: %v", err)
	}
	return plan
}

func sectionBody(name, content string) string {
	return "<!-- app:glimmer section=" + name + " -->\n" + content + "<!-- /app -->\n"
}

func TestComposeSectionsUpdateKeepsHerWords(t *testing.T) {
	// first send: created
	first := d41Apply(t, sectionBody("summary", "A book.\n"), nil)
	created, err := first.Compose("", nil, false)
	if err != nil {
		t.Fatalf("first Compose: %v", err)
	}
	base := first.NextBase(nil)
	// she adds her own words outside the markers and changes frontmatter she owns
	hers := created + "\nMy own thoughts on chapter one.\n"
	hers = strings.Replace(hers, "deleted: false\n", "deleted: false\nrating: 5\n", 1)

	// re-send: same section name, new content
	second := d41Apply(t, sectionBody("summary", "A better summary.\n"), nil)
	got, err := second.Compose(hers, base, true)
	if err != nil {
		t.Fatalf("second Compose: %v", err)
	}
	if !strings.Contains(got, "A better summary.\n") {
		t.Errorf("marked section was not replaced:\n%s", got)
	}
	if !strings.Contains(got, "\nMy own thoughts on chapter one.\n") {
		t.Errorf("her words outside the markers were lost:\n%s", got)
	}
	if !strings.Contains(got, "rating: 5\n") {
		t.Errorf("her unknown frontmatter key was lost:\n%s", got)
	}
	if strings.Contains(got, "A book.") {
		t.Errorf("old section content survived:\n%s", got)
	}
	// the bytes are deterministic
	again, err := second.Compose(hers, base, true)
	if err != nil || again != got {
		t.Errorf("Compose is not deterministic (%v)", err)
	}
}

func TestComposeSectionsHerEditIsAConflict(t *testing.T) {
	first := d41Apply(t, sectionBody("summary", "A book.\n"), nil)
	created, _ := first.Compose("", nil, false)
	base := first.NextBase(nil)
	// she edits inside the marked region
	edited := strings.Replace(created, "A book.", "A book, said Autumn.", 1)

	second := d41Apply(t, sectionBody("summary", "A better summary.\n"), nil)
	if _, err := second.Compose(edited, base, true); !errors.Is(err, ErrConflict) {
		t.Fatalf("Compose error = %v, want ErrConflict", err)
	}
	// re-sending exactly what is already there is not a conflict
	same := d41Apply(t, sectionBody("summary", "A book, said Autumn.\n"), nil)
	if got, err := same.Compose(edited, base, true); err != nil {
		t.Errorf("idempotent re-send was refused: %v", err)
	} else if got != edited {
		t.Errorf("idempotent re-send changed the file")
	}
}

func TestComposeSectionsRemovedAndAdded(t *testing.T) {
	first := d41Apply(t, sectionBody("summary", "A book.\n")+sectionBody("highlights", "> A quote.\n"), nil)
	created, _ := first.Compose("", nil, false)
	base := first.NextBase(nil)

	// she deletes the highlights region; the service re-sends it: conflict, nothing resurrected
	deleted := strings.Replace(created, sectionBody("highlights", "> A quote.\n"), "", 1)
	if _, err := first.Compose(deleted, base, true); !errors.Is(err, ErrConflict) {
		t.Fatalf("Compose error = %v, want ErrConflict", err)
	}

	// a section the service has never written is appended
	added := d41Apply(t, sectionBody("summary", "A book.\n")+"\n"+sectionBody("notes", "A new note.\n"), nil)
	got, err := added.Compose(created, base, true)
	if err != nil {
		t.Fatalf("Compose: %v", err)
	}
	if !strings.HasSuffix(got, sectionBody("notes", "A new note.\n")) {
		t.Errorf("new section was not appended:\n%s", got)
	}
	if !strings.Contains(got, sectionBody("highlights", "> A quote.\n")) {
		t.Errorf("existing section was dropped:\n%s", got)
	}
}

func TestComposeSectionsHeadWrittenByHer(t *testing.T) {
	// head exists, has no frontmatter and no markers; base is empty (this service never wrote it)
	plan := d41Apply(t, sectionBody("summary", "A book.\n"), nil)
	got, err := plan.Compose("Her own note about the book.\n", nil, true)
	if err != nil {
		t.Fatalf("Compose: %v", err)
	}
	if !strings.Contains(got, "Her own note about the book.\n") {
		t.Errorf("her prose was lost:\n%s", got)
	}
	if !strings.Contains(got, sectionBody("summary", "A book.\n")) {
		t.Errorf("section was not appended:\n%s", got)
	}

	// she writes inside a marked region this service never wrote: a conflict, not an overwrite
	withMarked := "Her prose.\n" + sectionBody("summary", "Her words in the marker.\n")
	if _, err := plan.Compose(withMarked, nil, true); !errors.Is(err, ErrConflict) {
		t.Errorf("Compose error = %v, want ErrConflict", err)
	}
}

func TestComposeSectionsMarkupAndDeleted(t *testing.T) {
	plan := d41Apply(t, sectionBody("summary", "A book.\n"), nil)

	// unclosed marker in the head: refuse to merge rather than guess
	if _, err := plan.Compose("<!-- app:glimmer section=summary -->\nno end here\n", nil, true); !errors.Is(err, ErrConflict) {
		t.Errorf("unclosed head markup error = %v, want ErrConflict", err)
	}
	// the service wrote it before and the note is gone: never silently resurrect
	if _, err := plan.Compose("", plan.NextBase(nil), false); !errors.Is(err, ErrConflict) {
		t.Errorf("deleted-note error = %v, want ErrConflict", err)
	}
	// another app's section in the head is left alone
	other := "<!-- app:harbor section=summary -->\nHarbor's words.\n<!-- /app -->\n"
	got, err := plan.Compose(other, nil, true)
	if err != nil {
		t.Fatalf("Compose with another app's section: %v", err)
	}
	if !strings.Contains(got, "Harbor's words.") || !strings.Contains(got, sectionBody("summary", "A book.\n")) {
		t.Errorf("other app's section mishandled:\n%s", got)
	}
}

func FuzzDecode(f *testing.F) {
	for _, seed := range []string{
		`{"title":"t","body":"b"}`,
		`{"path":"Literature/Glimmer/x.md","title":"t","body":"b","metadata":{"source_app":"glimmer","source_id":"1","tags":["a"]}}`,
		`{"title":"t","body":"b","metadata":{"n":1.5,"ok":true}}`,
		`{"title":`,
		`{}`,
		`null`,
	} {
		f.Add([]byte(seed))
	}
	f.Fuzz(func(t *testing.T, data []byte) {
		p, err := Decode(data)
		if err != nil {
			return
		}
		// a decoded payload must survive Apply for every known service without panicking
		for _, svc := range Services() {
			plan, applyErr := Apply(svc, p)
			if applyErr != nil {
				continue
			}
			if _, composeErr := plan.Compose("", nil, false); composeErr != nil {
				continue
			}
		}
	})
}

func FuzzSections(f *testing.F) {
	for _, seed := range []string{
		"",
		"plain text\n",
		"<!-- app:glimmer section=summary -->\nhello\n<!-- /app -->\n",
		"<!-- app:glimmer section=summary -->\n<!-- /app -->\n",
		"<!-- app:glimmer section=summary -->\nunclosed\n",
		"<!-- /app -->\n",
		"<!-- app:glimmer section=a -->\n1\n<!-- /app -->\n<!-- app:glimmer section=a -->\n2\n<!-- /app -->\n",
		"prose\n\n<!-- app:glimmer section=notes -->\na\n<!-- /app -->\nprose two\n",
	} {
		f.Add(seed, seed)
	}
	f.Fuzz(func(t *testing.T, head, incoming string) {
		_, _ = scanSections(head)
		secs, err := parseSections(incoming, Glimmer)
		if err != nil {
			return
		}
		_, _ = mergeSections(head, nil, secs)
		base := map[string]string{}
		for _, sec := range secs {
			base[sec.Name] = sec.Content
		}
		_, _ = mergeSections(head, base, secs)
	})
}

func FuzzFrontmatter(f *testing.F) {
	for _, seed := range []string{
		"",
		"---\ntitle: \"x\"\n---\nbody\n",
		"---\ntitle: x\n",
		"--- \n---\n",
		"---\n---\n",
		"no frontmatter",
		"---\nkey: value\ncontinuation\n---\n\n---\nsecond\n",
	} {
		f.Add(seed)
	}
	f.Fuzz(func(t *testing.T, content string) {
		inner, body, ok := splitFrontmatter(content)
		if !ok {
			return
		}
		blocks := parseBlocks(inner)
		merged := mergeFrontmatter([]KV{{Key: "title", Value: quoteYAML("t")}}, blocks)
		block := frontmatterBlock(merged)
		if !strings.HasPrefix(block, "---\n") || !strings.HasSuffix(block, "---\n") {
			t.Fatalf("composed frontmatter is not delimited: %q", block)
		}
		_ = body
	})
}

// A multi-line YAML value in her frontmatter may contain lines that look like `key: value`; indented lines
// are part of the value, never a top-level key, so a re-send must keep the whole block verbatim even when
// the "key" inside it is one the payload also writes (title, tags).
func TestComposeSectionsKeepsIndentedFrontmatterLines(t *testing.T) {
	body := sectionBody("summary", "A book.\n")
	head := "---\ntitle: \"The Hobbit\"\nher_notes: |\n  Some prose\n  title: my subtitle\n  more prose\n---\n" + body
	plan := d41Apply(t, sectionBody("summary", "A new summary.\n"), nil)
	got, err := plan.Compose(head, map[string]string{"summary": "A book.\n"}, true)
	if err != nil {
		t.Fatalf("Compose: %v", err)
	}
	wantBlock := "her_notes: |\n  Some prose\n  title: my subtitle\n  more prose\n"
	if !strings.Contains(got, wantBlock) {
		t.Errorf("her multi-line frontmatter value was damaged:\n%s", got)
	}
	topLevelTitles := 0
	for _, line := range strings.Split(got, "\n") {
		if strings.HasPrefix(line, "title:") {
			topLevelTitles++
		}
	}
	if topLevelTitles != 1 {
		t.Errorf("want one top-level title key, got %d:\n%s", topLevelTitles, got)
	}
	if !strings.HasPrefix(got, "---\ntitle: \"The Hobbit\"\naliases: []\n") {
		t.Errorf("payload keys are not in the fixed order:\n%s", got)
	}
}

// The same shape with a block list (`- item` lines that contain a colon) and a keyless first line: only
// column 0 starts a block.
func TestParseBlocksOnlyStartsAtColumnZero(t *testing.T) {
	inner := "  first: indented first line\ntitle: \"T\"\ntags:\n  - a: b\n  - c\naliases: []"
	blocks := parseBlocks(inner)
	if len(blocks) != 4 {
		t.Fatalf("blocks = %+v", blocks)
	}
	if blocks[0].Key != "" || !strings.Contains(blocks[0].Raw, "first: indented") {
		t.Errorf("leading indented line block = %+v", blocks[0])
	}
	if blocks[1].Key != "title" || blocks[2].Key != "tags" || blocks[3].Key != "aliases" {
		t.Errorf("keys = %q %q %q", blocks[1].Key, blocks[2].Key, blocks[3].Key)
	}
	if !strings.Contains(blocks[2].Raw, "\n  - a: b\n  - c\n") {
		t.Errorf("indented list lines were split off the tags block: %q", blocks[2].Raw)
	}
}

// pi-review on #73: an edit she made in a marked section the service did not mention must stay out of the
// merge base, so a later re-send of that section still conflicts instead of overwriting her words.
func TestComposeSectionsHerEditInUnmentionedSectionSurvivesLaterResend(t *testing.T) {
	first := d41Apply(t, sectionBody("summary", "S.\n")+sectionBody("highlights", "H.\n"), nil)
	file1, err := first.Compose("", nil, false)
	if err != nil {
		t.Fatalf("first Compose: %v", err)
	}
	base1 := first.NextBase(nil)

	// she edits highlights
	edited := strings.Replace(file1, "\nH.\n", "\nH, hers.\n", 1)
	if edited == file1 {
		t.Fatalf("test setup: her edit did not apply:\n%s", file1)
	}

	// the service re-sends only summary: no conflict, and her highlights stay
	second := d41Apply(t, sectionBody("summary", "S2.\n"), nil)
	file2, err := second.Compose(edited, base1, true)
	if err != nil {
		t.Fatalf("unrelated re-send refused: %v", err)
	}
	if !strings.Contains(file2, "H, hers.\n") {
		t.Errorf("her edit was lost:\n%s", file2)
	}
	base2 := second.NextBase(base1)
	if base2["highlights"] != "H.\n" {
		t.Errorf("the base took her edit: %q", base2["highlights"])
	}
	if base2["summary"] != "S2.\n" {
		t.Errorf("the base did not record the sent summary: %q", base2["summary"])
	}

	// a later re-send of highlights must conflict, never overwrite her edit
	third := d41Apply(t, sectionBody("highlights", "H2.\n"), nil)
	if _, composeErr := third.Compose(file2, base2, true); !errors.Is(composeErr, ErrConflict) {
		t.Fatalf("re-send of the edited section error = %v, want ErrConflict", composeErr)
	}

	// and with no edit in between a later re-send replaces as usual
	got, err := third.Compose(file1, base1, true)
	if err != nil {
		t.Fatalf("plain re-send: %v", err)
	}
	if !strings.Contains(got, "H2.\n") || strings.Contains(got, "\nH.\n") {
		t.Errorf("plain re-send did not replace:\n%s", got)
	}
}

func TestComposeTooLarge(t *testing.T) {
	// a services/ body at the 200-character title and 1 MiB body cap plus frontmatter is over the note cap
	big := Payload{Title: "Big", Body: strings.Repeat("x", MaxBodyBytes)}
	plan, err := Apply(Sepia, big)
	if err != nil {
		t.Fatalf("Apply: %v", err)
	}
	if _, composeErr := plan.Compose("", nil, false); !errors.Is(composeErr, ErrTooLarge) {
		t.Errorf("oversize whole-file compose error = %v, want ErrTooLarge", composeErr)
	}
	// a body just under the cap fits with room for the frontmatter
	fits := Payload{Title: "Big", Body: strings.Repeat("x", MaxNoteBytes-200)}
	plan, err = Apply(Sepia, fits)
	if err != nil {
		t.Fatalf("Apply: %v", err)
	}
	if _, err := plan.Compose("", nil, false); err != nil {
		t.Errorf("fitting note refused: %v", err)
	}

	// D41: her own preserved prose plus the incoming section can push the merged note over the cap
	d41 := d41Apply(t, sectionBody("summary", "S.\n"), nil)
	head := "---\ntitle: \"The Hobbit\"\n---\n" + strings.Repeat("her ", MaxNoteBytes/4) + "\n" + sectionBody("summary", "S.\n")
	if _, err := d41.Compose(head, map[string]string{"summary": "S.\n"}, true); !errors.Is(err, ErrTooLarge) {
		t.Errorf("oversize merged compose error = %v, want ErrTooLarge", err)
	}
}

func TestNextBase(t *testing.T) {
	if base := (&Plan{Mode: WholeFile}).NextBase(map[string]string{"x": "y"}); base != nil {
		t.Errorf("whole-file NextBase = %v, want nil", base)
	}
	plan := d41Apply(t, sectionBody("summary", "S2.\n"), nil)
	base := plan.NextBase(map[string]string{"summary": "S.\n", "highlights": "H.\n"})
	if len(base) != 2 || base["summary"] != "S2.\n" || base["highlights"] != "H.\n" {
		t.Errorf("NextBase = %v", base)
	}
	// the input map is never mutated
	prev := map[string]string{"summary": "S.\n"}
	_ = plan.NextBase(prev)
	if prev["summary"] != "S.\n" || len(prev) != 1 {
		t.Errorf("NextBase mutated its input: %v", prev)
	}
}

// The composed-note cap is the vault's own note cap; if sync changes it, this fails first.
func TestMaxNoteBytesMatchesSync(t *testing.T) {
	if MaxNoteBytes != sync.MaxNoteBytes {
		t.Fatalf("ingest.MaxNoteBytes = %d, sync.MaxNoteBytes = %d", MaxNoteBytes, sync.MaxNoteBytes)
	}
}
