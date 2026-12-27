// S7 layout budget measurement (docs/BUILD.md §S7 "Done when: layout of the real vault within the agreed
// budget — measure and record"; the numbers are recorded in docs/BUILD.md §S7 and D107). Builds synthetic
// graphs at the real vault's shape (1,200 notes, 959 resolved links, 468 with no links, five folders, ~8%
// of links crossing a folder) and at BUILD's 2,100-node budget example, runs the shared d3-force layout
// and prints milliseconds only. No note content ever exists here: titles are "Note NNNN".
//
// Usage: node scripts/measure-graph.mjs   (Node strips the types of web/src/lib/graph/layout.ts)
import { layoutGraph, TICKS } from '../web/src/lib/graph/layout.ts';
import { clusterOf } from '../web/src/lib/graph/style.ts';

/** Deterministic LCG so a rerun measures the same corpus. */
let seed = 0x5eed;
function rand() {
  seed = (Math.imul(1664525, seed) + 1013904223) >>> 0;
  return seed / 0x100000000;
}

/** Folders at the real vault's proportions: [folder, notes] (the real vault's 1,200 notes). */
const FOLDERS = [
  ['Journal', 814],
  ['Journal/2026 Autumn', 266],
  ['Journal/2025 Autumn', 85],
  ['Journal/Trans', 31],
  ['Inbox', 4],
];

function corpus(nodes, links, folders) {
  const out = [];
  const total = folders.reduce((sum, [, count]) => sum + count, 0);
  for (const [folder, count] of folders) {
    const scaled = Math.round((count * nodes) / total);
    for (let i = 0; i < scaled && out.length < nodes; i++) {
      out.push({ path: `${folder}/Note ${String(out.length + 1).padStart(4, '0')}`, folder, cluster: clusterOf(folder) });
    }
  }
  while (out.length < nodes) out.push({ path: `Inbox/Note ${String(out.length + 1).padStart(4, '0')}`, folder: 'Inbox', cluster: 'Inbox' });
  const picked = new Set();
  const edges = [];
  while (edges.length < links) {
    const a = Math.floor(rand() * nodes);
    // ~8% of links cross a folder, as 76 of the real vault's 959 links do.
    const cross = rand() < 0.08;
    let b = Math.floor(rand() * nodes);
    if (cross === (out[a].folder === out[b].folder)) b = (b + 1) % nodes;
    if (a === b) continue;
    const [s, t] = a < b ? [a, b] : [b, a];
    const key = `${s}:${t}`;
    if (picked.has(key)) continue;
    picked.add(key);
    edges.push({ source: out[s].path, target: out[t].path });
  }
  return { nodes: out, links: edges };
}

function time(label, nodes, links) {
  const runs = [];
  for (let i = 0; i < 3; i++) {
    const start = performance.now();
    const points = layoutGraph(nodes, links);
    const ms = performance.now() - start;
    if (points.size !== nodes.length) throw new Error('layout dropped a node');
    runs.push(ms);
  }
  runs.sort((a, b) => a - b);
  console.log(
    `${label}: ${nodes.length} notes, ${links.length} links, ${TICKS} ticks — ${runs[1].toFixed(1)} ms (median of 3: ${runs.map((r) => r.toFixed(1)).join(', ')})`,
  );
}

const real = corpus(1200, 959, FOLDERS);
time('real-vault shape', real.nodes, real.links);
const budget = corpus(2100, 1680, FOLDERS);
time('BUILD 2,100-node case', budget.nodes, budget.links);
