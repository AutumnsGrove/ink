/**
 * Accepting a suggested link from the graph (S7, D107): the note gains `[[Target]]` as its own line at the
 * end, through an ordinary edit (one new version, undoable in history). Every word already there is kept.
 */
export function appendLink(content: string, target: string): string | null {
  const title = target.trim();
  if (title === '' || /[[\]\n\r]/.test(title)) return null;
  const trimmed = content.replace(/\s+$/, '');
  const line = `[[${title}]]`;
  return trimmed === '' ? `${line}\n` : `${trimmed}\n\n${line}\n`;
}
