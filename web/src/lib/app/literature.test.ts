import { describe, expect, it } from 'vitest';

import {
  filterShelf,
  kindLabel,
  savedDate,
  shelfChips,
  shelfMeta,
  sortShelf,
  type ShelfItem,
} from './literature';

const item = (over: Partial<ShelfItem>): ShelfItem => ({
  path: 'Literature/Harbor/x.md',
  title: 'x',
  kind: 'article',
  source_app: 'harbor',
  saved_at: '2025-01-01T00:00:00Z',
  tags: [],
  ...over,
});

describe('kindLabel', () => {
  it('happy: capitalises and pluralises the notes own kind labels', () => {
    expect(kindLabel('article')).toBe('Articles');
    expect(kindLabel('video')).toBe('Videos');
    expect(kindLabel('url')).toBe('Urls');
    expect(kindLabel('epub')).toBe('Epubs');
  });

  it('bad: an empty or unknown kind still gives a readable label', () => {
    expect(kindLabel('')).toBe('');
    expect(kindLabel('  ')).toBe('');
    expect(kindLabel('already/odd kind')).toBe('Already/odd kinds');
  });

  it('sad: a kind that already ends in s never gets a second one', () => {
    expect(kindLabel('news')).toBe('News');
    expect(kindLabel('series')).toBe('Series');
  });
});

describe('sortShelf', () => {
  it('happy: newest saved first', () => {
    const out = sortShelf([
      item({ path: 'a.md', saved_at: '2025-01-01T00:00:00Z' }),
      item({ path: 'c.md', saved_at: '2025-03-12T10:00:00Z' }),
      item({ path: 'b.md', saved_at: '2025-02-03T00:00:00Z' }),
    ]);
    expect(out.map((i) => i.path)).toEqual(['c.md', 'b.md', 'a.md']);
  });

  it('bad: a note without a readable date sorts after dated ones, by title', () => {
    const out = sortShelf([
      item({ path: 'z.md', title: 'Zebra', saved_at: 'not a date' }),
      item({ path: 'a.md', title: 'Apple', saved_at: '' }),
      item({ path: 'd.md', title: 'Dated', saved_at: '2024-06-01T00:00:00Z' }),
    ]);
    expect(out.map((i) => i.path)).toEqual(['d.md', 'a.md', 'z.md']);
  });

  it('sad: equal dates fall back to title order and the input is not mutated', () => {
    const input = [item({ path: 'b.md', title: 'Beta' }), item({ path: 'a.md', title: 'Alpha' })];
    expect(sortShelf(input).map((i) => i.path)).toEqual(['a.md', 'b.md']);
    expect(input.map((i) => i.path)).toEqual(['b.md', 'a.md']);
  });
});

describe('shelfChips', () => {
  it('happy: counts per kind, most numerous first, an unknown kind as its own chip', () => {
    const chips = shelfChips([
      item({ kind: 'article' }),
      item({ kind: 'article' }),
      item({ kind: 'video' }),
      item({ kind: 'epub' }),
      item({ kind: '' }),
    ]);
    expect(chips).toEqual([
      { kind: 'article', label: 'Articles', count: 2 },
      { kind: 'epub', label: 'Epubs', count: 1 },
      { kind: 'video', label: 'Videos', count: 1 },
    ]);
  });

  it('bad: a note with no kind is counted in nothing, not in a blank chip', () => {
    expect(shelfChips([item({ kind: '' }), item({ kind: '  ' })])).toEqual([]);
  });

  it('sad: an empty shelf has no chips', () => {
    expect(shelfChips([])).toEqual([]);
  });
});

describe('filterShelf', () => {
  it('happy: all returns everything in order; a kind narrows', () => {
    const items = [item({ path: 'a.md', kind: 'article' }), item({ path: 'b.md', kind: 'video' })];
    expect(filterShelf(items, '').map((i) => i.path)).toEqual(['a.md', 'b.md']);
    expect(filterShelf(items, 'video').map((i) => i.path)).toEqual(['b.md']);
  });

  it('sad: a kind nothing carries gives an empty list', () => {
    expect(filterShelf([item({ kind: 'article' })], 'podcast')).toEqual([]);
  });
});

describe('savedDate', () => {
  it('happy: formats a saved date as the shelf shows it', () => {
    expect(savedDate('2025-03-12T10:00:00Z')).toBe('12 Mar 2025');
    expect(savedDate('2026-12-24T02:48:39Z')).toBe('24 Dec 2026');
  });

  it('bad: an empty or unreadable date is empty, never "Invalid Date"', () => {
    expect(savedDate('')).toBe('');
    expect(savedDate('not a date')).toBe('');
  });
});

describe('shelfMeta', () => {
  it('happy: the app capitalised and the saved date', () => {
    expect(shelfMeta({ source_app: 'harbor', saved_at: '2025-03-12T10:00:00Z' })).toBe(
      'Harbor · saved 12 Mar 2025',
    );
  });

  it('bad: a missing date or app is left out, never a dangling separator', () => {
    expect(shelfMeta({ source_app: 'glimmer', saved_at: '' })).toBe('Glimmer');
    expect(shelfMeta({ source_app: '', saved_at: '2025-03-12T10:00:00Z' })).toBe(
      'saved 12 Mar 2025',
    );
    expect(shelfMeta({ source_app: '', saved_at: '' })).toBe('');
  });
});
