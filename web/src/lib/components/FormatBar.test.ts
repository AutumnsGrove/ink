// @vitest-environment jsdom
import { fireEvent, render, screen } from '@testing-library/svelte';
import { describe, expect, it, vi } from 'vitest';

import FormatBar from './FormatBar.svelte';

describe('FormatBar', () => {
  it('runs the command for the button pressed, on desktop and phone alike', async () => {
    const onCommand = vi.fn();
    render(FormatBar, { props: { onCommand } });
    // No photo handler, no photo button.
    expect(screen.queryByRole('button', { name: 'Attach photo' })).toBeNull();
    for (const label of [
      'Bold',
      'Italic',
      'Highlight',
      'Inline code',
      'Link to a note',
      'Tag',
      'Task',
      'Callout',
      'Margin note',
    ]) {
      expect(screen.getByRole('button', { name: label })).toBeTruthy();
    }
    await fireEvent.click(screen.getByRole('button', { name: 'Bold' }));
    expect(onCommand).toHaveBeenCalledWith('bold');
    await fireEvent.click(screen.getByRole('button', { name: 'Margin note' }));
    expect(onCommand).toHaveBeenLastCalledWith('margin');
  });
});

describe('FormatBar photo button (D119)', () => {
  it('offers Attach photo when a handler is given and passes the picked files', async () => {
    const onCommand = vi.fn();
    const onPhoto = vi.fn();
    const { container } = render(FormatBar, { props: { onCommand, onPhoto } });
    const button = screen.getByRole('button', { name: 'Attach photo' });
    expect(button.textContent).toContain('Photo');
    const input = container.querySelector<HTMLInputElement>('input.photo-input');
    expect(input).toBeTruthy();
    expect(input?.accept).toBe('image/png,image/jpeg,image/webp,image/gif');
    const file = new File(['png'], 'canal.png', { type: 'image/png' });
    Object.defineProperty(input!, 'files', { value: [file], configurable: true });
    await fireEvent.change(input!);
    expect(onPhoto).toHaveBeenCalledTimes(1);
    expect((onPhoto.mock.calls[0]?.[0] as FileList)[0]?.name).toBe('canal.png');
  });
});
