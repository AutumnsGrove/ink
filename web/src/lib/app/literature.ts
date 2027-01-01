/**
 * The Literature shelf's pure rules (D29, D135): the rows GET /api/literature answers — frontmatter
 * fields and the summary's first lines — sorted newest saved first, counted and filtered by the notes'
 * own `kind` labels. No DOM, no store.
 */

export interface ShelfItem {
  path: string;
  title: string;
  kind: string;
  source_app: string;
  saved_at: string;
  /** Glimmer's reading progress, 0 to 100, when the note carries `glimmer_progress`. */
  progress?: number;
  snippet?: string;
  tags: string[];
}

/** One kind chip on the shelf: the label the notes' own kind gives and how many notes carry it. */
export interface ShelfChip {
  kind: string;
  label: string;
  count: number;
}

/** The chip label for a kind: capitalised and pluralised, never a double s. */
export function kindLabel(kind: string): string {
  const k = kind.trim();
  if (k === '') return '';
  const up = k[0].toUpperCase() + k.slice(1);
  return /s$/i.test(up) ? up : `${up}s`;
}

/** The shelf's chips: one per kind the notes carry, most numerous first, by label on a tie. */
export function shelfChips(items: ShelfItem[]): ShelfChip[] {
  const counts = new Map<string, number>();
  for (const it of items) {
    const kind = it.kind.trim();
    if (kind === '') continue;
    counts.set(kind, (counts.get(kind) ?? 0) + 1);
  }
  return [...counts.entries()]
    .map(([kind, count]) => ({ kind, label: kindLabel(kind), count }))
    .sort((a, b) => b.count - a.count || a.kind.localeCompare(b.kind));
}

/** Newest saved first; a note with no readable date sorts after the dated ones; ties go by title. */
export function sortShelf(items: ShelfItem[]): ShelfItem[] {
  return [...items].sort(
    (a, b) =>
      cmpSaved(a.saved_at, b.saved_at) ||
      a.title.localeCompare(b.title) ||
      a.path.localeCompare(b.path),
  );
}

function cmpSaved(a: string, b: string): number {
  const ta = Date.parse(a);
  const tb = Date.parse(b);
  const aBad = Number.isNaN(ta);
  const bBad = Number.isNaN(tb);
  if (aBad || bBad) return aBad && bBad ? 0 : aBad ? 1 : -1;
  return tb - ta;
}

/** The list narrowed to one kind; an empty kind is the whole shelf. */
export function filterShelf(items: ShelfItem[], kind: string): ShelfItem[] {
  if (kind === '') return items;
  return items.filter((it) => it.kind.trim() === kind);
}

/** A saved date as the shelf row shows it (`12 Mar 2025`), read in UTC like the apps' own clocks. */
export function savedDate(saved_at: string): string {
  const t = Date.parse(saved_at);
  if (Number.isNaN(t)) return '';
  return new Intl.DateTimeFormat('en-GB', {
    day: 'numeric',
    month: 'short',
    year: 'numeric',
    timeZone: 'UTC',
  }).format(t);
}

/** The quiet line under a shelf title: the app and the saved date, either left out when it is missing
 *  (`Harbor · saved 12 Mar 2025`). */
export function shelfMeta(item: { source_app: string; saved_at: string }): string {
  const app = item.source_app.trim();
  const label = app === '' ? '' : app[0].toUpperCase() + app.slice(1);
  const date = savedDate(item.saved_at);
  return [label, date === '' ? '' : `saved ${date}`].filter((part) => part !== '').join(' · ');
}
