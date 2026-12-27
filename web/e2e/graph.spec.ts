import { expect, test, type Page } from '@playwright/test';

import { captureNote, goTo, openApp, openNote, syntheticTitle } from './helpers';

/** The list view is the names, folders and link counts as a table (the accessible path, D107). */
async function listView(page: Page, on: boolean): Promise<void> {
  const sw = page.getByRole('switch', { name: 'List view' });
  if ((await sw.getAttribute('aria-checked')) !== String(on)) await sw.click();
  if (on) await expect(page.getByRole('table')).toBeVisible();
  else await expect(page.getByRole('img', { name: /^Note graph:/ })).toBeVisible();
}

function row(page: Page, title: string) {
  return page.getByRole('table').getByRole('row', { name: new RegExp(title) });
}

test('the graph draws the vault from the device and the card opens a note', async ({ page }) => {
  await openApp(page);
  await goTo(page, 'Graph');
  const chart = page.getByRole('img', { name: /^Note graph: \d+ notes, \d+ links?$/ });
  await expect(chart).toBeVisible();
  // The label halo is in screen pixels at every zoom, like the dots and edges (pi-review on #61).
  const halo = await page
    .locator('svg.g text.lbl')
    .first()
    .evaluate((el) => getComputedStyle(el).getPropertyValue('vector-effect'));
  expect(halo).toBe('non-scaling-stroke');
  // Every note is one dot and every resolved link one edge; the cluster legend is built from the vault
  // by the folder's top two levels (D113): Archive/2024/Deep and Archive/2024 are one cluster.
  expect(await page.locator('svg.g circle.ndot').count()).toBeGreaterThanOrEqual(8);
  expect(await page.locator('svg.g line.edge:not(.sug)').count()).toBeGreaterThan(0);
  const side = page.locator('.gside');
  for (const cluster of ['Notes', 'Projects', 'Archive', 'Archive/2024', 'People']) {
    await expect(
      side.getByRole('button', { name: new RegExp(`^${cluster}, \\d+ notes?$`) }),
    ).toBeVisible();
  }

  // Clicking a dot (its transparent hit target) selects it and its card names the note, its folder and
  // its link counts.
  await page.locator('svg.g circle.nhit').first().dispatchEvent('click');
  const card = page.getByRole('region', { name: 'Selected note' });
  await expect(card).toBeVisible();
  await expect(card.locator('h3')).toHaveText('Field log');
  await expect(card).toContainText('Archive/2024/Deep');
  await expect(card).toContainText('0 links out · 0 linked from');
  await card.getByRole('button', { name: 'Open note' }).click();
  await expect(page.getByRole('heading', { level: 1, name: 'Field log' })).toBeVisible();
});

test('the list view matches GET /api/graph for the same vault', async ({ page }) => {
  await openApp(page);
  await goTo(page, 'Graph');
  await listView(page, true);
  await expect(page.getByRole('columnheader', { name: 'Note' })).toBeVisible();
  for (const column of ['Folder', 'Out', 'In']) {
    await expect(page.getByRole('columnheader', { name: column, exact: true })).toBeVisible();
  }

  const res = await page.request.get('/api/graph');
  expect(res.ok()).toBe(true);
  const server = (await res.json()) as {
    nodes: { path: string }[];
    edges: { source: string; target: string }[];
  };
  // Every live note has a row: the device's graph is the same vault as the server's.
  await expect(page.getByRole('table').locator('tbody tr')).toHaveCount(server.nodes.length);

  const path = 'Notes/Slow software.md';
  const out = new Set(server.edges.filter((e) => e.source === path).map((e) => e.target));
  const inn = new Set(server.edges.filter((e) => e.target === path).map((e) => e.source));
  // Out and In count the notes linked either way: the server lists one row per link, the table one per note.
  const cells = row(page, 'Slow software').locator('td');
  await expect(cells.nth(0)).toHaveText('Notes');
  await expect(cells.nth(1)).toHaveText(String(out.size));
  await expect(cells.nth(2)).toHaveText(String(inn.size));

  // A row selects the note and the card opens it.
  await row(page, 'Slow software').getByRole('button', { name: 'Slow software' }).click();
  const card = page.getByRole('region', { name: 'Selected note' });
  await expect(card.locator('h3')).toHaveText('Slow software');
  await card.getByRole('button', { name: 'Open note' }).click();
  await expect(page.getByRole('heading', { level: 1, name: 'Slow software' })).toBeVisible();
});

test('around a note is one hop, and a note with no links says so', async ({ page }) => {
  await openApp(page);
  await openNote(page, 'Slow software');
  await goTo(page, 'Graph');
  await page.getByRole('button', { name: 'Around a note' }).click();
  await expect(page.getByRole('heading', { level: 1, name: 'Graph around a note' })).toBeVisible();
  await listView(page, true);
  const table = page.getByRole('table');
  await expect(table.getByRole('button', { name: 'Slow software' })).toBeVisible();
  await expect(table.getByRole('button', { name: 'Garden of small tools' })).toBeVisible();
  // Two hops away is not in a one-hop graph.
  await expect(table.getByRole('button', { name: 'Link playground' })).toHaveCount(0);

  // Show 1 hop from a card lands on the same local scope.
  await listView(page, false);
  await page.getByRole('button', { name: 'Whole vault' }).click();
  await listView(page, true);
  await row(page, 'Weekend workshop').getByRole('button', { name: 'Weekend workshop' }).click();
  await page
    .getByRole('region', { name: 'Selected note' })
    .getByRole('button', { name: 'Show 1 hop' })
    .click();
  await expect(page.getByRole('heading', { level: 1, name: 'Graph around a note' })).toBeVisible();
  await expect(page.getByRole('table').getByRole('button', { name: 'Maya Chen' })).toBeVisible();

  // A note with no links at all has no neighbourhood.
  await listView(page, false);
  await openNote(page, 'Loose note');
  await goTo(page, 'Graph');
  await expect(page.getByRole('heading', { level: 1, name: 'Graph' })).toBeVisible();
  await page.getByRole('button', { name: 'Around a note' }).click();
  await expect(page.getByText(/Nothing links to this note yet/)).toBeVisible();
  await page.getByRole('button', { name: 'Whole vault' }).click();
  await expect(page.getByRole('img', { name: /^Note graph:/ })).toBeVisible();
});

test('the filter finds notes by title and the folders hide and show', async ({ page }) => {
  await openApp(page);
  await goTo(page, 'Graph');
  await listView(page, true);
  const rows = page.getByRole('table').locator('tbody tr');
  const all = await rows.count();

  const box = page.getByRole('textbox', { name: 'Filter notes' });
  await box.fill('small tools');
  await expect(page.getByText('1 matching note')).toBeVisible();
  await expect(rows).toHaveCount(1);
  await expect(
    page.getByRole('table').getByRole('button', { name: 'Garden of small tools' }),
  ).toBeVisible();
  // Enter picks the best match and its card opens.
  await box.press('Enter');
  await expect(page.getByRole('region', { name: 'Selected note' }).locator('h3')).toHaveText(
    'Garden of small tools',
  );
  await page.getByRole('button', { name: 'Close card' }).click();
  await page.getByRole('button', { name: 'Clear the filter' }).click();
  await expect(rows).toHaveCount(all);
  await listView(page, false);
  await expect(page.getByRole('region', { name: 'Selected note' })).toHaveCount(0);
  await expect(page.locator('svg.g circle.ndot')).toHaveCount(all);

  // Hiding a folder drops its notes from the label and the table; showing it brings them back.
  const before = await page.locator('svg.g').getAttribute('aria-label');
  await page.getByRole('button', { name: /^Projects/ }).click();
  const after = await page.locator('svg.g').getAttribute('aria-label');
  expect(after).not.toBe(before);
  await listView(page, true);
  await expect(row(page, 'Weekend workshop')).toHaveCount(0);
  await page.getByRole('button', { name: /^Projects/ }).click();
  await expect(row(page, 'Weekend workshop')).toBeVisible();
});

test('orphans rings the notes with no links, and suggestions add a link in one tap', async ({
  page,
}) => {
  // The meaning index is faked in the page (online only, D107): the device's own fetch answers.
  // Installed before the app boots, because the API client takes fetch when it is created.
  await page.addInitScript(() => {
    const original = window.fetch.bind(window);
    window.fetch = async (input: RequestInfo | URL, init?: RequestInit) => {
      const url = typeof input === 'string' ? input : input instanceof URL ? input.href : input.url;
      if (url.includes('/api/related')) {
        return new Response(
          JSON.stringify({ related: [{ path: 'Projects/Weekend workshop.md', score: 0.82 }] }),
          { status: 200, headers: { 'Content-Type': 'application/json' } },
        );
      }
      return original(input, init);
    };
  });
  await openApp(page);
  await goTo(page, 'Graph');
  const help = page.locator('.gside');
  const server = (await (await page.request.get('/api/graph')).json()) as {
    nodes: { path: string }[];
    edges: { source: string; target: string }[];
  };
  const linked = new Set<string>();
  for (const e of server.edges) {
    linked.add(e.source);
    linked.add(e.target);
  }
  const orphans = server.nodes.filter((n) => !linked.has(n.path)).length;
  expect(orphans).toBeGreaterThan(0);
  await expect(help).toContainText(`${orphans} notes have no links`);
  // Orphans are always drawn as tiny grey dots (D113); the Orphans chip only rings them.
  await expect(page.locator('svg.g circle.ndot')).toHaveCount(server.nodes.length);
  await expect(page.locator('svg.g circle.ndot.ring')).toHaveCount(0);
  await help.getByRole('button', { name: 'Orphans' }).click();
  await expect(page.locator('svg.g circle.ndot.ring')).toHaveCount(orphans);
  await help.getByRole('button', { name: 'Orphans' }).click();
  await expect(page.locator('svg.g circle.ndot.ring')).toHaveCount(0);

  // A fresh note, with the meaning index faked to suggest the weekend workshop.
  const title = syntheticTitle('Graph suggestion');
  await captureNote(page, { title, text: 'A note with one idea.' });
  await goTo(page, 'Graph');
  await page.getByRole('button', { name: 'Suggested links' }).click();
  await listView(page, true);
  await row(page, title).getByRole('button', { name: title }).click();
  const card = page.getByRole('region', { name: 'Selected note' });
  await expect(card).toContainText('Could link to');
  const add = card.getByRole('button', { name: /^Add \[\[Weekend workshop\]\] to the end of/ });
  await expect(add).toBeVisible();

  // The dashed amber edge is the suggestion.
  await listView(page, false);
  await expect(page.locator('svg.g line.edge.sug')).toHaveCount(1);
  await listView(page, true);
  await add.click();
  await expect(
    page.getByRole('status').filter({ hasText: 'Added [[Weekend workshop]] to the note' }),
  ).toBeVisible();
  // The link is a real edit: it lands on the server and in the note's link count.
  await expect
    .poll(
      async () => {
        const notes = (await (await page.request.get('/api/notes?limit=1000')).json()) as {
          notes: { path: string; title: string }[];
        };
        const found = notes.notes.find((n) => n.title === title);
        if (!found) return '';
        const res = await page.request.get(
          `/api/notes/${encodeURIComponent(found.path).replace(/%2F/g, '/')}`,
        );
        if (!res.ok()) return '';
        return ((await res.json()) as { content: string }).content;
      },
      { timeout: 15_000 },
    )
    .toContain('[[Weekend workshop]]');

  // Now that it is a real link, it is no longer a suggestion.
  await expect(card).not.toContainText('Could link to');
  await expect(card).toContainText('1 links out');
  await listView(page, true);
  await expect(row(page, title).locator('td').nth(1)).toHaveText('1');
});
