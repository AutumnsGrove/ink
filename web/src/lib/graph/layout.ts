/**
 * The force layout shared by the whole vault and a note's local graph (S7, D107): d3-force over the sorted
 * nodes, the numbers Polaris's constellation settled on — same-folder links strong and short (0.6 / 70),
 * cross-folder weak and long (0.15 / 170), charge -90, collide 26, 300 ticks — with a fixed seed, so the
 * same graph always draws the same picture (the snapshot test pins it).
 *
 * Runs to completion before anything is drawn: no animation loop, so reduced motion needs nothing extra.
 */
import {
  forceCollide,
  forceLink,
  forceManyBody,
  forceSimulation,
  forceX,
  forceY,
  type SimulationLinkDatum,
  type SimulationNodeDatum,
} from 'd3-force';

import type { GraphLink, GraphNode } from './build';

export const VIEW_W = 1000;
export const VIEW_H = 640;
export const TICKS = 300;
const PAD = 48;

export interface GraphPoint {
  x: number;
  y: number;
}

interface SimNode extends SimulationNodeDatum {
  id: string;
  folder: string;
}

interface SimLink extends SimulationLinkDatum<SimNode> {
  cross: boolean;
}

/** A fixed linear congruential source (Numerical Recipes constants), so no layout ever reads Math.random. */
function lcg(seed: number): () => number {
  let s = seed >>> 0;
  return () => {
    s = (Math.imul(1664525, s) + 1013904223) >>> 0;
    return s / 0x100000000;
  };
}

/** One position per node path. Unknown link ends are ignored; empty input lays out nothing. */
export function layoutGraph(
  nodes: readonly Pick<GraphNode, 'path' | 'folder'>[],
  links: readonly GraphLink[],
): Map<string, GraphPoint> {
  const pts = new Map<string, GraphPoint>();
  const sorted = [...nodes].sort((a, b) => (a.path < b.path ? -1 : a.path > b.path ? 1 : 0));
  if (sorted.length === 0) return pts;
  const simNodes: SimNode[] = sorted.map((n, i) => ({
    id: n.path,
    folder: n.folder,
    // A deterministic phyllotaxis spiral: the spread the first ticks start from.
    x: Math.cos(i * 2.399) * (40 + 18 * Math.sqrt(i)),
    y: Math.sin(i * 2.399) * (40 + 18 * Math.sqrt(i)),
    vx: 0,
    vy: 0,
  }));
  const folders = new Map(simNodes.map((n) => [n.id, n.folder]));
  // Sorted pairs, so the simulation walks its links in the same order however the input arrived.
  const simLinks: SimLink[] = links
    .map((l) => (l.source <= l.target ? l : { source: l.target, target: l.source }))
    .filter((l) => folders.has(l.source) && folders.has(l.target) && l.source !== l.target)
    .sort((a, b) =>
      a.source === b.source ? (a.target < b.target ? -1 : 1) : a.source < b.source ? -1 : 1,
    )
    .map((l) => ({
      source: l.source,
      target: l.target,
      cross: folders.get(l.source) !== folders.get(l.target),
    }));
  const sim = forceSimulation<SimNode>(simNodes)
    .randomSource(lcg(0x1ee7))
    .force(
      'link',
      forceLink<SimNode, SimLink>(simLinks)
        .id((d) => d.id)
        .distance((l) => (l.cross ? 170 : 70))
        .strength((l) => (l.cross ? 0.15 : 0.6)),
    )
    .force('charge', forceManyBody<SimNode>().strength(-90))
    .force('collide', forceCollide<SimNode>(26))
    // A light pull to the middle keeps disconnected islands from drifting apart.
    .force('x', forceX<SimNode>(0).strength(0.02))
    .force('y', forceY<SimNode>(0).strength(0.02))
    .stop();
  for (let i = 0; i < TICKS; i++) sim.tick();
  sim.stop();
  fit(simNodes, pts);
  return pts;
}

/** Shrinks the finished layout to sit inside the view box (never enlarges) and centres it. */
function fit(simNodes: readonly SimNode[], pts: Map<string, GraphPoint>): void {
  let x0 = Infinity;
  let x1 = -Infinity;
  let y0 = Infinity;
  let y1 = -Infinity;
  for (const n of simNodes) {
    const x = n.x ?? 0;
    const y = n.y ?? 0;
    x0 = Math.min(x0, x);
    x1 = Math.max(x1, x);
    y0 = Math.min(y0, y);
    y1 = Math.max(y1, y);
  }
  const dx = x1 - x0;
  const dy = y1 - y0;
  let scale = 1;
  if (dx > 0) scale = Math.min(scale, (VIEW_W - 2 * PAD) / dx);
  if (dy > 0) scale = Math.min(scale, (VIEW_H - 2 * PAD) / dy);
  const cx = (x0 + x1) / 2;
  const cy = (y0 + y1) / 2;
  for (const n of simNodes) {
    const x = ((n.x ?? 0) - cx) * scale + VIEW_W / 2;
    const y = ((n.y ?? 0) - cy) * scale + VIEW_H / 2;
    pts.set(n.id, { x: Number(x.toFixed(3)), y: Number(y.toFixed(3)) });
  }
}
