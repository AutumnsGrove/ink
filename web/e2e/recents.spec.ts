import AxeBuilder from '@axe-core/playwright';
import { expect, test, type APIRequestContext, type Page } from '@playwright/test';

import { deleteNotes, dismissCapture, openApp, openNote } from './helpers';

async function cleanAxe(page: Page): Promise<void> {
  const results = await new AxeBuilder({ page })
    .withTags(['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa'])
    .analyze();
  expect(
    results.violations.map(
      (v) =>
        `${v.id}: ${v.nodes.map((n) => `${n.target.join(' ')} (${n.any.map((a) => a.message).join('; ')})`).join(', ')}`,
    ),
  ).toEqual([]);
}

async function pushNotes(request: APIRequestContext, page: Page, paths: string[]): Promise<void> {
  const origin = new URL(page.url()).origin;
  const res = await request.post('/api/sync/push', {
    headers: { Origin: origin },
    data: {
      device: {
        id: `e2e-recents-${Date.now()}-${Math.random().toString(16).slice(2)}`,
        name: 'e2e recents',
      },
      ops: paths.map((path, i) => ({
        mutation_id: i + 1,
        kind: 'note.create',
        path,
        content: `# ${path}\n\nA synthetic note for the Recents tab.\n`,
      })),
    },
  });
  if (!res.ok()) throw new Error(`push failed: ${res.status()} ${await res.text()}`);
}

test.describe('the Recents tab (D105)', () => {
  test('lists opened notes newest first with an age and opens one', async ({ page }) => {
    await openApp(page);
    await openNote(page, 'Slow software');
    await openNote(page, 'Weekend workshop');
    await page.locator('nav[aria-label="Main"] button[aria-label="Notes"]:visible').first().click();
    const panel = page.getByRole('complementary', { name: 'Note list' });
    await expect(panel.getByRole('tab', { name: 'Recents' })).toHaveAttribute(
      'aria-selected',
      'true',
    );
    const rows = panel.locator('.note-item');
    await expect(rows).toHaveCount(2);
    await expect(rows.first()).toContainText('Weekend workshop');
    await expect(rows.first()).toContainText('just now');
    await expect(rows.nth(1)).toContainText('Slow software');
    await rows.nth(1).click();
    await expect(page.getByRole('heading', { level: 1, name: 'Slow software' })).toBeVisible();
    await cleanAxe(page);
  });

  test('shows fifteen at a time and Show 15 more reveals the rest', async ({ page, request }) => {
    await openApp(page);
    const id = Math.random().toString(36).slice(2, 8);
    const paths = Array.from(
      { length: 18 },
      (_, i) => `Recents/${id} note ${String(i + 1).padStart(2, '0')}.md`,
    );
    await pushNotes(request, page, paths);
    // Seed this device's Recents before the app boots: note 01 is the newest.
    const now = Date.now();
    const seeded = paths.map((path, i) => ({ path, at: now - i * 60_000 }));
    await page.addInitScript((list) => {
      localStorage.setItem('ink-note-recents', JSON.stringify(list));
    }, seeded);
    await page.reload();
    await expect(page.getByRole('heading', { name: 'No note open' })).toBeVisible();
    await expect(page.locator('.app[data-ready="true"]')).toBeAttached();
    await dismissCapture(page);
    await page.locator('nav[aria-label="Main"] button[aria-label="Notes"]:visible').first().click();
    const panel = page.getByRole('complementary', { name: 'Note list' });
    const rows = panel.locator('.note-item');
    await expect(rows).toHaveCount(15);
    await expect(rows.first()).toContainText('note 01');
    const more = panel.getByRole('button', { name: 'Show 15 more' });
    await expect(more).toBeVisible();
    await more.click();
    await expect(rows).toHaveCount(18);
    await expect(rows.last()).toContainText('note 18');
    await expect(more).toHaveCount(0);
    await cleanAxe(page);
    await deleteNotes(page, request, paths);
  });
});
