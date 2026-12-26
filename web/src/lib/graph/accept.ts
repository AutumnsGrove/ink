/**
 * Accepting a suggested link from the graph (S7, D107): the note gains `[[Target]]` as its own line at the
 * end, through an ordinary edit (one new version, undoable in history). Every word already there is kept.
 */
import { insertTargetFor } from '../app/wiki';
import { createLinkResolver, type LinkFile } from '../markdown/resolve';

/** Characters a bare wikilink target cannot carry: they split targets into path, heading, block or alias. */
const SYNTAX = /[[\]|#^\n\r]/;

export function appendLink(content: string, target: string): string | null {
  const title = target.trim();
  if (title === '' || SYNTAX.test(title)) return null;
  const trimmed = content.replace(/\s+$/, '');
  const line = `[[${title}]]`;
  return trimmed === '' ? `${line}\n` : `${trimmed}\n\n${line}\n`;
}

/**
 * The raw target text for a wikilink from sourcePath that resolves back to targetPath, or null when no
 * usable form does (D107, pi-review on #56). The picker's rule first — the bare title when it is unique,
 * else the vault path — and the resolver decides: a form that lands on another note (a shared title, an
 * attachment of the same name, syntax characters in the title) is never written.
 */
export function linkTargetFor(
  sourcePath: string,
  targetPath: string,
  files: readonly LinkFile[],
): string | null {
  const resolver = createLinkResolver(files);
  const candidates = [insertTargetFor(targetPath, 'note', files), targetPath.replace(/\.md$/i, '')];
  for (const raw of candidates) {
    if (raw.trim() === '' || SYNTAX.test(raw)) continue;
    if (resolver.resolve(sourcePath, raw) === targetPath) return raw;
  }
  return null;
}
