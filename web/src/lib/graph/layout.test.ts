import { describe, expect, it } from 'vitest';

import type { GraphNode } from './build';
import { layoutGraph, VIEW_H, VIEW_W } from './layout';

function node(path: string, folder: string): GraphNode {
  return { path, title: path.split('/').pop() ?? path, folder, tags: [] };
}

const nodes: GraphNode[] = [
  node('Notes/Alpha.md', 'Notes'),
  node('Notes/Beta.md', 'Notes'),
  node('Projects/Weekend.md', 'Projects'),
  node('Projects/Garden.md', 'Projects'),
  node('Journal/2026/2026-12-19.md', 'Journal/2026'),
  node('People/Maya Chen.md', 'People'),
];
const links = [
  { source: 'Notes/Alpha.md', target: 'Notes/Beta.md' },
  { source: 'Notes/Alpha.md', target: 'Projects/Weekend.md' },
  { source: 'Projects/Weekend.md', target: 'People/Maya Chen.md' },
  { source: 'Projects/Garden.md', target: 'Journal/2026/2026-12-19.md' },
];

function rounded(points: Map<string, { x: number; y: number }>): Record<string, [number, number]> {
  return Object.fromEntries(
    [...points.entries()]
      .sort(([a], [b]) => a.localeCompare(b))
      .map(([id, p]) => [id, [Number(p.x.toFixed(2)), Number(p.y.toFixed(2))]]),
  );
}

describe('layoutGraph', () => {
  it('happy: the same input gives identical coordinates', () => {
    const a = layoutGraph(nodes, links);
    const b = layoutGraph(nodes, links);
    expect(rounded(a)).toEqual(rounded(b));
  });

  it('happy: the layout is a snapshot of the shared force numbers', () => {
    expect(rounded(layoutGraph(nodes, links))).toMatchSnapshot();
  });

  it('happy: node and link order in the input do not change the layout', () => {
    const shuffledNodes = [...nodes].reverse();
    const shuffledLinks = [...links].reverse().map((l) => ({ source: l.target, target: l.source }));
    expect(rounded(layoutGraph(shuffledNodes, shuffledLinks))).toEqual(
      rounded(layoutGraph(nodes, links)),
    );
  });

  it('happy: every point lands inside the view box and is finite', () => {
    const pts = layoutGraph(nodes, links);
    expect(pts.size).toBe(nodes.length);
    for (const p of pts.values()) {
      expect(Number.isFinite(p.x)).toBe(true);
      expect(Number.isFinite(p.y)).toBe(true);
      expect(p.x).toBeGreaterThanOrEqual(0);
      expect(p.x).toBeLessThanOrEqual(VIEW_W);
      expect(p.y).toBeGreaterThanOrEqual(0);
      expect(p.y).toBeLessThanOrEqual(VIEW_H);
    }
  });

  it('happy: a same-folder link sits closer than a cross-folder one', () => {
    const pts = layoutGraph(
      [
        node('A/One.md', 'A'),
        node('A/Two.md', 'A'),
        node('B/Three.md', 'B'),
        node('B/Four.md', 'B'),
      ],
      [
        { source: 'A/One.md', target: 'A/Two.md' },
        { source: 'B/Three.md', target: 'B/Four.md' },
        // tie the two pairs into one component so the fit scale is shared
        { source: 'A/Two.md', target: 'B/Three.md' },
      ],
    );
    const dist = (a: string, b: string) =>
      Math.hypot(pts.get(a)!.x - pts.get(b)!.x, pts.get(a)!.y - pts.get(b)!.y);
    expect(dist('A/One.md', 'A/Two.md')).toBeLessThan(dist('B/Three.md', 'B/Four.md'));
  });

  it('sad: one note sits in the middle alone', () => {
    const pts = layoutGraph([node('Solo.md', '')], []);
    expect(pts.get('Solo.md')).toEqual({ x: VIEW_W / 2, y: VIEW_H / 2 });
  });

  it('sad: no notes lays out nothing', () => {
    expect(layoutGraph([], []).size).toBe(0);
  });

  it('bad: a link to an unknown node is ignored', () => {
    const pts = layoutGraph([node('A.md', '')], [{ source: 'A.md', target: 'Ghost.md' }]);
    expect([...pts.keys()]).toEqual(['A.md']);
  });
});
