/**
 * The force layout shared by the whole vault and a note's local graph (S7, D107; retuned in D113 after
 * she saw the real vault): d3-force over the sorted nodes with a fixed seed, so the same graph always
 * draws the same picture (the snapshot test pins it).
 *
 * Positions stay in force units and are only centred on the origin; the screen fits them to the canvas
 * by zoom transform and draws dots and labels at screen sizes (D113). Each cluster (`cluster`, the
 * folder's top two levels) has an anchor on a ring (radius 620, sorted order, top first), and every
 * note is pulled lightly toward its cluster's anchor, so clusters read as separate colour regions
 * instead of one mixed ball. Same-cluster links pull (0.55 / 45), cross-cluster links barely (0.03 /
 * 250); linked notes carry the charge (-85); notes with no links at all (593 of the real vault's 1,200)
 * sit in a quiet field at -12 instead of a ring pushed out by everyone else. No collide pass: dots are
 * a few pixels on screen, so overlap in force units means nothing.
 *
 * Tuned for the measured budget (scripts/measure-graph.mjs, D107/D113): 150 ticks with alphaDecay raised
 * so the cooling reaches d3's alphaMin in 150 instead of 300 (the same temperature schedule, half the
 * cost) and forceManyBody at theta 1.5. Runs to completion before anything is drawn: no animation loop,
 * so reduced motion needs nothing extra.
 */
import {
  forceLink,
  forceManyBody,
  forceSimulation,
  forceX,
  forceY,
  type SimulationLinkDatum,
  type SimulationNodeDatum,
} from 'd3-force';

import type { GraphLink } from './build';

export const VIEW_W = 1000;
export const VIEW_H = 640;
/** Force ticks (half of d3's default 300, with alphaDecay doubled to match). */
export const TICKS = 150;
/** Barnes-Hut approximation angle for forceManyBody (d3's default 0.9; 1.5 measured 3x faster). */
const THETA = 1.5;

export interface GraphPoint {
  x: number;
  y: number;
}

interface SimNode extends SimulationNodeDatum {
  id: string;
  cluster: string;
  orphan: boolean;
}

interface SimLink extends SimulationLinkDatum<SimNode> {
  cross: boolean;
}

/** Radius of the ring the cluster anchors sit on, in force units. */
export const RING = 620;

/** One anchor per cluster, de-duplicated and sorted by name around the ring, first at the top. */
export function clusterAnchors(clusters: readonly string[]): Map<string, GraphPoint> {
  const sorted = [...new Set(clusters)].sort((a, b) => (a < b ? -1 : a > b ? 1 : 0));
  const out = new Map<string, GraphPoint>();
  sorted.forEach((cluster, i) => {
    const angle = (i / sorted.length) * Math.PI * 2 - Math.PI / 2;
    out.set(cluster, { x: Math.cos(angle) * RING, y: Math.sin(angle) * RING });
  });
  return out;
}

/** A fixed linear congruential source (Numerical Recipes constants), so no layout ever reads Math.random. */
function lcg(seed: number): () => number {
  let s = seed >>> 0;
  return () => {
    s = (Math.imul(1664525, s) + 1013904223) >>> 0;
    return s / 0x100000000;
  };
}

/** One position per node path, centred on the origin in force units. Unknown link ends are ignored. */
export function layoutGraph(
  nodes: readonly { path: string; cluster: string }[],
  links: readonly GraphLink[],
): Map<string, GraphPoint> {
  const pts = new Map<string, GraphPoint>();
  const sorted = [...nodes].sort((a, b) => (a.path < b.path ? -1 : a.path > b.path ? 1 : 0));
  if (sorted.length === 0) return pts;
  const linked = new Set<string>();
  for (const l of links) {
    linked.add(l.source);
    linked.add(l.target);
  }
  const simNodes: SimNode[] = sorted.map((n, i) => ({
    id: n.path,
    cluster: n.cluster,
    orphan: !linked.has(n.path),
    // A deterministic phyllotaxis spiral: the spread the first ticks start from.
    x: Math.cos(i * 2.399) * (40 + 18 * Math.sqrt(i)),
    y: Math.sin(i * 2.399) * (40 + 18 * Math.sqrt(i)),
    vx: 0,
    vy: 0,
  }));
  const clusters = new Map(simNodes.map((n) => [n.id, n.cluster]));
  const anchors = clusterAnchors([...clusters.values()]);
  // Sorted pairs, so the simulation walks its links in the same order however the input arrived.
  const simLinks: SimLink[] = links
    .map((l) => (l.source < l.target ? l : { source: l.target, target: l.source }))
    .filter((l) => clusters.has(l.source) && clusters.has(l.target) && l.source !== l.target)
    .sort((a, b) =>
      a.source === b.source ? (a.target < b.target ? -1 : 1) : a.source < b.source ? -1 : 1,
    )
    .map((l) => ({
      source: l.source,
      target: l.target,
      cross: clusters.get(l.source) !== clusters.get(l.target),
    }));
  const sim = forceSimulation<SimNode>(simNodes)
    .randomSource(lcg(0x1ee7))
    // d3's default alphaDecay reaches alphaMin 0.001 at about 300 ticks; this reaches it in TICKS.
    .alphaDecay(1 - Math.pow(0.001, 1 / TICKS))
    .force(
      'link',
      forceLink<SimNode, SimLink>(simLinks)
        .id((d) => d.id)
        .distance((l) => (l.cross ? 250 : 45))
        .strength((l) => (l.cross ? 0.03 : 0.55)),
    )
    .force(
      'charge',
      forceManyBody<SimNode>()
        .strength((d) => (d.orphan ? -12 : -85))
        .theta(THETA),
    )
    // Each note is pulled lightly to its cluster's anchor on the ring, so clusters read as regions.
    .force('x', forceX<SimNode>((d) => anchors.get(d.cluster)?.x ?? 0).strength(0.1))
    .force('y', forceY<SimNode>((d) => anchors.get(d.cluster)?.y ?? 0).strength(0.1))
    .stop();
  for (let i = 0; i < TICKS; i++) sim.tick();
  sim.stop();
  centre(simNodes, pts);
  return pts;
}

/** Moves the finished layout so its bounding box is centred on the origin. */
function centre(simNodes: readonly SimNode[], pts: Map<string, GraphPoint>): void {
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
  const cx = (x0 + x1) / 2;
  const cy = (y0 + y1) / 2;
  for (const n of simNodes) {
    pts.set(n.id, {
      x: Number(((n.x ?? 0) - cx).toFixed(3)),
      y: Number(((n.y ?? 0) - cy).toFixed(3)),
    });
  }
}
