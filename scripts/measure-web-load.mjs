// Web app load timings against a throwaway synthetic vault at the real vault's scale. Prints numbers only.
//
// Usage: make web build && node scripts/measure-web-load.mjs [runs]
import { spawn, spawnSync } from 'node:child_process';
import { mkdtempSync, mkdirSync, writeFileSync, rmSync } from 'node:fs';
import { createServer, request as httpRequest } from 'node:http';
import { createRequire } from 'node:module';
import { tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const repo = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const require = createRequire(join(repo, 'web', 'package.json'));
const { chromium, webkit, devices } = require('@playwright/test');

const NOTES = 2700;
const runs = Number(process.argv[2] ?? 5);
const port = 8978;
const host = `127.0.0.1:${port}`;
const owner = 'measure@example.test';

let seed = 0x1d07;
const rand = () => (seed = (seed * 1664525 + 1013904223) >>> 0) / 0x100000000;
const pick = (list) => list[Math.floor(rand() * list.length)];
const syllables = ['ka', 'lo', 'mi', 'ren', 'tu', 'sa', 'vel', 'no', 'pri', 'dan', 'esh', 'ol'];
const words = Array.from({ length: 6000 }, () => `${pick(syllables)}${pick(syllables)}${pick(syllables)}`);

const work = mkdtempSync(join(tmpdir(), 'ink-load-'));
const vault = join(work, 'data', 'vault');
mkdirSync(join(work, 'updates'), { recursive: true });
let total = 0;
for (let i = 0; i < NOTES; i++) {
  const r = rand();
  const size = r < 0.012 ? 110_000 + rand() * 80_000 : r < 0.15 ? 14_000 + rand() * 20_000 : 1_500 + rand() * 9_000;
  let text = `---\ntags: [${pick(words)}]\n---\n\n# Synthetic note ${i}\n\n`;
  while (text.length < size) {
    const line = Array.from({ length: 14 }, () => pick(words)).join(' ');
    const extra = rand();
    if (extra < 0.08) text += `## ${line}\n\n`;
    else if (extra < 0.12) text += `${line} #${pick(words)}\n\n`;
    else if (extra < 0.16) text += `${line} [[Synthetic note ${Math.floor(rand() * NOTES)}]]\n\n`;
    else text += `${line}\n\n`;
  }
  const folder = i % 13 === 0 ? 'Inbox' : i % 5 === 0 ? 'Saved' : `Journal/${2020 + (i % 7)}`;
  const path = join(vault, folder, `Synthetic note ${i}.md`);
  mkdirSync(dirname(path), { recursive: true });
  writeFileSync(path, text);
  total += text.length;
}

const backendHost = `127.0.0.1:${port + 1000}`;
const env = {
  ...process.env,
  INK_ADDR: backendHost,
  INK_DATA_DIR: join(work, 'data'),
  INK_UPDATE_DIR: join(work, 'updates'),
  INK_OWNER_LOGIN: owner,
  INK_ALLOWED_HOSTS: host,
  INK_ALLOWED_ORIGINS: `http://${host}`,
};
const bin = join(repo, 'bin', 'ink');
if (spawnSync(bin, ['reindex'], { env, stdio: 'ignore' }).status !== 0) throw new Error('reindex failed');
const server = spawn(bin, ['serve'], { env, stdio: 'ignore' });
const proxy = createServer((req, res) => {
  const headers = { ...req.headers, 'tailscale-user-login': owner };
  const up = httpRequest(
    { host: '127.0.0.1', port: port + 1000, method: req.method, path: req.url, headers },
    (r) => {
      res.writeHead(r.statusCode ?? 502, r.headers);
      r.pipe(res);
    },
  );
  up.on('error', () => res.destroy());
  req.pipe(up);
});
proxy.listen(port, '127.0.0.1');

// Records when the list first renders, when boot settles, and how long the main thread was blocked.
const probe = () => {
  window.__load = { shown: 0, ready: 0, blocked: 0 };
  new MutationObserver(() => {
    const app = document.querySelector('.app[data-ready]');
    if (!app) return;
    window.__load.shown ||= performance.now();
    if (app.dataset.ready === 'true') window.__load.ready ||= performance.now();
  }).observe(document, { subtree: true, childList: true, attributes: true });
  if (PerformanceObserver.supportedEntryTypes.includes('longtask')) {
    new PerformanceObserver((list) => {
      for (const e of list.getEntries()) window.__load.blocked += e.duration;
    }).observe({ type: 'longtask', buffered: true });
  }
};
const median = (list) => [...list].sort((a, b) => a - b)[Math.floor(list.length / 2)];
const ms = (value) => `${Math.round(value)} ms`;

try {
  console.log(`synthetic vault: ${NOTES} notes, ${Math.round(total / 1e6)} MB`);
  for (const [name, engine, options] of [
    ['desktop chromium', chromium, { viewport: { width: 1280, height: 800 } }],
    ['desktop webkit', webkit, { viewport: { width: 1280, height: 800 } }],
    ['phone webkit', webkit, devices['iPhone 13']],
  ]) {
    const browser = await engine.launch();
    const context = await browser.newContext(options);
    await context.addInitScript(probe);
    const page = await context.newPage();
    await page.goto(`http://${host}/`);
    await page.waitForFunction(() => window.__load.ready > 0, null, { timeout: 600_000 });
    const first = await page.evaluate(() => window.__load.ready);
    await page.waitForTimeout(5_000);

    const shown = [];
    const ready = [];
    const blocked = [];
    for (let i = 0; i < runs; i++) {
      await page.reload();
      await page.waitForFunction(() => window.__load.ready > 0, null, { timeout: 120_000 });
      await page.waitForTimeout(1_000);
      const load = await page.evaluate(() => window.__load);
      shown.push(load.shown);
      ready.push(load.ready);
      blocked.push(load.blocked);
    }
    // One sync pass that finds nothing new, as the 30 s poll does.
    const idle = await page.evaluate(async () => {
      const before = window.__load.blocked;
      let last = performance.now();
      let worst = 0;
      const timer = setInterval(() => {
        worst = Math.max(worst, performance.now() - last);
        last = performance.now();
      }, 4);
      window.dispatchEvent(new Event('online'));
      await new Promise((r) => setTimeout(r, 6_000));
      clearInterval(timer);
      return { worst, blocked: window.__load.blocked - before };
    });
    console.log(
      `${name.padEnd(17)} first sync ${ms(first)} | reload: list shown ${ms(median(shown))}, settled ${ms(median(ready))}` +
        (engine === chromium ? `, blocked ${ms(median(blocked))}` : '') +
        ` | idle sync: longest stall ${ms(idle.worst)}`,
    );
    await browser.close();
  }
} finally {
  proxy.close();
  server.kill('SIGTERM');
  rmSync(work, { recursive: true, force: true });
}
