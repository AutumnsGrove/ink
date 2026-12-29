import { expect, test, type Page } from '@playwright/test';

import { goTo, openApp } from './helpers';

// The ask card must never be wider than the phone. The model is stubbed at the browser: what is under
// test is the layout against the longest things the server can send back.
test.use({ serviceWorkers: 'block' });

const model = 'synthetic-vendor/synthetic-model-v4.1-flash-preview-20261229';
const path = `Journal/2026/a-very-long-synthetic-folder-name/${'synthetic-note-'.repeat(6)}.md`;

async function stubAsk(page: Page): Promise<void> {
  await page.route('**/api/ask', (route) =>
    route.fulfill({
      json:
        route.request().method() === 'GET'
          ? { available: true }
          : { answer: 'A synthetic answer about synthetic notes.', sources: [path], model },
    }),
  );
}

/** How far anything on the search screen reaches past the right edge of the viewport, in pixels. */
function overflow(page: Page): Promise<number> {
  return page.getByRole('region', { name: 'Search' }).evaluate((screen) => {
    const rights = [
      screen,
      ...screen.querySelectorAll('h1, .searchbar, .ask, .ask-row, .source'),
    ].map((el) => el.getBoundingClientRect().right);
    return Math.ceil(Math.max(...rights) - document.documentElement.clientWidth);
  });
}

test('the ask card fits the screen with a long model id and a long source path', async ({
  page,
}) => {
  await stubAsk(page);
  await openApp(page);
  await goTo(page, 'Search');
  const box = page.getByRole('textbox', { name: 'Ask your notes' });
  await box.fill('What did I write?');
  await box.press('Enter');
  await expect(page.getByRole('article', { name: 'Answer' })).toBeVisible();
  expect(await overflow(page)).toBeLessThanOrEqual(0);
  // Fitting is not enough: neither half of the source row may be squeezed out of sight.
  for (const part of ['.source-title', '.source-path']) {
    const size = await page.locator(part).boundingBox();
    expect(size?.width ?? 0, part).toBeGreaterThan(60);
  }
});
