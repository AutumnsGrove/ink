import AxeBuilder from '@axe-core/playwright';
import { expect, test, type APIRequestContext, type Page } from '@playwright/test';

import { deleteNotes, dismissCapture, goTo, openApp } from './helpers';

// Synthetic shelf notes only (docs/EXPORT.md shape): one Harbor article with a summary, one Harbor video
// without one, one Glimmer book with progress, and a Harbor Saved/ product the shelf must not show.
const QUIET_WEB = 'Literature/Harbor/the-quiet-web.md';
const STONE_WALL = 'Literature/Harbor/stone-wall.md';
const SONNET = 'Literature/Glimmer/the-cartographers-apprentice.md';
const POT = 'Saved/product/copper-pot.md';

const NOTES: Record<string, string> = {
  [QUIET_WEB]: [
    '---',
    'title: "The quiet web"',
    'aliases: []',
    'created: "2025-03-12T10:00:00Z"',
    'updated: "2025-03-12T10:00:00Z"',
    'tags: ["web", "reading"]',
    'source_app: "harbor"',
    'source_id: "0190-quiet"',
    'source_url: "https://example.test/quiet"',
    'kind: "article"',
    'deleted: false',
    'export_version: 1',
    'harbor_saved_at: "2025-03-12T10:00:00Z"',
    '---',
    '<!-- app:harbor section=summary -->',
    'Small, slow sites are still being written.',
    '<!-- /app -->',
    '',
  ].join('\n'),
  [STONE_WALL]: [
    '---',
    'title: "Building a stone wall"',
    'aliases: []',
    'created: "2025-02-03T10:00:00Z"',
    'updated: "2025-02-03T10:00:00Z"',
    'tags: ["craft"]',
    'source_app: "harbor"',
    'source_id: "0190-wall"',
    'kind: "video"',
    'deleted: false',
    'export_version: 1',
    'harbor_saved_at: "2025-02-03T10:00:00Z"',
    '---',
    'Forty minutes of dry-stone walling in the rain.',
    '',
  ].join('\n'),
  [SONNET]: [
    '---',
    'title: "The Cartographer\'s Apprentice"',
    'aliases: []',
    'created: "2026-12-24T02:48:39Z"',
    'updated: "2026-12-24T02:48:39Z"',
    'tags: []',
    'source_app: "glimmer"',
    'source_id: "0123456789abcdef"',
    'kind: "epub"',
    'deleted: false',
    'export_version: 1',
    'glimmer_progress: "42"',
    '---',
    'A novel about a mapmaker who never visits the places she draws.',
    '',
  ].join('\n'),
  [POT]: [
    '---',
    'title: "Copper stockpot"',
    'aliases: []',
    'created: "2025-04-04T10:00:00Z"',
    'updated: "2025-04-04T10:00:00Z"',
    'tags: ["kitchen"]',
    'source_app: "harbor"',
    'source_id: "0190-pot"',
    'kind: "product"',
    'deleted: false',
    'export_version: 1',
    'harbor_saved_at: "2025-04-04T10:00:00Z"',
    '---',
    'A pot.',
    '',
  ].join('\n'),
};

async function seedNotes(request: APIRequestContext, page: Page): Promise<void> {
  const origin = new URL(page.url()).origin;
  const ops = Object.entries(NOTES).map(([path, content], i) => ({
    mutation_id: i + 1,
    kind: 'note.create',
    path,
    content,
  }));
  const res = await request.post('/api/sync/push', {
    headers: { Origin: origin },
    data: { device: { id: `e2e-lit-${Date.now()}`, name: 'e2e literature' }, ops },
  });
  if (!res.ok()) throw new Error(`literature seed failed: ${res.status()} ${await res.text()}`);
}

async function axe(page: Page): Promise<void> {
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

test.describe('the Literature shelf (D29, D135)', () => {
  test('lists Literature/ notes newest saved first, chips narrow it, a row opens its note, Saved/ stays off', async ({
    page,
    request,
  }) => {
    await page.goto('/');
    await seedNotes(request, page);
    const paths = Object.keys(NOTES);
    try {
      await openApp(page);
      await goTo(page, 'Literature');
      const shelf = page.getByRole('region', { name: 'Literature' });
      await expect(shelf.getByRole('heading', { level: 1, name: 'Literature' })).toBeVisible();
      await expect(shelf.getByRole('button', { name: /The quiet web/ })).toBeVisible();

      // The kind chips carry the notes' own kinds and counts; the Saved/ product is not on the shelf.
      await expect(shelf.getByRole('button', { name: /^All\s*3$/ })).toBeVisible();
      await expect(shelf.getByRole('button', { name: /^Articles\s*1$/ })).toBeVisible();
      await expect(shelf.getByRole('button', { name: /^Videos\s*1$/ })).toBeVisible();
      await expect(shelf.getByRole('button', { name: /^Epubs\s*1$/ })).toBeVisible();
      await expect(shelf.getByText('Copper stockpot')).toHaveCount(0);

      // A row's meta, summary line, tags and Glimmer progress bar.
      await expect(shelf.getByText('Harbor · saved 12 Mar 2025')).toBeVisible();
      await expect(shelf.getByText('Small, slow sites are still being written.')).toBeVisible();
      await expect(shelf.getByText('#reading')).toBeVisible();
      await expect(shelf.getByText('42%')).toBeVisible();

      // Newest saved first: the Glimmer book (2026) stands above the Harbor article (2025).
      const titles = await shelf.locator('.lit-row .srow-title').allTextContents();
      expect(titles[0]).toBe("The Cartographer's Apprentice");
      expect(titles).toContain('The quiet web');

      await axe(page);

      // A chip narrows the list; All brings it back.
      await shelf.getByRole('button', { name: /^Videos/ }).click();
      await expect(shelf.getByRole('button', { name: /Building a stone wall/ })).toBeVisible();
      await expect(shelf.getByRole('button', { name: /The quiet web/ })).toHaveCount(0);
      await shelf.getByRole('button', { name: /^All/ }).click();
      await expect(shelf.getByRole('button', { name: /The quiet web/ })).toBeVisible();

      // A row opens its note in the note reader.
      await shelf.getByRole('button', { name: /The quiet web/ }).click();
      await expect(page.getByRole('heading', { level: 1, name: 'the-quiet-web' })).toBeVisible();
    } finally {
      await deleteNotes(page, request, paths);
    }
  });

  test('the shelf works offline from the replica, and an empty shelf says so', async ({
    page,
    request,
    context,
  }) => {
    await page.goto('/');
    await seedNotes(request, page);
    const paths = Object.keys(NOTES);
    try {
      await openApp(page);
      await goTo(page, 'Literature');
      await expect(page.getByRole('button', { name: /The quiet web/ })).toBeVisible();

      // Let the service worker take control, then reload once online so the shell is cached.
      await page.evaluate(() => navigator.serviceWorker.ready);
      await expect.poll(() => page.evaluate(() => !!navigator.serviceWorker.controller)).toBe(true);
      await page.reload();
      await openApp(page);
      await goTo(page, 'Literature');
      await expect(page.getByRole('button', { name: /The quiet web/ })).toBeVisible();

      // Offline: the cached shelf still lists the notes (no bodies on this device — the server's rows are).
      await context.setOffline(true);
      await page.reload();
      await expect(page.getByRole('heading', { name: 'No note open' })).toBeVisible();
      await dismissCapture(page);
      await goTo(page, 'Literature');
      await expect(page.getByRole('button', { name: /The quiet web/ })).toBeVisible();
      await context.setOffline(false);

      // Delete them all and reload: the shelf empties and says so.
      await deleteNotes(page, request, paths);
      await page.goto('/');
      await openApp(page);
      await goTo(page, 'Literature');
      await expect(page.getByText('Nothing saved here yet.')).toBeVisible();
    } finally {
      await context.setOffline(false);
      await deleteNotes(page, request, paths);
    }
  });
});
