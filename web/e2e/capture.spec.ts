import { createHash } from 'node:crypto';

import { expect, test, type APIRequestContext } from '@playwright/test';

import {
  afterPush,
  captureNote,
  deleteNotes,
  goTo,
  noteContent,
  openApp,
  openCapture,
  openNote,
  syntheticTitle,
  waitSaved,
} from './helpers';

test.describe('quick capture', () => {
  test('opens from the plus, remembers the destination and resets the folder', async ({
    page,
    request,
  }) => {
    const title = syntheticTitle('Synthetic capture');
    await openApp(page);
    const sheet = await openCapture(page);
    await expect(sheet.getByRole('button', { name: 'New note', exact: true })).toHaveAttribute(
      'aria-pressed',
      'true',
    );
    await expect(sheet.getByRole('button', { name: 'Folder: Inbox' })).toBeVisible();

    // Pick a folder for this capture only, then send with Cmd/Ctrl+Enter.
    await sheet.getByRole('button', { name: 'Folder: Inbox' }).click();
    await sheet.getByRole('option', { name: 'Notes', exact: true }).click();
    await expect(sheet.getByRole('button', { name: 'Folder: Notes' })).toBeVisible();
    await sheet.getByRole('textbox', { name: 'Title' }).fill(title);
    await sheet
      .getByRole('textbox', { name: 'What do you want to capture?' })
      .fill('A synthetic thought filed in Notes.');
    await afterPush(page, () => page.keyboard.press('Control+Enter'));
    await expect(sheet).toBeHidden();
    await expect(page.getByText(`Created "${title}" in Notes`)).toBeVisible();
    expect(await noteContent(request, `Notes/${title}.md`)).toContain(
      'A synthetic thought filed in Notes.',
    );

    // The destination is remembered; the folder starts at Inbox again.
    const again = await openCapture(page);
    await expect(again.getByRole('button', { name: 'New note', exact: true })).toHaveAttribute(
      'aria-pressed',
      'true',
    );
    await expect(again.getByRole('button', { name: 'Folder: Inbox' })).toBeVisible();
    await again.getByRole('button', { name: 'Fleeting', exact: true }).click();
    await page.keyboard.press('Escape');
    await expect(again).toBeHidden();

    const third = await openCapture(page);
    await expect(third.getByRole('button', { name: 'Fleeting', exact: true })).toHaveAttribute(
      'aria-pressed',
      'true',
    );
    await third.getByRole('button', { name: 'Close' }).click();
    await expect(third).toBeHidden();

    await deleteNotes(page, request, [`Notes/${title}.md`]);
  });

  test('a fleeting capture lands in the slip box and the also-log toggle appends a journal line', async ({
    page,
    request,
  }) => {
    const title = syntheticTitle('Fleeting synthetic');
    await openApp(page);
    const todayRes = await request.get('/api/today');
    const today = (await todayRes.json()) as { path: string };
    await deleteNotes(page, request, [today.path]);

    await captureNote(page, { dest: 'Fleeting', text: title, alsoLog: true });
    await expect(page.getByText('Saved to the slip box')).toBeVisible();

    const note = await noteContent(request, `Inbox/${title}.md`);
    expect(note).toContain('tags:\n  - fleeting');
    expect(note).toContain(title);
    await expect
      .poll(async () => noteContent(request, today.path))
      .toMatch(new RegExp(`- \\d{2}:\\d{2} Captured \\[\\[${title}\\]\\]`));

    // The also-log toggle is off again the next time the sheet opens.
    const sheet = await openCapture(page);
    await expect(sheet.getByRole('button', { name: 'Fleeting', exact: true })).toHaveAttribute(
      'aria-pressed',
      'true',
    );
    await expect(
      sheet.getByRole('switch', { name: "Also log it in today's journal" }),
    ).toHaveAttribute('aria-checked', 'false');
    await page.keyboard.press('Escape');

    await goTo(page, 'Slip box');
    await expect(page.getByRole('article', { name: title })).toBeVisible();
    await deleteNotes(page, request, [`Inbox/${title}.md`, today.path]);
  });

  test('offline capture queues in the outbox and lands on sync', async ({ page, request }) => {
    const title = syntheticTitle('Offline synthetic');
    await openApp(page);
    await page.context().setOffline(true);
    await captureNote(page, { text: title, expectPush: false });
    await expect(page.getByText('Saved on this device, will send when online')).toBeVisible();
    expect(await noteContent(request, `Inbox/${title}.md`)).toBeNull();

    const pushed = page.waitForResponse(
      (r) =>
        r.url().includes('/api/sync/push') && r.request().method() === 'POST' && r.status() === 200,
    );
    await page.context().setOffline(false);
    await pushed;
    await expect.poll(async () => noteContent(request, `Inbox/${title}.md`)).toContain(title);
    await deleteNotes(page, request, [`Inbox/${title}.md`]);
  });

  test('n opens the capture sheet outside a field and types normally in one', async ({
    page,
    request,
  }) => {
    const title = syntheticTitle('Shortcut synthetic');
    await openApp(page);
    await page.keyboard.press('n');
    const sheet = page.getByRole('dialog', { name: 'Quick capture' });
    await expect(sheet).toBeVisible();
    await page.keyboard.press('Escape');
    await expect(sheet).toBeHidden();

    await captureNote(page, { title, text: 'Typing body.' });
    await openNote(page, title);
    await page.locator('.cm-editor').click();
    await page.keyboard.type('n');
    await expect(page.getByRole('dialog', { name: 'Quick capture' })).toHaveCount(0);
    await waitSaved(page);
    await deleteNotes(page, request, [`Inbox/${title}.md`]);
  });

  test('a title typed under New note does not leak into a Fleeting capture', async ({
    page,
    request,
  }) => {
    const text = syntheticTitle('Leaky fleeting');
    await openApp(page);
    const sheet = await openCapture(page);
    await sheet.getByRole('textbox', { name: 'Title' }).fill('Ideas/Leaky title');
    await sheet.getByRole('button', { name: 'Fleeting', exact: true }).click();
    await sheet.getByRole('textbox', { name: 'What do you want to capture?' }).fill(text);
    await afterPush(page, () => sheet.getByRole('button', { name: 'Save' }).click());
    await expect(sheet).toBeHidden();
    const note = await noteContent(request, `Inbox/${text}.md`);
    expect(note).toContain('fleeting');
    expect(note).toContain(text);
    expect(await noteContent(request, 'Ideas/Leaky title.md')).toBeNull();
    await deleteNotes(page, request, [`Inbox/${text}.md`]);
  });

  test('closing keeps typed words; only a confirmed Discard drops them', async ({ page }) => {
    await openApp(page);
    const sheet = await openCapture(page);
    const box = sheet.getByRole('textbox', { name: 'What do you want to capture?' });
    await sheet.getByRole('textbox', { name: 'Title' }).fill('Synthetic draft');
    await box.fill('synthetic words that must survive');

    await sheet.getByRole('button', { name: 'Close' }).click();
    await expect(sheet).toBeHidden();
    await openCapture(page);
    await expect(box).toHaveValue('synthetic words that must survive');

    // A restart of the app keeps them too.
    await page.reload();
    await expect(page.locator('.app[data-ready="true"]')).toBeAttached();
    if (!(await sheet.isVisible())) await openCapture(page);
    await expect(box).toHaveValue('synthetic words that must survive');
    await expect(sheet.getByRole('textbox', { name: 'Title' })).toHaveValue('Synthetic draft');

    await sheet.getByRole('button', { name: 'Discard' }).click();
    await expect(box).toHaveValue('synthetic words that must survive');
    await sheet.getByRole('button', { name: 'Tap again to discard' }).click();
    await expect(box).toHaveValue('');
    await page.keyboard.press('Escape');
    await openCapture(page);
    await expect(box).toHaveValue('');
  });
});

test.describe('a slow save', () => {
  // The worker would answer for the network, and this test needs to hold one request back.
  test.use({ serviceWorkers: 'block' });

  test('keeps what was changed while the save was still on its way', async ({ page, request }) => {
    const text = syntheticTitle('Slow save');
    const later = syntheticTitle('Typed during');
    await openApp(page);
    const sheet = await openCapture(page);
    await sheet.getByRole('button', { name: 'New note', exact: true }).click();
    await sheet.getByRole('textbox', { name: 'What do you want to capture?' }).fill(text);

    let release = (): void => {};
    const held = new Promise<void>((done) => (release = done));
    await page.route('**/api/today', async (route) => {
      await held;
      await route.continue();
    });
    try {
      await sheet.getByRole('button', { name: 'Save' }).click();
      await sheet.getByRole('textbox', { name: 'Title' }).fill(later);
      await afterPush(page, async () => release());
      await expect(sheet.getByRole('alert')).toContainText('still here');
      await expect(sheet.getByRole('textbox', { name: 'Title' })).toHaveValue(later);
    } finally {
      release();
      await deleteNotes(page, request, [`Inbox/${text}.md`]);
    }
  });
});

// A 1x1 transparent PNG for the photo-attach tests (D119).
const TINY_PNG = Buffer.from(
  '89504e470d0a1a0a0000000d49484452000000010000000108060000001f15c4890000000d4944415478da63f8ffff3f0005fe02fec0a1c6eb0000000049454e44ae426082',
  'hex',
);

/** The attachment path the app picks for a photo picked right now (D119). */
function attachmentPathNow(name: string): string {
  const now = new Date();
  const month = String(now.getMonth() + 1).padStart(2, '0');
  return `attachments/${now.getFullYear()}/${month}/${name}`;
}

/** Tombstones a picked attachment through the sync API (deleteNotes only reads notes). */
async function deleteAttachment(
  request: APIRequestContext,
  page: import('@playwright/test').Page,
  path: string,
  bytes: Buffer,
): Promise<void> {
  const origin = new URL(page.url()).origin;
  const res = await request.post('/api/sync/push', {
    headers: { Origin: origin },
    data: {
      device: {
        id: `e2e-att-cleanup-${Date.now()}-${Math.random().toString(16).slice(2)}`,
        name: 'e2e attachment cleanup',
      },
      ops: [
        {
          mutation_id: 1,
          kind: 'note.delete',
          path,
          base_hash: createHash('sha256').update(bytes).digest('hex'),
        },
      ],
    },
  });
  if (!res.ok()) throw new Error(`attachment cleanup failed: ${res.status()} ${await res.text()}`);
}

test.describe('capture sheet editor parity (S11b, D119)', () => {
  test('picks a note with [[, formats it, and attaches a photo on Save', async ({
    page,
    request,
  }) => {
    const title = syntheticTitle('Parity capture');
    const imageName = `parity-${Math.random().toString(36).slice(2, 8)}.png`;
    const imagePath = attachmentPathNow(imageName);
    await openApp(page);
    const sheet = await openCapture(page);
    await sheet.getByRole('button', { name: 'New note', exact: true }).click();
    await sheet.getByRole('button', { name: /^Folder:/ }).click();
    await sheet.getByRole('option', { name: 'Notes', exact: true }).click();
    await sheet.getByRole('textbox', { name: 'Title' }).fill(title);
    const box = sheet.getByRole('textbox', { name: 'What do you want to capture?' });
    await box.click();
    await page.keyboard.type('see [[Slow');
    const picker = sheet.getByRole('listbox');
    await expect(picker).toBeVisible();
    await page.keyboard.press('Enter');
    await expect(box).toHaveValue('see [[Slow software]]');

    // The format row works on the textarea selection.
    await box.evaluate((el: HTMLTextAreaElement) => el.setSelectionRange(0, 3));
    await sheet.getByRole('button', { name: 'Bold' }).click();
    await expect(box).toHaveValue('**see** [[Slow software]]');

    // A picked image waits as a chip; Save writes the bytes and appends the embed.
    await sheet
      .locator('input.photo-input')
      .setInputFiles({ name: imageName, mimeType: 'image/png', buffer: TINY_PNG });
    await expect(sheet.getByText(imageName)).toBeVisible();
    await afterPush(page, () => sheet.getByRole('button', { name: 'Save' }).click());
    await expect(sheet).toBeHidden();
    const created = await noteContent(request, `Notes/${title}.md`);
    expect(created).toContain('**see** [[Slow software]]');
    expect(created).toContain(`![[${imageName}]]`);
    await deleteNotes(page, request, [`Notes/${title}.md`]);
    await deleteAttachment(request, page, imagePath, TINY_PNG);
  });

  test('attaches a photo from the note editor FormatBar and renders it inline', async ({
    page,
    request,
  }) => {
    const title = syntheticTitle('Editor photo');
    const imageName = `editor-${Math.random().toString(36).slice(2, 8)}.png`;
    const imagePath = attachmentPathNow(imageName);
    await openApp(page);
    await captureNote(page, { title, text: 'A note before the photo.', folder: 'Notes' });
    await openNote(page, title);
    await page
      .locator('input.photo-input')
      .setInputFiles({ name: imageName, mimeType: 'image/png', buffer: TINY_PNG });
    await afterPush(page, () => waitSaved(page));
    await expect
      .poll(async () => noteContent(request, `Notes/${title}.md`))
      .toContain(`![[${imageName}]]`);
    await deleteNotes(page, request, [`Notes/${title}.md`]);
    await deleteAttachment(request, page, imagePath, TINY_PNG);
  });
});
