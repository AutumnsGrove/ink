package ingest

import (
	"errors"
	"regexp"
	"strings"
)

// Managed sections (docs/EXPORT.md, D41): the app owns only the regions it marks.
//
//	<!-- app:<app> section=<name> -->
//	...the app's words...
//	<!-- /app -->
//
// A re-send replaces the content of marked sections only; text outside them is hers and is never
// rewritten. If she edited a marked section since the service's last send, the re-send is a conflict and
// nothing is written.
var (
	startMarkerRE = regexp.MustCompile(`^<!-- app:([a-z0-9-]+) section=([a-z0-9-]+) -->$`)
	endMarkerRE   = regexp.MustCompile(`^<!-- /app -->$`)
)

// Section is one marked region taken from a payload: the app, the section name and the exact content
// between the marker lines (trailing newline included).
type Section struct {
	App     string
	Name    string
	Content string
}

// Markup problems scanSections can report.
var (
	errMarkupUnclosed = errors.New("unclosed section marker")
	errMarkupNested   = errors.New("nested section marker")
	errMarkupDup      = errors.New("duplicate section")
)

type sectionSpan struct {
	app, name                string
	content                  string
	contentStart, contentEnd int
}

// scanSections walks a body line by line and returns its marked regions with their byte offsets. A
// start marker inside an open section, an unclosed start marker, or two sections with the same app and
// name are errors: the markup cannot be merged safely. A stray end marker outside any section is just
// text (she may have quoted one).
func scanSections(body string) ([]sectionSpan, error) {
	var out []sectionSpan
	seen := make(map[string]bool)
	var open *sectionSpan
	for i := 0; i < len(body); {
		nl := strings.IndexByte(body[i:], '\n')
		end := len(body)
		if nl >= 0 {
			end = i + nl + 1
		}
		line := strings.TrimRight(strings.TrimSuffix(body[i:end], "\n"), "\r")
		trimmed := strings.TrimSpace(line)
		if open == nil {
			if m := startMarkerRE.FindStringSubmatch(trimmed); m != nil {
				open = &sectionSpan{app: m[1], name: m[2], contentStart: end}
			}
		} else {
			switch {
			case startMarkerRE.MatchString(trimmed):
				return nil, errMarkupNested
			case endMarkerRE.MatchString(trimmed):
				key := open.app + "\x00" + open.name
				if seen[key] {
					return nil, errMarkupDup
				}
				seen[key] = true
				open.content = body[open.contentStart:i]
				open.contentEnd = i
				out = append(out, *open)
				open = nil
			}
		}
		if nl < 0 {
			break
		}
		i = end
	}
	if open != nil {
		return nil, errMarkupUnclosed
	}
	return out, nil
}

// parseSections reads a D41 payload body: markers must be well formed, every section must be this
// service's own, and no section name may repeat.
func parseSections(body, service string) ([]Section, error) {
	spans, err := scanSections(body)
	if err != nil {
		if errors.Is(err, errMarkupDup) {
			return nil, invalid("duplicate_section")
		}
		return nil, invalid("section_markup")
	}
	out := make([]Section, 0, len(spans))
	for _, sp := range spans {
		if sp.app != service {
			return nil, invalid("section_app")
		}
		out = append(out, Section{App: sp.app, Name: sp.name, Content: sp.content})
	}
	return out, nil
}

// mergeSections merges incoming sections into head's body. base is the body of the last version this
// service wrote, which is the three-way base for "did she edit this marked region". Everything in head
// outside the replaced regions is copied through byte for byte, including other apps' sections.
func mergeSections(head, base string, incoming []Section) (string, error) {
	headSpans, err := scanSections(head)
	if err != nil {
		return "", conflict("head_section_markup")
	}
	baseSpans, err := scanSections(base)
	if err != nil {
		return "", conflict("base_section_markup")
	}
	headIdx := make(map[string]int, len(headSpans))
	for i, sp := range headSpans {
		headIdx[sp.app+"\x00"+sp.name] = i
	}
	baseByKey := make(map[string]sectionSpan, len(baseSpans))
	for _, sp := range baseSpans {
		baseByKey[sp.app+"\x00"+sp.name] = sp
	}

	replace := make(map[int]string)
	var additions []Section
	for _, in := range incoming {
		key := in.App + "\x00" + in.Name
		if idx, ok := headIdx[key]; ok {
			hs := headSpans[idx]
			bs, hasBase := baseByKey[key]
			switch {
			case hs.content == in.Content:
				// already what the service wants: nothing to change
			case hasBase && hs.content == bs.content:
				replace[idx] = in.Content
			default:
				// she edited the marked region since the last send (or wrote into one this service
				// never wrote): refuse the whole re-send rather than overwrite her words
				return "", conflict("section_changed")
			}
			continue
		}
		if _, hasBase := baseByKey[key]; hasBase {
			// the service wrote this region before and it is gone from the head: her deletion stands
			return "", conflict("section_removed")
		}
		additions = append(additions, in)
	}

	var b strings.Builder
	prev := 0
	for i, sp := range headSpans {
		b.WriteString(head[prev:sp.contentStart])
		if r, ok := replace[i]; ok {
			b.WriteString(r)
		} else {
			b.WriteString(sp.content)
		}
		prev = sp.contentEnd
	}
	b.WriteString(head[prev:])
	out := b.String()
	for _, a := range additions {
		out = appendSection(out, a)
	}
	return out, nil
}

// composeSections renders payload sections into an empty body (a note created by the first send).
func composeSections(body string, sections []Section) string {
	out := body
	for _, s := range sections {
		out = appendSection(out, s)
	}
	return out
}

// appendSection adds one marked region at the end of a body, separated by a blank line.
func appendSection(body string, s Section) string {
	content := s.Content
	if content != "" && !strings.HasSuffix(content, "\n") {
		content += "\n"
	}
	block := "<!-- app:" + s.App + " section=" + s.Name + " -->\n" + content + "<!-- /app -->\n"
	switch {
	case body == "":
		return block
	case strings.HasSuffix(body, "\n\n"):
		return body + block
	case strings.HasSuffix(body, "\n"):
		return body + "\n" + block
	default:
		return body + "\n\n" + block
	}
}
