// Package ingest holds the rules of the S12 ingest door (D122): which services exist and which folders
// each one owns, how a payload becomes a vault path, and how a re-send merges into a note (whole-file for
// services/<service>/..., D41 marked sections for EXPORT.md folders). It is pure: no HTTP, no SQL, no
// filesystem, so every rule is table-tested and both parsers (frontmatter, marked sections) are fuzzed.
package ingest

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"regexp"
	"sort"
	"strings"
	"unicode/utf8"

	"github.com/AutumnsGrove/ink/internal/vault"
)

// The services the ingest door knows (D122). Each owns services/<service>/; an EXPORT.md app also owns
// its D41 folders. Anything else needs a decision entry before it can mint a token.
const (
	Glimmer   = "glimmer"
	Harbor    = "harbor"
	Sepia     = "sepia"
	Pixelsort = "pixelsort-go"
	Outpost   = "outpost"
)

// Limits from docs/BUILD.md §6 and D122.
const (
	MaxTitleChars = 200
	MaxBodyBytes  = 1 << 20
	// MaxNoteBytes is the vault's note-content cap (docs/BUILD.md §6, the same as sync.MaxNoteBytes): a
	// body at the limit plus the frontmatter composed here would otherwise make a note the sync layer
	// refuses, so the composed bytes are checked too.
	MaxNoteBytes = 1 << 20
	MaxPathBytes = vault.MaxPathBytes
	MaxSlugChars = 80
	// MaxKindSlugChars is EXPORT.md's kind slug cap (D41).
	MaxKindSlugChars = 40
	// maxFrontmatterBytes bounds the composed frontmatter so a metadata map cannot grow a header without
	// limit; the body has its own cap.
	maxFrontmatterBytes = 16 << 10
)

// serviceFolders is every service with its extra owned folders (services/<service>/ is always owned).
// Paths are prefixes ending in "/", so a folder boundary can never be fooled by a shared prefix.
var serviceFolders = map[string][]string{
	Glimmer:   {"Literature/Glimmer/"},
	Harbor:    {"Literature/Harbor/", "Saved/"},
	Sepia:     nil,
	Pixelsort: nil,
	Outpost:   nil,
}

// Services returns the known service names in a stable order (the CLI lists them on a bad name).
func Services() []string {
	out := []string{Glimmer, Harbor, Sepia, Pixelsort, Outpost}
	sort.Strings(out)
	return out
}

// KnownService reports whether name is one of the services the ingest door knows.
func KnownService(name string) bool {
	_, ok := serviceFolders[name]
	return ok
}

// OwnedFolders returns the folder prefixes service may write, always including services/<service>/.
func OwnedFolders(service string) []string {
	out := []string{"services/" + service + "/"}
	return append(out, serviceFolders[service]...)
}

// The four refusals the door answers, so the server can map them to 400 / 403 / 409 / 413. Reasons are
// short tokens: never a note's content, never a token.
var (
	ErrInvalid   = errors.New("ingest: invalid")
	ErrForbidden = errors.New("ingest: forbidden")
	ErrConflict  = errors.New("ingest: conflict")
	ErrTooLarge  = errors.New("ingest: too large")
)

func invalid(reason string) error   { return fmt.Errorf("%w: %s", ErrInvalid, reason) }
func forbidden(reason string) error { return fmt.Errorf("%w: %s", ErrForbidden, reason) }
func conflict(reason string) error  { return fmt.Errorf("%w: %s", ErrConflict, reason) }

// Payload is one ingest request: {path?, title, body, metadata?} (docs/BUILD.md §4). Metadata values are
// JSON values decoded with json.Number for numbers: strings, booleans, numbers and string lists.
type Payload struct {
	Path     string
	Title    string
	Body     string
	Metadata map[string]any
}

var keyRE = regexp.MustCompile(`^[A-Za-z0-9_-]+$`)

// Decode reads and shape-checks one request body. It never returns a fragment of the body in an error.
func Decode(data []byte) (Payload, error) {
	dec := json.NewDecoder(bytes.NewReader(data))
	dec.UseNumber()
	var raw struct {
		Path     *string        `json:"path"`
		Title    *string        `json:"title"`
		Body     *string        `json:"body"`
		Metadata map[string]any `json:"metadata"`
	}
	if err := dec.Decode(&raw); err != nil {
		return Payload{}, invalid("malformed_json")
	}
	var trailing any
	if err := dec.Decode(&trailing); err != io.EOF {
		return Payload{}, invalid("malformed_json")
	}
	if raw.Title == nil {
		return Payload{}, invalid("title")
	}
	title := *raw.Title
	switch {
	case strings.TrimSpace(title) == "":
		return Payload{}, invalid("title")
	case utf8.RuneCountInString(title) > MaxTitleChars:
		return Payload{}, invalid("title_too_long")
	case containsControl(title):
		return Payload{}, invalid("title_control")
	}
	if raw.Body == nil {
		return Payload{}, invalid("body")
	}
	body := *raw.Body
	if len(body) > MaxBodyBytes {
		return Payload{}, fmt.Errorf("%w: body", ErrTooLarge)
	}
	path := ""
	if raw.Path != nil {
		path = *raw.Path
	}
	if err := validateMetadata(raw.Metadata); err != nil {
		return Payload{}, err
	}
	return Payload{Path: path, Title: title, Body: body, Metadata: raw.Metadata}, nil
}

func containsControl(s string) bool {
	for i := 0; i < len(s); i++ {
		if s[i] < 0x20 || s[i] == 0x7f {
			return true
		}
	}
	return false
}

var numberRE = regexp.MustCompile(`^-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?$`)

// validateMetadata checks that metadata is a flat map of YAML-safe scalars: strings, booleans, numbers
// and lists of strings. A key is a plain identifier so nothing can be injected into the frontmatter.
func validateMetadata(md map[string]any) error {
	for k, v := range md {
		if k == "" || len(k) > 64 || !keyRE.MatchString(k) {
			return invalid("metadata_key")
		}
		if err := validateValue(v); err != nil {
			return err
		}
	}
	return nil
}

func validateValue(v any) error {
	switch x := v.(type) {
	case string:
		if len(x) > 8<<10 {
			return invalid("metadata_value")
		}
		return nil
	case bool:
		return nil
	case json.Number:
		if !numberRE.MatchString(string(x)) {
			return invalid("metadata_value")
		}
		return nil
	case []any:
		if len(x) > 200 {
			return invalid("metadata_value")
		}
		for _, item := range x {
			s, ok := item.(string)
			if !ok || len(s) > 512 {
				return invalid("metadata_value")
			}
		}
		return nil
	default:
		return invalid("metadata_value")
	}
}

// Mode is how a re-send treats the note: whole-file (the service owns services/<service>/...) or D41
// marked sections (Literature/<App>/ and Saved/<kind-slug>/).
type Mode int

const (
	// WholeFile replaces the note with the composed frontmatter and the body verbatim.
	WholeFile Mode = iota
	// Sections replaces only the marked regions the payload carries; everything else is hers.
	Sections
)

// Plan is one validated request: where it goes, how it merges, and the frontmatter keys it carries.
type Plan struct {
	Service  string
	Path     string
	Mode     Mode
	Title    string
	Keys     []KV
	Body     string
	Sections []Section
}

// Apply checks one decoded payload against a service and resolves it to a plan. It is the whole
// security boundary of the door's payload: unknown services, other services' folders and _ink/ are
// forbidden; malformed paths and shapes are invalid; an oversized body was already refused by Decode.
func Apply(service string, p Payload) (Plan, error) {
	if !KnownService(service) {
		return Plan{}, forbidden("unknown_service")
	}
	if err := checkSourceApp(service, p.Metadata); err != nil {
		return Plan{}, err
	}
	path, mode, err := resolvePath(service, p.Path, p.Title)
	if err != nil {
		return Plan{}, err
	}
	keys, err := frontmatterKeys(mode, service, p)
	if err != nil {
		return Plan{}, err
	}
	plan := Plan{Service: service, Path: path, Mode: mode, Title: p.Title, Keys: keys, Body: p.Body}
	if mode == Sections {
		sections, secErr := parseSections(p.Body, service)
		if secErr != nil {
			return Plan{}, secErr
		}
		plan.Sections = sections
	}
	return plan, nil
}

// checkSourceApp refuses metadata.source_app naming another service (403) or not being a string; absent
// is fine here and required later for D41 paths.
func checkSourceApp(service string, md map[string]any) error {
	raw, ok := md["source_app"]
	if !ok {
		return nil
	}
	app, isString := raw.(string)
	if !isString || app == "" {
		return invalid("source_app")
	}
	if app != service {
		return forbidden("service_mismatch")
	}
	return nil
}

// resolvePath turns the explicit path (or the canonical services/<service>/<slug>.md) into a validated,
// owned path and the write mode. _ink/ is never owned, so it falls out as forbidden with the rest.
func resolvePath(service, explicit, title string) (string, Mode, error) {
	if explicit == "" {
		return "services/" + service + "/" + Slug(title) + ".md", WholeFile, nil
	}
	if len(explicit) > MaxPathBytes {
		return "", WholeFile, invalid("path_too_long")
	}
	if reason := vault.PathProblem(explicit, true); reason != "" {
		return "", WholeFile, invalid("path_" + reason)
	}
	owned := false
	for _, prefix := range OwnedFolders(service) {
		if strings.HasPrefix(explicit, prefix) {
			owned = true
			break
		}
	}
	if !owned {
		return "", WholeFile, forbidden("path_not_owned")
	}
	mode := WholeFile
	if strings.HasPrefix(explicit, "Literature/") || strings.HasPrefix(explicit, "Saved/") {
		mode = Sections
	}
	return explicit, mode, nil
}

// Compose turns the plan into the note's exact bytes: head is the current live note (exists=false when
// there is none) and base is the marked sections this service last sent for the path — nil when it has
// never written the path, a (possibly empty) map when it has, which is how a note it wrote that was
// deleted is a conflict rather than a silent resurrection. A whole-file note is always replaced; a D41
// note is merged and may answer ErrConflict, in which case nothing must be written. A composed note over
// MaxNoteBytes is ErrTooLarge.
func (p Plan) Compose(head string, base map[string]string, exists bool) (string, error) {
	var out string
	if p.Mode == WholeFile {
		out = frontmatterBlock(keysToBlocks(p.Keys)) + p.Body
	} else if !exists {
		if base != nil {
			// she (or anything else) deleted a note this service had written: never silently resurrect it
			return "", conflict("deleted")
		}
		out = frontmatterBlock(keysToBlocks(p.Keys)) + composeSections("", p.Sections)
	} else {
		oldInner, headBody, ok := splitFrontmatter(head)
		var oldBlocks []fmBlock
		if ok {
			oldBlocks = parseBlocks(oldInner)
		} else {
			headBody = head
		}
		merged, err := mergeSections(headBody, base, p.Sections)
		if err != nil {
			return "", err
		}
		out = frontmatterBlock(mergeFrontmatter(p.Keys, oldBlocks)) + merged
	}
	if len(out) > MaxNoteBytes {
		return "", fmt.Errorf("%w: note_too_large", ErrTooLarge)
	}
	return out, nil
}

// NextBase is the cumulative merge base after a D41 send: every section this service has sent so far, with
// this payload's sections replacing their older content. A section the payload did not mention keeps what
// the service last sent for it, never her edited words from the merged note, so a later re-send of that
// section still sees her edit and conflicts instead of overwriting it (D122). A whole-file plan has no
// section base and returns nil.
func (p Plan) NextBase(prev map[string]string) map[string]string {
	if p.Mode != Sections {
		return nil
	}
	out := make(map[string]string, len(prev)+len(p.Sections))
	for name, content := range prev {
		out[name] = content
	}
	for _, s := range p.Sections {
		out[s.Name] = s.Content
	}
	return out
}

func keysToBlocks(keys []KV) []fmBlock {
	out := make([]fmBlock, 0, len(keys))
	for _, kv := range keys {
		out = append(out, fmBlock{Key: kv.Key, Raw: kv.Key + ": " + kv.Value + "\n"})
	}
	return out
}
