package ingest

import (
	"encoding/json"
	"fmt"
	"sort"
	"strings"
)

// KV is one rendered frontmatter line: the key and its YAML scalar text.
type KV struct {
	Key   string
	Value string
}

// fmBlock is a preserved frontmatter block: its key ("" for a block of unkeyed lines) and its exact raw
// text, trailing newline included.
type fmBlock struct {
	Key string
	Raw string
}

// d41Order is EXPORT.md's fixed key order (D41), so files stay tidy and diffs stay small.
var d41Order = []string{
	"title", "aliases", "created", "updated", "tags", "source_app", "source_id", "source_url", "kind",
	"deleted", "export_version",
}

// frontmatterKeys renders a payload's frontmatter in its mode's order: EXPORT.md's fixed order then
// extras sorted for a D41 path, title then metadata keys sorted for a services/ path.
func frontmatterKeys(mode Mode, service string, p Payload) ([]KV, error) {
	md := p.Metadata
	if mode == WholeFile {
		keys := []KV{{Key: "title", Value: quoteYAML(p.Title)}}
		names := make([]string, 0, len(md))
		for k := range md {
			if k == "title" {
				continue
			}
			names = append(names, k)
		}
		sort.Strings(names)
		for _, k := range names {
			rendered, err := renderValue(md[k])
			if err != nil {
				return nil, err
			}
			keys = append(keys, KV{Key: k, Value: rendered})
		}
		return keys, checkFrontmatterSize(keys)
	}

	// D41: source_app and source_id are the item's identity; export_version is the contract version.
	app, _ := md["source_app"].(string)
	if app == "" {
		return nil, invalid("source_app")
	}
	if app != service {
		return nil, forbidden("service_mismatch")
	}
	id, _ := md["source_id"].(string)
	if strings.TrimSpace(id) == "" || len(id) > 512 {
		return nil, invalid("source_id")
	}
	if raw, ok := md["export_version"]; ok {
		n, isNumber := raw.(json.Number)
		if !isNumber || string(n) != "1" {
			return nil, invalid("export_version")
		}
	}

	vals := map[string]any{
		"title":          p.Title,
		"aliases":        []any{},
		"tags":           []any{},
		"source_app":     app,
		"source_id":      id,
		"deleted":        false,
		"export_version": json.Number("1"),
	}
	for k, v := range md {
		if k == "title" {
			continue // the top-level title field is the item's title
		}
		vals[k] = v
	}
	keys := make([]KV, 0, len(vals))
	used := make(map[string]bool, len(vals))
	for _, k := range d41Order {
		v, ok := vals[k]
		if !ok {
			continue
		}
		rendered, err := renderValue(v)
		if err != nil {
			return nil, err
		}
		keys = append(keys, KV{Key: k, Value: rendered})
		used[k] = true
	}
	extra := make([]string, 0, len(vals))
	for k := range vals {
		if !used[k] {
			extra = append(extra, k)
		}
	}
	sort.Strings(extra)
	for _, k := range extra {
		rendered, err := renderValue(vals[k])
		if err != nil {
			return nil, err
		}
		keys = append(keys, KV{Key: k, Value: rendered})
	}
	return keys, checkFrontmatterSize(keys)
}

func checkFrontmatterSize(keys []KV) error {
	n := 0
	for _, kv := range keys {
		n += len(kv.Key) + len(kv.Value) + 4
	}
	if n > maxFrontmatterBytes {
		return invalid("frontmatter_too_large")
	}
	return nil
}

// renderValue writes one metadata value as a YAML scalar: strings double-quoted, booleans and numbers
// bare, string lists as an inline quoted list.
func renderValue(v any) (string, error) {
	switch x := v.(type) {
	case string:
		return quoteYAML(x), nil
	case bool:
		if x {
			return "true", nil
		}
		return "false", nil
	case json.Number:
		s := string(x)
		if !numberRE.MatchString(s) {
			return "", invalid("metadata_value")
		}
		return s, nil
	case []any:
		parts := make([]string, 0, len(x))
		for _, item := range x {
			s, ok := item.(string)
			if !ok {
				return "", invalid("metadata_value")
			}
			parts = append(parts, quoteYAML(s))
		}
		return "[" + strings.Join(parts, ", ") + "]", nil
	case []string:
		parts := make([]string, 0, len(x))
		for _, s := range x {
			parts = append(parts, quoteYAML(s))
		}
		return "[" + strings.Join(parts, ", ") + "]", nil
	default:
		return "", invalid("metadata_value")
	}
}

// quoteYAML double-quotes a string so it is always one safe YAML scalar: quotes, backslashes, control
// characters and the Unicode line breaks are escaped, and nothing else is touched.
func quoteYAML(s string) string {
	var b strings.Builder
	b.WriteByte('"')
	for _, r := range s {
		switch r {
		case '"':
			b.WriteString(`\"`)
		case '\\':
			b.WriteString(`\\`)
		case '\n':
			b.WriteString(`\n`)
		case '\r':
			b.WriteString(`\r`)
		case '\t':
			b.WriteString(`\t`)
		default:
			if r < 0x20 || r == 0x7f || r == 0x85 || r == 0x2028 || r == 0x2029 {
				fmt.Fprintf(&b, `\u%04x`, r)
				continue
			}
			b.WriteRune(r)
		}
	}
	b.WriteByte('"')
	return b.String()
}

// splitFrontmatter splits content into its frontmatter's inner text and its body, with the vault's own
// definition (docs/BUILD.md §3): a leading "---" line closed by a "---" or "..." line; a block that never
// closes is not frontmatter and the whole text stays the body.
func splitFrontmatter(content string) (inner, body string, ok bool) {
	if !strings.HasPrefix(content, "---\n") && !strings.HasPrefix(content, "---\r\n") {
		return "", content, false
	}
	rest := content[strings.IndexByte(content, '\n')+1:]
	for i := 0; i < len(rest); {
		nl := strings.IndexByte(rest[i:], '\n')
		end := len(rest)
		if nl >= 0 {
			end = i + nl + 1
		}
		line := strings.TrimRight(strings.TrimSuffix(rest[i:end], "\n"), "\r")
		if line == "---" || line == "..." {
			return rest[:i], rest[end:], true
		}
		if nl < 0 {
			break
		}
		i = end
	}
	return "", content, false
}

// parseBlocks reads frontmatter inner text into blocks: a line that starts with a plain key (plus any
// continuation lines that do not) is one block, kept verbatim so unknown keys survive a re-send as they
// are. Lines before any key are kept as a keyless block.
func parseBlocks(inner string) []fmBlock {
	var blocks []fmBlock
	for i := 0; i < len(inner); {
		nl := strings.IndexByte(inner[i:], '\n')
		end := len(inner)
		if nl >= 0 {
			end = i + nl + 1
		}
		raw := inner[i:end]
		line := strings.TrimRight(strings.TrimSuffix(raw, "\n"), "\r")
		key := ""
		// only a line that starts at column 0 can name a key: an indented line belongs to the value above it
		// (a multi-line scalar or block list may contain "name: value" text of its own)
		if line != "" && line[0] != ' ' && line[0] != '\t' {
			if k, _, cut := strings.Cut(line, ":"); cut {
				if k = strings.TrimSpace(k); keyRE.MatchString(k) {
					key = k
				}
			}
		}
		switch {
		case key != "":
			blocks = append(blocks, fmBlock{Key: key, Raw: raw})
		case len(blocks) > 0:
			blocks[len(blocks)-1].Raw += raw
		default:
			blocks = append(blocks, fmBlock{Key: "", Raw: raw})
		}
		if nl < 0 {
			break
		}
		i = end
	}
	return blocks
}

// mergeFrontmatter lays the payload's keys in their order first, then every old key the payload did not
// name, verbatim in its old order: unknown keys are kept as they are (EXPORT.md), and a duplicate old key
// keeps its first block only.
func mergeFrontmatter(keys []KV, old []fmBlock) []fmBlock {
	have := make(map[string]bool, len(keys))
	out := make([]fmBlock, 0, len(keys)+len(old))
	out = append(out, keysToBlocks(keys)...)
	for _, kv := range keys {
		have[kv.Key] = true
	}
	for _, b := range old {
		if b.Key != "" {
			if have[b.Key] {
				continue
			}
			have[b.Key] = true
		}
		out = append(out, b)
	}
	return out
}

func frontmatterBlock(blocks []fmBlock) string {
	var b strings.Builder
	b.WriteString("---\n")
	for _, blk := range blocks {
		b.WriteString(blk.Raw)
	}
	b.WriteString("---\n")
	return b.String()
}
