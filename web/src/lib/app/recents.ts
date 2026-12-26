/**
 * The Notes panel's Recents tab (D105): the notes opened most recently on this device, newest first.
 * Per device in storage, never in the vault (like the palette's pins and recents, D98), shown fifteen
 * at a time with a "Show 15 more" button.
 */

export interface NoteRecent {
  path: string;
  /** When the note was opened, unix ms. */
  at: number;
}

/** The most a device keeps; older opens drop off the tail. */
export const RECENTS_KEPT = 200;
/** How many Recents rows show before "Show 15 more". */
export const RECENTS_PAGE = 15;

/** Moves `path` to the front of the recents with a fresh time, without repeats, keeping `limit`. */
export function pushNoteRecent(
  list: readonly NoteRecent[],
  path: string,
  at: number,
  limit = RECENTS_KEPT,
): NoteRecent[] {
  const rest = list.filter((r) => r.path !== path);
  return [{ path, at }, ...rest].slice(0, limit);
}

/**
 * Recents that still name a live note on this device, newest first: tombstoned notes, the old path of a
 * rename (only opens are logged) and `_ink/` files drop out.
 */
export function liveRecents(
  list: readonly NoteRecent[],
  notes: readonly { path: string }[],
): NoteRecent[] {
  const live = new Set(notes.map((n) => n.path).filter((p) => !p.startsWith('_ink/')));
  return list.filter((r) => live.has(r.path));
}

/** The page of Recents to show for a `shown` count, and how many rows remain after it. */
export function pageRecents<T>(list: readonly T[], shown: number): { rows: T[]; more: number } {
  const rows = list.slice(0, shown);
  return { rows, more: Math.max(0, list.length - rows.length) };
}

const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/**
 * A quiet relative age for a Recents row: "just now", "5m ago", "3h ago", "yesterday", "4d ago", then
 * "Jan 4". `now` is injected so tests never read the wall clock.
 */
export function recentAge(at: number, now: number): string {
  const seconds = Math.max(0, Math.floor((now - at) / 1000));
  if (seconds < 60) return 'just now';
  const minutes = Math.floor(seconds / 60);
  if (minutes < 60) return `${minutes}m ago`;
  const hours = Math.floor(minutes / 60);
  if (hours < 24) return `${hours}h ago`;
  const days = Math.floor(hours / 24);
  if (days === 1) return 'yesterday';
  if (days < 7) return `${days}d ago`;
  const date = new Date(at);
  return `${MONTHS[date.getMonth()]} ${date.getDate()}`;
}

/** Parses the stored JSON form, dropping anything that is not a {path, at} entry. */
export function parseNoteRecents(raw: string | null): NoteRecent[] {
  if (!raw) return [];
  let parsed: unknown;
  try {
    parsed = JSON.parse(raw);
  } catch {
    return [];
  }
  if (!Array.isArray(parsed)) return [];
  const out: NoteRecent[] = [];
  for (const item of parsed) {
    if (item === null || typeof item !== 'object') continue;
    const path = (item as { path?: unknown }).path;
    const at = (item as { at?: unknown }).at;
    if (typeof path === 'string' && path !== '' && typeof at === 'number' && Number.isFinite(at)) {
      out.push({ path, at });
    }
  }
  return out.slice(0, RECENTS_KEPT);
}
