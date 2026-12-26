// @vitest-environment jsdom
import { render, screen, waitFor } from '@testing-library/svelte';
import { IDBFactory } from 'fake-indexeddb';
import { describe, expect, it, vi } from 'vitest';

import { IdbReplica } from '../store/replica';
import { InkSession } from '../app/session.svelte';
import type { LinkIndexRecord, NoteRecord } from '../sync/types';
import GraphScreen from './GraphScreen.svelte';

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
