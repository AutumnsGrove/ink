/**
 * Ask your notes (S11, D117): pure helpers for the Search screen's answer panel.
 *
 * The server validates every citation before it sends the answer: only retrieved notes' exact vault
 * paths survive as `[[path]]`, and anything else is already plain text. Here a bare citation takes its
 * note's title as the link text when we know one, so the prose reads "Saturday, 23 December" instead of
 * a path; an explicit label (`[[path|label]]`), a heading (`[[path#Heading]]`), an embed and an unknown
 * note are all left exactly as written.
 */

const CITATION = /\[\[([^[\]\n]+)\]\]/g;

/** Rewrites bare `[[path]]` citations to `[[path|Title]]` using titleFor, leaving everything else alone. */
export function decorateCitations(
  answer: string,
  titleFor: (path: string) => string | undefined,
): string {
  return answer.replace(CITATION, (whole, inner: string, offset: number, source: string) => {
    // An embed (`![[...]]`) is not a citation: leave it untouched.
    if (offset > 0 && source[offset - 1] === '!') return whole;
    if (inner.includes('|')) return whole;
    const hash = inner.indexOf('#');
    const target = (hash >= 0 ? inner.slice(0, hash) : inner).trim();
    const heading = hash >= 0 ? inner.slice(hash) : '';
    if (target === '') return whole;
    const title = titleFor(target);
    if (!title || title === target) return whole;
    return `[[${target}${heading}|${title}]]`;
  });
}
