import { describe, expect, it } from 'vitest';

import {
  liveRecents,
  pageRecents,
  parseNoteRecents,
  pushNoteRecent,
  recentAge,
  RECENTS_KEPT,
  RECENTS_PAGE,
  type NoteRecent,
} from './recents';

describe('pushNoteRecent', () => {
  it('puts a note at the front with a fresh time, newest first, never repeating a path', () => {
    const list = pushNoteRecent([], 'Notes/a.md', 100);
    expect(list).toEqual([{ path: 'Notes/a.md', at: 100 }]);
    const again = pushNoteRecent(list, 'Notes/b.md', 200);
    expect(again.map((r) => r.path)).toEqual(['Notes/b.md', 'Notes/a.md']);
    const reopen = pushNoteRecent(again, 'Notes/a.md', 300);
    expect(reopen).toEqual([
      { path: 'Notes/a.md', at: 300 },
      { path: 'Notes/b.md', at: 200 },
    ]);
  });

  it('drops the oldest beyond the device cap', () => {
    let list: NoteRecent[] = [];
    for (let i = 0; i < RECENTS_KEPT + 5; i++) list = pushNoteRecent(list, `Notes/${i}.md`, i);
    expect(list).toHaveLength(RECENTS_KEPT);
    expect(list[0].path).toBe(`Notes/${RECENTS_KEPT + 4}.md`);
    expect(list.some((r) => r.path === 'Notes/0.md')).toBe(false);
  });
});

describe('liveRecents', () => {
  it('keeps only paths that are still live notes on this device, newest first', () => {
    const list: NoteRecent[] = [
      { path: 'Notes/live.md', at: 3 },
      { path: 'Notes/gone.md', at: 2 },
      { path: '_ink/settings.md', at: 1 },
      { path: 'Journal/renamed-old.md', at: 0 },
    ];
    const notes = [
      { path: 'Notes/live.md' },
      { path: '_ink/settings.md' },
      { path: 'Notes/other.md' },
    ];
    expect(liveRecents(list, notes)).toEqual([{ path: 'Notes/live.md', at: 3 }]);
  });
});

describe('pageRecents', () => {
  it('shows fifteen at a time and hasMore while anything remains', () => {
    const list = Array.from({ length: 18 }, (_, i) => ({ path: `Notes/${i}.md`, at: i }));
    expect(RECENTS_PAGE).toBe(15);
    const first = pageRecents(list, RECENTS_PAGE);
    expect(first.rows).toHaveLength(15);
    expect(first.more).toBe(3);
    const second = pageRecents(list, RECENTS_PAGE * 2);
    expect(second.rows).toHaveLength(18);
    expect(second.more).toBe(0);
    const small = pageRecents(list.slice(0, 4), RECENTS_PAGE);
    expect(small.rows).toHaveLength(4);
    expect(small.more).toBe(0);
  });
});

describe('recentAge', () => {
  const at = Date.UTC(2026, 11, 25, 12, 0, 0);
  it('reads like a quiet relative age', () => {
    expect(recentAge(at, at + 20_000)).toBe('just now');
    expect(recentAge(at, at + 5 * 60_000)).toBe('5m ago');
    expect(recentAge(at, at + 3 * 3_600_000)).toBe('3h ago');
    expect(recentAge(at, at + 25 * 3_600_000)).toBe('yesterday');
    expect(recentAge(at, at + 4 * 86_400_000)).toBe('4d ago');
    expect(recentAge(at, at + 10 * 86_400_000)).toBe('Dec 25');
  });
  it('never reads negative when the clock moved back', () => {
    expect(recentAge(at + 60_000, at)).toBe('just now');
  });
});

describe('parseNoteRecents', () => {
  it('reads the stored JSON form and tolerates junk instead of throwing', () => {
    expect(parseNoteRecents(null)).toEqual([]);
    expect(parseNoteRecents('not json')).toEqual([]);
    expect(parseNoteRecents('{"path":"a"}')).toEqual([]);
    expect(
      parseNoteRecents('[{"path":"Notes/a.md","at":5},{"path":1},{"at":2},{"path":"","at":3}]'),
    ).toEqual([{ path: 'Notes/a.md', at: 5 }]);
  });
});
