// @vitest-environment jsdom
import { fireEvent, render, screen, waitFor } from '@testing-library/svelte';
import { IDBFactory } from 'fake-indexeddb';
import { describe, expect, it, vi } from 'vitest';

import { ApiError } from '../api/client';
import { IdbReplica } from '../store/replica';
import { InkSession } from '../app/session.svelte';
import SearchScreen from './SearchScreen.svelte';

type Internals = { replica: IdbReplica };

async function sessionWithNote(name: string): Promise<InkSession> {
  const replica = await IdbReplica.open(name, new IDBFactory());
  await replica.transaction(async (tx) => {
    await tx.putNote({
      path: 'Notes/Anchor.md',
      hash: 'h1',
      content: 'a lamplit room\n',
      updatedAt: 10,
      deleted: false,
      hasBody: true,
    });
  });
  const session = new InkSession();
  (session as unknown as Internals).replica = replica;
  await session.refreshNotes();
  return session;
}

describe('SearchScreen related by meaning', () => {
  it('shows the neighbours the server names, without repeating the word results, and hides them offline', async () => {
    const session = await sessionWithNote('searchscreen-related');
    (session as unknown as { api: unknown }).api = {
      related: async () => ({
        related: [
          { path: 'Notes/Anchor.md', score: 1 },
          { path: 'Notes/Close.md', score: 0.82 },
          { path: 'Notes/Far.md', score: 0.41 },
        ],
      }),
    };
    render(SearchScreen, { props: { session } });
    session.searchBox = 'lamplit';
    await waitFor(() => expect(screen.getByText('Related by meaning')).toBeTruthy());
    // The anchor itself is already the top word result: it is not repeated under Related.
    expect(screen.getByText('"Anchor"', { exact: false })).toBeTruthy();
    expect(screen.getByRole('button', { name: /Close/ })).toBeTruthy();
    expect(screen.getByRole('button', { name: /Far/ })).toBeTruthy();
    expect(screen.getAllByText('Anchor')).toHaveLength(1);

    // With no server the section is simply absent, and the word results are still there.
    (session as unknown as { api: unknown }).api = null;
    session.searchBox = 'room';
    await waitFor(() => expect(screen.queryByText('Related by meaning')).toBeNull());
    expect(screen.getByRole('button', { name: /Anchor/ })).toBeTruthy();
  });

  it('opens a neighbour when it is picked', async () => {
    const session = await sessionWithNote('searchscreen-open');
    const opened: string[] = [];
    vi.spyOn(session, 'openNote').mockImplementation(async (path: string) => {
      opened.push(path);
    });
    (session as unknown as { api: unknown }).api = {
      related: async () => ({ related: [{ path: 'Notes/Close.md', score: 0.82 }] }),
    };
    render(SearchScreen, { props: { session } });
    session.searchBox = 'lamplit';
    await waitFor(() => expect(screen.getByRole('button', { name: /Close/ })).toBeTruthy());
    screen.getByRole('button', { name: /Close/ }).click();
    await waitFor(() => expect(opened).toEqual(['Notes/Close.md']));
  });
});

describe('SearchScreen ask your notes', () => {
  it('hides the ask card when the server has ask off', async () => {
    const session = await sessionWithNote('searchscreen-ask-off');
    (session as unknown as { api: unknown }).api = {
      askAvailable: async () => ({ available: false }),
    };
    render(SearchScreen, { props: { session } });
    await waitFor(() => expect(screen.getByRole('heading', { name: 'Search' })).toBeTruthy());
    await waitFor(() =>
      expect(screen.queryByRole('region', { name: 'Ask your notes' })).toBeNull(),
    );
    expect(screen.queryByRole('textbox', { name: 'Ask your notes' })).toBeNull();
  });

  it('asks, renders the answer with a link that opens the note, and lists sources', async () => {
    const session = await sessionWithNote('searchscreen-ask');
    const opened: string[] = [];
    vi.spyOn(session, 'openTarget').mockImplementation(async (target: string) => {
      opened.push(target);
      return undefined;
    });
    const asked: string[] = [];
    (session as unknown as { api: unknown }).api = {
      askAvailable: async () => ({ available: true }),
      ask: async (q: string) => {
        asked.push(q);
        return {
          answer: 'Calm comes from habits [[Notes/Anchor.md]] and a plain word.',
          sources: ['Notes/Anchor.md'],
          model: 'fake/model',
        };
      },
    };
    render(SearchScreen, { props: { session } });
    const box = await screen.findByRole('textbox', { name: 'Ask your notes' });
    await fireEvent.input(box, { target: { value: '  what is calm?  ' } });
    await fireEvent.click(screen.getByRole('button', { name: 'Ask' }));
    await waitFor(() => expect(asked).toEqual(['what is calm?']));
    const link = await screen.findByRole('link', { name: 'Anchor' });
    expect(screen.getByText('fake/model')).toBeTruthy();
    expect(screen.getByText('Sources')).toBeTruthy();
    await fireEvent.click(link);
    await waitFor(() => expect(opened).toEqual(['Notes/Anchor.md']));
    await fireEvent.click(screen.getByText('Notes/Anchor.md'));
    await waitFor(() => expect(opened).toEqual(['Notes/Anchor.md', 'Notes/Anchor.md']));
  });

  it('hides the card offline and brings it back when the device comes online', async () => {
    const session = await sessionWithNote('searchscreen-ask-online');
    (session as unknown as { api: unknown }).api = {
      askAvailable: async () => ({ available: true }),
    };
    render(SearchScreen, { props: { session } });
    await screen.findByRole('textbox', { name: 'Ask your notes' });

    const descriptor = Object.getOwnPropertyDescriptor(window.navigator, 'onLine');
    Object.defineProperty(window.navigator, 'onLine', { configurable: true, get: () => false });
    try {
      window.dispatchEvent(new Event('offline'));
      await waitFor(() =>
        expect(screen.queryByRole('textbox', { name: 'Ask your notes' })).toBeNull(),
      );
    } finally {
      Object.defineProperty(
        window.navigator,
        'onLine',
        descriptor ?? { configurable: true, get: () => true },
      );
    }
    window.dispatchEvent(new Event('online'));
    await screen.findByRole('textbox', { name: 'Ask your notes' });
  });

  it('shows a plain error when the answer cannot come back', async () => {
    const session = await sessionWithNote('searchscreen-ask-error');
    (session as unknown as { api: unknown }).api = {
      askAvailable: async () => ({ available: true }),
      ask: async () => {
        throw new ApiError('timeout', 504, 'the answer took too long');
      },
    };
    render(SearchScreen, { props: { session } });
    const box = await screen.findByRole('textbox', { name: 'Ask your notes' });
    await fireEvent.input(box, { target: { value: 'a question' } });
    await fireEvent.click(screen.getByRole('button', { name: 'Ask' }));
    await waitFor(() => expect(screen.getByRole('alert').textContent).toContain('took too long'));
  });
});
