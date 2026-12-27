// @vitest-environment jsdom
import { fireEvent, render, screen, waitFor } from '@testing-library/svelte';
import { IDBFactory } from 'fake-indexeddb';
import { describe, expect, it, vi } from 'vitest';

import { IdbReplica } from '../store/replica';
import { InkSession } from '../app/session.svelte';
import type { LinkIndexRecord, NoteRecord } from '../sync/types';
import GraphScreen from './GraphScreen.svelte';

// The canvas measures itself with ResizeObserver, which jsdom does not have (widths stay 0: the
// component falls back to its default scale).
class TestResizeObserver {
  observe(): void {}
  unobserve(): void {}
  disconnect(): void {}
}
(globalThis as { ResizeObserver?: unknown }).ResizeObserver ??= TestResizeObserver;

type Internals = { replica: IdbReplica };

async function sessionWith(
  name: string,
  notes: Partial<NoteRecord>[],
  index: LinkIndexRecord[] = [],
): Promise<InkSession> {
  const replica = await IdbReplica.open(name, new IDBFactory());
  await replica.transaction(async (tx) => {
    for (const n of notes) {
      await tx.putNote({
        path: n.path ?? 'Notes/One.md',
        hash: 'h',
        content: n.content ?? '',
        updatedAt: 1,
        deleted: false,
        hasBody: true,
        ...n,
      });
    }
    for (const rec of index) await tx.putLinkIndex(rec);
  });
  const session = new InkSession();
  (session as unknown as Internals).replica = replica;
  session.screen = 'graph';
  return session;
}

describe('GraphScreen empty states (D107)', () => {
  it('sad: an empty vault says there is nothing to draw yet and offers to write the first note', async () => {
    const session = await sessionWith('graph-empty', []);
    const capture = vi.spyOn(session, 'openCapture').mockImplementation(() => {});
    render(GraphScreen, { props: { session } });
    await waitFor(() => expect(screen.getByText('Nothing to draw yet.')).toBeTruthy());
    expect(screen.getByRole('heading', { level: 1, name: 'Graph' })).toBeTruthy();
    screen.getByRole('button', { name: 'Write the first note' }).click();
    expect(capture).toHaveBeenCalledOnce();
  });

  it('sad: one note alone is a single lit point and a sentence, as the mockup draws it', async () => {
    const session = await sessionWith('graph-one', [{ path: 'Notes/Solo.md', content: 'alone' }]);
    const open = vi.spyOn(session, 'openNote').mockResolvedValue();
    render(GraphScreen, { props: { session } });
    await waitFor(() =>
      expect(screen.getByText(/One note so far, and nothing links to it\./)).toBeTruthy(),
    );
    expect(screen.getByRole('img', { name: 'One note, no links yet' })).toBeTruthy();
    screen.getByRole('button', { name: 'Back to the note' }).click();
    await waitFor(() => expect(open).toHaveBeenCalledWith('Notes/Solo.md'));
  });

  it('sad: the local scope of a note with no links says nothing links to it yet', async () => {
    const session = await sessionWith('graph-local-solo', [
      { path: 'Notes/Solo.md', content: 'alone' },
      { path: 'Notes/Other.md', content: 'elsewhere' },
    ]);
    session.currentPath = 'Notes/Solo.md';
    render(GraphScreen, { props: { session } });
    await waitFor(() => expect(screen.getByRole('button', { name: 'Around a note' })).toBeTruthy());
    screen.getByRole('button', { name: 'Around a note' }).click();
    await waitFor(() => expect(screen.getByText(/Nothing links to this note yet/)).toBeTruthy());
    expect(screen.getByRole('heading', { level: 1, name: 'Graph around a note' })).toBeTruthy();
    screen.getByRole('button', { name: 'Whole vault' }).click();
    await waitFor(() =>
      expect(screen.getByRole('heading', { level: 1, name: 'Graph' })).toBeTruthy(),
    );
  });
});

describe('GraphScreen local scope and suggestions (D107, pi-review on #56)', () => {
  const linked: LinkIndexRecord[] = [
    { path: 'Notes/A.md', aliases: [], links: [{ dst_raw: 'B', kind: 'wikilink' }] },
    { path: 'Notes/B.md', aliases: [], links: [] },
    { path: 'Notes/C.md', aliases: [], links: [{ dst_raw: 'D', kind: 'wikilink' }] },
    { path: 'Notes/D.md', aliases: [], links: [] },
  ];
  const notes = ['A', 'B', 'C', 'D'].map((t) => ({ path: `Notes/${t}.md`, content: 'text' }));

  it('around a note anchors to the note in hand and forgets the last visit when leaving', async () => {
    const session = await sessionWith('graph-local-anchor', notes, linked);
    session.currentPath = 'Notes/A.md';
    render(GraphScreen, { props: { session } });
    await waitFor(() =>
      expect(screen.getByRole('img', { name: /^Note graph: 4 notes/ })).toBeTruthy(),
    );
    screen.getByRole('button', { name: 'Around a note' }).click();
    await waitFor(() =>
      expect(screen.getByRole('heading', { level: 1, name: 'Graph around a note' })).toBeTruthy(),
    );
    // A's one hop: A and B only.
    screen.getByRole('switch', { name: 'List view' }).click();
    await waitFor(() => expect(screen.getByRole('button', { name: 'B' })).toBeTruthy());
    expect(screen.queryByRole('button', { name: 'C' })).toBeNull();

    // Leave for the whole vault, open another note, come back: the new note is the anchor.
    screen.getByRole('button', { name: 'Whole vault' }).click();
    session.currentPath = 'Notes/C.md';
    await waitFor(() =>
      expect(screen.getByRole('heading', { level: 1, name: 'Graph' })).toBeTruthy(),
    );
    screen.getByRole('button', { name: 'Around a note' }).click();
    await waitFor(() => expect(screen.getByRole('button', { name: 'D' })).toBeTruthy());
    expect(screen.queryByRole('button', { name: 'A' })).toBeNull();
  });

  it("never shows one note's suggestions on another while its own request is in flight", async () => {
    const session = await sessionWith(
      'graph-suggestions-fresh',
      [
        { path: 'Notes/A.md', content: 'a' },
        { path: 'Notes/B.md', content: 'b' },
        { path: 'Notes/C.md', content: 'c' },
      ],
      [],
    );
    const pending = new Map<string, (list: { path: string; score: number }[]) => void>();
    (session as unknown as { api: unknown }).api = {
      related: (path: string) =>
        new Promise((resolve) => {
          pending.set(path, (related) => resolve({ related }));
        }),
    };
    render(GraphScreen, { props: { session } });
    await waitFor(() =>
      expect(screen.getByRole('img', { name: /^Note graph: 3 notes/ })).toBeTruthy(),
    );
    screen.getByRole('button', { name: 'Suggested links' }).click();
    screen.getByRole('switch', { name: 'List view' }).click();
    await waitFor(() => expect(screen.getByRole('button', { name: 'A' })).toBeTruthy());
    screen.getByRole('button', { name: 'A' }).click();
    await waitFor(() => expect(pending.has('Notes/A.md')).toBe(true));
    pending.get('Notes/A.md')!([{ path: 'Notes/C.md', score: 0.82 }]);
    await waitFor(() => expect(screen.getByRole('button', { name: /Add \[\[C\]\]/ })).toBeTruthy());

    // Selecting B must not carry A's suggestion onto B's card while B's request is still pending.
    screen.getByRole('button', { name: 'B' }).click();
    await waitFor(() => expect(pending.has('Notes/B.md')).toBe(true));
    expect(screen.queryByRole('button', { name: /Add \[\[/ })).toBeNull();
    pending.get('Notes/B.md')!([{ path: 'Notes/A.md', score: 0.71 }]);
    await waitFor(() => expect(screen.getByRole('button', { name: /Add \[\[A\]\]/ })).toBeTruthy());
  });
});

describe('GraphScreen labels (D113, pi-review on #61)', () => {
  const linked: LinkIndexRecord[] = [
    { path: 'Notes/A.md', aliases: [], links: [{ dst_raw: 'B', kind: 'wikilink' }] },
    { path: 'Notes/B.md', aliases: [], links: [] },
  ];
  const notes = ['A', 'B'].map((t) => ({ path: `Notes/${t}.md`, content: 'text' }));

  it('sad: Show labels off draws no labels, even for the selected note and its neighbours', async () => {
    const session = await sessionWith('graph-labels-off', notes, linked);
    session.currentPath = 'Notes/A.md';
    const { container } = render(GraphScreen, { props: { session } });
    await waitFor(() =>
      expect(screen.getByRole('img', { name: /^Note graph: 2 notes/ })).toBeTruthy(),
    );
    // Click A's dot: A and its neighbour B are focused, so both are labelled while labels are on.
    await fireEvent.click(container.querySelector('circle.nhit')!);
    await waitFor(() => expect(container.querySelectorAll('text.lbl').length).toBe(2));

    await fireEvent.click(screen.getByRole('switch', { name: 'Show labels' }));
    await waitFor(() => expect(container.querySelectorAll('text.lbl').length).toBe(0));
  });
});
