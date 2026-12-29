package ingest

import "strings"

// Slug is the canonical file-name stem for a title: lowercased, every run of characters outside a-z0-9
// collapsed to one "-", trimmed of dashes, at most 80 characters, and "untitled" when nothing is left
// (Harbor's export rule, D121).
func Slug(title string) string {
	return slugify(title, MaxSlugChars, "untitled")
}

// KindSlug is EXPORT.md's rule for the folder under Saved/ (D41): the same shape at most 40 characters,
// and "other" when nothing is left (so "product reviews" becomes "product-reviews", ".." becomes
// "other").
func KindSlug(kind string) string {
	return slugify(kind, MaxKindSlugChars, "other")
}

func slugify(in string, max int, fallback string) string {
	var b strings.Builder
	lastDash := true // a leading dash is never written
	for _, r := range strings.ToLower(in) {
		switch {
		case (r >= 'a' && r <= 'z') || (r >= '0' && r <= '9'):
			b.WriteRune(r)
			lastDash = false
		case !lastDash:
			b.WriteByte('-')
			lastDash = true
		}
	}
	out := strings.Trim(b.String(), "-")
	if len(out) > max {
		out = strings.TrimRight(out[:max], "-")
	}
	if out == "" {
		return fallback
	}
	return out
}
