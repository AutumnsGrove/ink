// @vitest-environment jsdom
import { fireEvent, render, screen, waitFor } from '@testing-library/svelte';
import { afterEach, beforeAll, describe, expect, it, vi } from 'vitest';

import type { InkSession } from '../app/session.svelte';
import { releasePreLift } from '../app/viewport';
import CaptureSheet from './CaptureSheet.svelte';

function stubSession(overrides: Record<string, unknown> = {}): InkSession {
  const session = {
    captureDest: 'today',
    captureFolder: 'Inbox',
    captureDraftDirty: false,
    drafts: { read: () => null, keep: vi.fn() },
    captureGeneration: 1,
    syncDot: 'synced',
    todayInfo: { date: '2026-12-28', path: 'Journal/2026/2026-12-28.md', time: '09:15' },
    notes: [],
    paletteSections: () => [],
    palettePins: [],
    pinCommand: vi.fn(),
    runCommand: vi.fn(),
    rememberCaptureDest: vi.fn(),
    closeCapture: vi.fn(),
    capture: vi.fn(async () => null),
    saveAttachment: vi.fn(async (file: File) => ({
      ok: true as const,
      path: `attachments/2026/12/${file.name}`,
      name: file.name,
    })),
    removeAttachment: vi.fn(async () => true),
    pickerLocal: vi.fn(async () => ({
      local: [
        {
          type: 'note' as const,
          title: 'Saturday, 23 December',
          path: 'Journal/2026/2026-12-23.md',
          folder: 'Journal/2026',
          insert: 'Saturday, 23 December',
        },
      ],
      files: [],
      create: [],
    })),
    pickerMerge: (local: unknown[], remote: unknown[], _files: unknown, create: unknown[]) => [
      ...local,
      ...remote,
      ...create,
    ],
    pickerTags: vi.fn(async () => []),
    pickerRemote: vi.fn(async () => []),
    createLinkedNote: vi.fn(async () => ({ ok: true as const, path: 'Notes/Sat.md' })),
    toast: null,
    ...overrides,
  };
  return session as unknown as InkSession;
}

function mount(overrides: Record<string, unknown> = {}) {
  const session = stubSession(overrides);
  render(CaptureSheet, { props: { session } });
  return session;
}

function typeInto(box: HTMLTextAreaElement, value: string): void {
  box.value = value;
  box.setSelectionRange(value.length, value.length);
  void fireEvent.input(box);
}

beforeAll(() => {
  // jsdom has no layout: the LinkPicker scrolls its selected row into view.
  Element.prototype.scrollIntoView = vi.fn();
});

afterEach(() => {
  releasePreLift();
  document.documentElement.style.removeProperty('--keyboard-inset');
  document.documentElement.style.removeProperty('--visual-height');
  document.documentElement.style.removeProperty('--keyboard-motion');
  vi.restoreAllMocks();
});

describe('CaptureSheet phone keyboard (D120)', () => {
  it('focuses the box without asking iOS to scroll the document', async () => {
    const focus = vi.spyOn(HTMLTextAreaElement.prototype, 'focus');
    mount();
    await waitFor(() => expect(focus).toHaveBeenCalledWith({ preventScroll: true }));
  });

  it('refocuses after a destination pick with preventScroll too', async () => {
    mount();
    const focus = vi.spyOn(HTMLTextAreaElement.prototype, 'focus');
    await fireEvent.click(screen.getByRole('button', { name: 'Fleeting' }));
    await waitFor(() => expect(focus).toHaveBeenCalledWith({ preventScroll: true }));
  });

  it('pre-lifts the sheet on a phone touch before a field takes focus', async () => {
    const width = Object.getOwnPropertyDescriptor(window, 'innerWidth');
    const height = Object.getOwnPropertyDescriptor(window, 'innerHeight');
    const media = Object.getOwnPropertyDescriptor(window, 'matchMedia');
    Object.defineProperty(window, 'innerWidth', { configurable: true, value: 390 });
    Object.defineProperty(window, 'innerHeight', { configurable: true, value: 844 });
    Object.defineProperty(window, 'matchMedia', {
      configurable: true,
      value: (query: string) => ({
        matches: query === '(max-width: 760px)' || query === '(pointer: coarse)',
      }),
    });
    try {
      mount();
      const box = screen.getByRole('textbox', {
        name: 'What do you want to capture?',
      });
      await fireEvent.pointerDown(box);
      const inset = parseFloat(document.documentElement.style.getPropertyValue('--keyboard-inset'));
      expect(inset).toBeGreaterThan(200);
      expect(document.documentElement.style.getPropertyValue('--keyboard-motion')).toBe('0ms');
    } finally {
      if (width) Object.defineProperty(window, 'innerWidth', width);
      if (height) Object.defineProperty(window, 'innerHeight', height);
      if (media) Object.defineProperty(window, 'matchMedia', media);
    }
  });
});

describe('CaptureSheet editor parity (D119)', () => {
  it('opens the link picker on [[ and inserts the picked note with Enter', async () => {
    const session = mount();
    const box = screen.getByRole('textbox', {
      name: 'What do you want to capture?',
    }) as HTMLTextAreaElement;
    typeInto(box, 'see [[Sat');
    const picker = await screen.findByRole('listbox', { name: 'Link to a note or create one' });
    expect(picker.textContent).toContain('Saturday, 23 December');
    await fireEvent.keyDown(box, { key: 'Enter' });
    await waitFor(() => expect(box.value).toBe('see [[Saturday, 23 December]]'));
    expect(screen.queryByRole('listbox', { name: 'Link to a note or create one' })).toBeNull();
    expect(session.pickerLocal).toHaveBeenCalled();
  });

  it('formats the selected text from the FormatBar', async () => {
    mount();
    const box = screen.getByRole('textbox', {
      name: 'What do you want to capture?',
    }) as HTMLTextAreaElement;
    typeInto(box, 'calm day');
    expect(screen.getByRole('toolbar', { name: 'Formatting' })).toBeTruthy();
    box.setSelectionRange(0, 4);
    await fireEvent.click(screen.getByRole('button', { name: 'Bold' }));
    await waitFor(() => expect(box.value).toBe('**calm** day'));
    expect(box.selectionStart).toBe(2);
    expect(box.selectionEnd).toBe(6);
  });

  it('holds a picked photo until Save, then saves it and appends the embed', async () => {
    vi.spyOn(URL, 'createObjectURL').mockReturnValue('blob:canal');
    vi.spyOn(URL, 'revokeObjectURL').mockImplementation(() => undefined);
    const session = mount();
    const box = screen.getByRole('textbox', {
      name: 'What do you want to capture?',
    }) as HTMLTextAreaElement;
    typeInto(box, 'Canal path in the rain.');
    const input = document.querySelector<HTMLInputElement>('input.photo-input');
    expect(input).toBeTruthy();
    const file = new File(['png-bytes'], 'canal.png', { type: 'image/png' });
    Object.defineProperty(input!, 'files', { value: [file], configurable: true });
    await fireEvent.change(input!);
    await screen.findByText('canal.png');
    expect(session.saveAttachment).not.toHaveBeenCalled();
    const save = screen.getByRole('button', { name: /Save/ });
    await fireEvent.click(save);
    await waitFor(() => expect(session.capture).toHaveBeenCalledTimes(1));
    expect(session.saveAttachment).toHaveBeenCalledWith(
      expect.objectContaining({ name: 'canal.png' }),
      false,
    );
    const arg = (session.capture as unknown as { mock: { calls: unknown[][] } }).mock
      .calls[0]?.[0] as {
      text: string;
      dest: string;
    };
    expect(arg.text).toBe('Canal path in the rain.\n\n![[canal.png]]');
    expect(arg.dest).toBe('today');
    expect(session.closeCapture).toHaveBeenCalled();
  });

  it('names and creates a create row in the capture destination folder, not the open note', async () => {
    const createRow = {
      type: 'create' as const,
      title: 'Create note "Brand new thing"',
      path: 'Journal/2026/Brand new thing.md',
      insert: 'Brand new thing',
    };
    const session = mount({
      pickerLocal: vi.fn(async () => ({ local: [], files: [], create: createRow })),
      pickerMerge: (_l: unknown[], _r: unknown[], _f: unknown, create: unknown) => [create],
    });
    const box = screen.getByRole('textbox', {
      name: 'What do you want to capture?',
    }) as HTMLTextAreaElement;
    typeInto(box, 'see [[Brand new');
    await screen.findByRole('option', { name: /Create note "Brand new thing"/ });
    await fireEvent.click(screen.getByRole('option', { name: /Create note "Brand new thing"/ }));
    await waitFor(() =>
      expect(session.createLinkedNote).toHaveBeenCalledWith('Brand new thing', 'Journal/2026/'),
    );
  });

  it('removes photos written for a capture that failed, and reuses fresh names on retry', async () => {
    vi.spyOn(URL, 'createObjectURL').mockReturnValue('blob:canal');
    vi.spyOn(URL, 'revokeObjectURL').mockImplementation(() => undefined);
    const capture = vi
      .fn()
      .mockResolvedValueOnce('That title is not valid.')
      .mockResolvedValueOnce(null);
    const session = mount({ capture });
    const input = document.querySelector<HTMLInputElement>('input.photo-input')!;
    const file = new File(['png-bytes'], 'canal.png', { type: 'image/png' });
    Object.defineProperty(input, 'files', { value: [file], configurable: true });
    await fireEvent.change(input);
    await screen.findByText('canal.png');

    await fireEvent.click(screen.getByRole('button', { name: /Save/ }));
    await waitFor(() =>
      expect(session.removeAttachment).toHaveBeenCalledWith('attachments/2026/12/canal.png'),
    );
    expect((await screen.findByRole('alert')).textContent).toContain('That title is not valid.');
    // The chip is still pending, unsaved, and a retry writes the photo again rather than closing.
    expect(screen.getByText('canal.png')).toBeTruthy();
    await fireEvent.click(screen.getByRole('button', { name: /Save/ }));
    await waitFor(() => expect(capture).toHaveBeenCalledTimes(2));
    expect(session.saveAttachment).toHaveBeenCalledTimes(2);
    expect(session.closeCapture).toHaveBeenCalled();
  });

  it('reuses a saved photo on retry when cleanup could not remove it', async () => {
    vi.spyOn(URL, 'createObjectURL').mockReturnValue('blob:canal');
    vi.spyOn(URL, 'revokeObjectURL').mockImplementation(() => undefined);
    const capture = vi
      .fn()
      .mockResolvedValueOnce('That title is not valid.')
      .mockResolvedValueOnce(null);
    const session = mount({
      capture,
      removeAttachment: vi.fn(async () => false),
    });
    const input = document.querySelector<HTMLInputElement>('input.photo-input')!;
    const file = new File(['png-bytes'], 'canal.png', { type: 'image/png' });
    Object.defineProperty(input, 'files', { value: [file], configurable: true });
    await fireEvent.change(input);
    await screen.findByText('canal.png');

    await fireEvent.click(screen.getByRole('button', { name: /Save/ }));
    await waitFor(() => expect(session.removeAttachment).toHaveBeenCalled());
    expect((await screen.findByRole('alert')).textContent).toContain('That title is not valid.');
    // The attachment is still live, so the retry reuses it instead of writing a -2 copy.
    await fireEvent.click(screen.getByRole('button', { name: /Save/ }));
    await waitFor(() => expect(capture).toHaveBeenCalledTimes(2));
    expect(session.saveAttachment).toHaveBeenCalledTimes(1);
    const second = (capture as unknown as { mock: { calls: unknown[][] } }).mock.calls[1]?.[0] as {
      text: string;
    };
    expect(second.text).toContain('![[canal.png]]');
    expect(session.closeCapture).toHaveBeenCalled();
  });

  it('leaves a photo picked while the save was in flight out of that save', async () => {
    vi.spyOn(URL, 'createObjectURL')
      .mockReturnValueOnce('blob:first')
      .mockReturnValueOnce('blob:second');
    vi.spyOn(URL, 'revokeObjectURL').mockImplementation(() => undefined);
    let release: () => void = () => undefined;
    const held = new Promise<void>((resolve) => (release = resolve));
    const capture = vi.fn(async () => {
      await held;
      return null;
    });
    const session = mount({ capture });
    const input = document.querySelector<HTMLInputElement>('input.photo-input')!;
    const first = new File(['one'], 'first.png', { type: 'image/png' });
    Object.defineProperty(input, 'files', { value: [first], configurable: true });
    await fireEvent.change(input);
    await screen.findByText('first.png');
    typeInto(
      screen.getByRole('textbox', { name: 'What do you want to capture?' }) as HTMLTextAreaElement,
      'words',
    );

    await fireEvent.click(screen.getByRole('button', { name: /Save/ }));
    await waitFor(() => expect(capture).toHaveBeenCalledTimes(1));
    // A second photo is picked while Save is waiting on the capture.
    const second = new File(['two'], 'second.png', { type: 'image/png' });
    Object.defineProperty(input, 'files', { value: [second], configurable: true });
    await fireEvent.change(input);
    await screen.findByText('second.png');
    release();
    await waitFor(() => expect(screen.queryByText('first.png')).toBeNull());
    expect(session.closeCapture).not.toHaveBeenCalled();
    const arg = (capture as unknown as { mock: { calls: unknown[][] } }).mock.calls[0]?.[0] as {
      text: string;
    };
    expect(arg.text).toContain('![[first.png]]');
    expect(arg.text).not.toContain('second.png');
    // The photo picked mid-save is still waiting as a chip, the sheet stays open, and the already-saved
    // words are cleared so saving the late chip does not repeat them.
    expect(screen.getByText('second.png')).toBeTruthy();
    const box = screen.getByRole('textbox', {
      name: 'What do you want to capture?',
    }) as HTMLTextAreaElement;
    expect(box.value).toBe('');
    capture.mockResolvedValueOnce(null);
    await fireEvent.click(screen.getByRole('button', { name: /Save/ }));
    await waitFor(() => expect(capture).toHaveBeenCalledTimes(2));
    const retry = (capture as unknown as { mock: { calls: unknown[][] } }).mock.calls[1]?.[0] as {
      text: string;
    };
    expect(retry.text).toBe('![[second.png]]');
    expect(retry.text).not.toContain('words');
    expect(session.closeCapture).toHaveBeenCalledTimes(1);
  });

  it("never clears a reopened sheet's newer draft when an older save resolves", async () => {
    type KeptDraft = { title: string; text: string; folder: string; alsoLog: boolean };
    const store: { kept: KeptDraft | null } = { kept: null };
    let release: () => void = () => undefined;
    const held = new Promise<void>((resolve) => (release = resolve));
    const capture = vi.fn(async () => {
      await held;
      return null;
    });
    const session = stubSession({
      drafts: {
        read: () => store.kept,
        keep: (draft: KeptDraft | null) => {
          store.kept = draft && draft.text.trim() !== '' ? draft : null;
        },
      },
      capture,
    });
    const first = render(CaptureSheet, { props: { session } });
    const box = screen.getByRole('textbox', {
      name: 'What do you want to capture?',
    }) as HTMLTextAreaElement;
    typeInto(box, 'first words');
    await waitFor(() => expect(store.kept?.text).toBe('first words'));
    await fireEvent.click(screen.getByRole('button', { name: /Save/ }));
    await waitFor(() => expect(capture).toHaveBeenCalledTimes(1));

    // The sheet is closed (kept draft) and reopened while the save is still in flight, then retyped.
    first.unmount();
    render(CaptureSheet, { props: { session } });
    const reopened = screen.getByRole('textbox', {
      name: 'What do you want to capture?',
    }) as HTMLTextAreaElement;
    expect(reopened.value).toBe('first words');
    typeInto(reopened, 'newer words from the reopened sheet');
    await waitFor(() => expect(store.kept?.text).toBe('newer words from the reopened sheet'));

    release();
    await waitFor(() =>
      expect(
        (
          screen.getByRole('textbox', {
            name: 'What do you want to capture?',
          }) as HTMLTextAreaElement
        ).value,
      ).toBe('newer words from the reopened sheet'),
    );
    // The older save must not clear the newer kept draft or close the reopened sheet.
    expect(store.kept?.text).toBe('newer words from the reopened sheet');
    expect(session.closeCapture).not.toHaveBeenCalled();
  });

  it("leaves a reopened sheet's pending photo chip alone when an older save resolves", async () => {
    vi.spyOn(URL, 'createObjectURL').mockReturnValue('blob:late');
    vi.spyOn(URL, 'revokeObjectURL').mockImplementation(() => undefined);
    type KeptDraft = { title: string; text: string; folder: string; alsoLog: boolean };
    const store: { kept: KeptDraft | null } = { kept: null };
    let release: () => void = () => undefined;
    const held = new Promise<void>((resolve) => (release = resolve));
    const capture = vi.fn(async () => {
      await held;
      return null;
    });
    const session = stubSession({
      drafts: {
        read: () => store.kept,
        keep: (draft: KeptDraft | null) => {
          store.kept = draft && draft.text.trim() !== '' ? draft : null;
        },
      },
      capture,
    });
    const first = render(CaptureSheet, { props: { session } });
    const box = screen.getByRole('textbox', {
      name: 'What do you want to capture?',
    }) as HTMLTextAreaElement;
    typeInto(box, 'first words');
    await waitFor(() => expect(store.kept?.text).toBe('first words'));
    await fireEvent.click(screen.getByRole('button', { name: /Save/ }));
    await waitFor(() => expect(capture).toHaveBeenCalledTimes(1));

    // Closed and reopened while the save is in flight; the reopened sheet picks a photo, no words change.
    first.unmount();
    (session as unknown as { captureGeneration: number }).captureGeneration = 2;
    render(CaptureSheet, { props: { session } });
    const input = document.querySelector<HTMLInputElement>('input.photo-input')!;
    const file = new File(['png'], 'canal.png', { type: 'image/png' });
    Object.defineProperty(input, 'files', { value: [file], configurable: true });
    await fireEvent.change(input);
    await screen.findByText('canal.png');

    release();
    await waitFor(() => expect(capture).toHaveBeenCalledTimes(1));
    // The chip is still there and the older save neither closed nor cleared the reopened sheet.
    expect(screen.getByText('canal.png')).toBeTruthy();
    expect(session.closeCapture).not.toHaveBeenCalled();
    expect(store.kept?.text).toBe('first words');
  });

  it('still saves and closes after a same-instance reopen (slash command) before Save', async () => {
    const session = mount();
    // A slash command can close and reopen the sheet in one tick without remounting this instance.
    (session as unknown as { captureGeneration: number }).captureGeneration += 1;
    const box = screen.getByRole('textbox', {
      name: 'What do you want to capture?',
    }) as HTMLTextAreaElement;
    typeInto(box, 'words after reopen');
    await fireEvent.click(screen.getByRole('button', { name: /Save/ }));
    await waitFor(() => expect(session.closeCapture).toHaveBeenCalledTimes(1));
    expect(screen.queryByRole('alert')).toBeNull();
    expect(session.drafts.keep).toHaveBeenCalledWith(null);
  });

  it('keeps Save busy through attachment cleanup so a retry cannot race the removal', async () => {
    vi.spyOn(URL, 'createObjectURL').mockReturnValue('blob:canal');
    vi.spyOn(URL, 'revokeObjectURL').mockImplementation(() => undefined);
    let releaseCleanup: (removed: boolean) => void = () => undefined;
    const cleanup = new Promise<boolean>((resolve) => (releaseCleanup = resolve));
    const capture = vi
      .fn()
      .mockResolvedValueOnce('That title is not valid.')
      .mockResolvedValueOnce(null);
    const session = mount({
      capture,
      removeAttachment: vi.fn(() => cleanup),
    });
    const input = document.querySelector<HTMLInputElement>('input.photo-input')!;
    const file = new File(['png-bytes'], 'canal.png', { type: 'image/png' });
    Object.defineProperty(input, 'files', { value: [file], configurable: true });
    await fireEvent.change(input);
    await screen.findByText('canal.png');

    await fireEvent.click(screen.getByRole('button', { name: /Save/ }));
    await waitFor(() => expect(session.removeAttachment).toHaveBeenCalled());
    // Cleanup is still awaiting removeAttachment: Save must stay disabled, and a forced click must not
    // compose a second capture against the attachment being removed.
    const save = screen.getByRole('button', { name: /Save/ }) as HTMLButtonElement;
    expect(save.disabled).toBe(true);
    await fireEvent.click(save);
    expect(capture).toHaveBeenCalledTimes(1);
    releaseCleanup(true);
    expect((await screen.findByRole('alert')).textContent).toContain('That title is not valid.');
    await waitFor(() => expect(save.disabled).toBe(false));
    await fireEvent.click(save);
    await waitFor(() => expect(capture).toHaveBeenCalledTimes(2));
    expect(session.closeCapture).toHaveBeenCalled();
  });

  it('Discard drops pending photos without saving them', async () => {
    vi.spyOn(URL, 'createObjectURL').mockReturnValue('blob:canal');
    vi.spyOn(URL, 'revokeObjectURL').mockImplementation(() => undefined);
    const session = mount();
    const input = document.querySelector<HTMLInputElement>('input.photo-input')!;
    const file = new File(['png-bytes'], 'canal.png', { type: 'image/png' });
    Object.defineProperty(input, 'files', { value: [file], configurable: true });
    await fireEvent.change(input);
    await screen.findByText('canal.png');
    await fireEvent.click(screen.getByRole('button', { name: 'Discard' }));
    await fireEvent.click(screen.getByRole('button', { name: 'Tap again to discard' }));
    await waitFor(() => expect(screen.queryByText('canal.png')).toBeNull());
    expect(session.saveAttachment).not.toHaveBeenCalled();
    expect(session.capture).not.toHaveBeenCalled();
  });

  it('refuses a file sync cannot store', async () => {
    mount();
    const input = document.querySelector<HTMLInputElement>('input.photo-input')!;
    const file = new File(['pdf'], 'doc.pdf', { type: 'application/pdf' });
    Object.defineProperty(input, 'files', { value: [file], configurable: true });
    await fireEvent.change(input);
    const alert = await screen.findByRole('alert');
    expect(alert.textContent).toContain('not an image');
    expect(screen.queryByText('doc.pdf')).toBeNull();
  });
});
