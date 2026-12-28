// @vitest-environment jsdom
import { fireEvent, render, screen, waitFor } from '@testing-library/svelte';
import { afterEach, beforeAll, describe, expect, it, vi } from 'vitest';

import type { InkSession } from '../app/session.svelte';
import CaptureSheet from './CaptureSheet.svelte';

function stubSession(overrides: Record<string, unknown> = {}): InkSession {
  const session = {
    captureDest: 'today',
    captureFolder: 'Inbox',
    captureDraftDirty: false,
    drafts: { read: () => null, keep: vi.fn() },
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
  vi.restoreAllMocks();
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
