// @vitest-environment jsdom
import { fireEvent, render, screen, waitFor } from '@testing-library/svelte';
import { describe, expect, it, vi } from 'vitest';

import type { ShelfItem } from '../app/literature';
import { InkSession } from '../app/session.svelte';
import LiteratureScreen from './LiteratureScreen.svelte';

function sessionWith(items: ShelfItem[]): InkSession {
  const session = new InkSession();
  session.literature = items;
  return session;
}

const sixKinds: ShelfItem[] = [
  {
    path: 'Literature/Harbor/the-quiet-web.md',
    title: 'The quiet web',
    kind: 'article',
    source_app: 'harbor',
    saved_at: '2025-03-12T10:00:00Z',
    snippet: 'Small, slow sites are still being written.',
    tags: ['web', 'reading'],
  },
  {
    path: 'Literature/Harbor/stone-wall.md',
    title: 'Building a stone wall',
    kind: 'video',
    source_app: 'harbor',
    saved_at: '2025-02-03T10:00:00Z',
    tags: ['craft'],
  },
  {
    path: 'Literature/Glimmer/a-sonnet.md',
    title: "The Cartographer's Apprentice",
    kind: 'epub',
    source_app: 'glimmer',
    saved_at: '2026-12-24T02:48:39Z',
    progress: 42,
    tags: [],
  },
];

describe('LiteratureScreen', () => {
  it('happy: lists the newest saved first with chips carrying their counts', () => {
    render(LiteratureScreen, { props: { session: sessionWith(sixKinds) } });
    const rows = screen.getAllByRole('button', { name: /·|saved/ });
    // The three note rows come after the four chips; the newest saved is first.
    const titles = screen
      .getAllByRole('button')
      .map((b) => b.textContent ?? '')
      .filter((t) => t.includes('saved') || t.includes('·'));
    expect(titles[0]).toContain("The Cartographer's Apprentice");
    expect(titles[1]).toContain('The quiet web');
    expect(titles[2]).toContain('Building a stone wall');
    expect(rows.length).toBeGreaterThan(0);

    const all = screen.getByRole('button', { name: /^All/ });
    expect(all.textContent).toContain('3');
    const articles = screen.getByRole('button', { name: /^Articles/ });
    expect(articles.textContent).toContain('1');
    expect(screen.getByRole('button', { name: /^Epubs/ }).textContent).toContain('1');
    expect(screen.getByRole('button', { name: /^Videos/ }).textContent).toContain('1');
  });

  it('happy: a chip narrows the list, All brings it back, and the row shows its meta, snippet, tags and bar', () => {
    render(LiteratureScreen, { props: { session: sessionWith(sixKinds) } });
    expect(screen.getByText('The quiet web')).toBeTruthy();
    expect(screen.getByText('Harbor · saved 12 Mar 2025')).toBeTruthy();
    expect(screen.getByText('Small, slow sites are still being written.')).toBeTruthy();
    expect(screen.getByText('#web')).toBeTruthy();
    expect(screen.getByText('42%')).toBeTruthy();

    fireEvent.click(screen.getByRole('button', { name: /^Videos/ }));
    expect(screen.queryByText('The quiet web')).toBeNull();
    expect(screen.getByText('Building a stone wall')).toBeTruthy();

    fireEvent.click(screen.getByRole('button', { name: /^All/ }));
    expect(screen.getByText('The quiet web')).toBeTruthy();
  });

  it('happy: a row opens its note', async () => {
    const session = sessionWith(sixKinds);
    const opened: string[] = [];
    vi.spyOn(session, 'openNote').mockImplementation(async (path: string) => {
      opened.push(path);
    });
    render(LiteratureScreen, { props: { session } });
    fireEvent.click(screen.getByRole('button', { name: /The quiet web/ }));
    await waitFor(() => expect(opened).toEqual(['Literature/Harbor/the-quiet-web.md']));
  });

  it('bad: a pressed kind that is no longer on the shelf falls back to the whole list', async () => {
    const session = sessionWith(sixKinds);
    render(LiteratureScreen, { props: { session } });
    fireEvent.click(screen.getByRole('button', { name: /^Videos/ }));
    expect(screen.queryByText('The quiet web')).toBeNull();
    // A sync removes the last video: the chip is gone, so the list shows everything again.
    session.literature = sixKinds.filter((it) => it.kind !== 'video');
    await waitFor(() => expect(screen.getByText('The quiet web')).toBeTruthy());
    expect(screen.queryByRole('button', { name: /^Videos/ })).toBeNull();
  });

  it('sad: an empty shelf says so and shows no chips or rows', () => {
    render(LiteratureScreen, { props: { session: sessionWith([]) } });
    expect(screen.getByText('Nothing saved here yet.')).toBeTruthy();
    expect(screen.queryByRole('button')).toBeNull();
  });
});
