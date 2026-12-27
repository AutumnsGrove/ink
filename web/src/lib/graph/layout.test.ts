import { describe, expect, it } from 'vitest';

import type { GraphLink } from './build';
import { clusterAnchors, layoutGraph, RING, VIEW_H, VIEW_W } from './layout';

interface TestNode {
  path: string;
  cluster: string;
}

function node(path: string, cluster: string): TestNode {
  return { path, cluster };
}

const nodes: TestNode[] = [
  node('Notes/Alpha.md', 'Notes'),
  node('Notes/Beta.md', 'Notes'),
  node('Projects/Weekend.md', 'Projects'),
  node('Projects/Garden.md', 'Projects'),
  node('Journal/2026/2026-12-19.md', 'Journal/2026'),
  node('People/Maya Chen.md', 'People'),
];
const links: GraphLink[] = [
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

describe('clusterAnchors', () => {
  it('happy: one anchor per cluster, de-duplicated and evenly spaced with the first at the top', () => {
    const anchors = clusterAnchors([
      'Journal/2025',
      'Inbox',
      'Journal/2025',
      'People',
      'Inbox',
      'Journal/2026',
    ]);
    expect([...anchors.keys()]).toEqual(['Inbox', 'Journal/2025', 'Journal/2026', 'People']);
    expect(anchors.get('Inbox')!.x).toBeCloseTo(0, 6);
    expect(anchors.get('Inbox')!.y).toBeCloseTo(-RING, 6);
    // Four anchors: 90° apart, walking from the top; note count never shifts an anchor.
    const angles = [...anchors.values()].map((p) => {
      expect(Math.hypot(p.x, p.y)).toBeCloseTo(RING, 6);
      return Math.atan2(p.y, p.x);
    });
    for (let i = 1; i < angles.length; i++) {
      expect(angles[i] - angles[i - 1]).toBeCloseTo(Math.PI / 2, 6);
    }
  });

  it('sad: one cluster anchors at the top however many notes it holds', () => {
    const anchors = clusterAnchors(['Inbox', 'Inbox', 'Inbox']);
    expect(anchors.size).toBe(1);
    expect(anchors.get('Inbox')!.x).toBeCloseTo(0, 6);
    expect(anchors.get('Inbox')!.y).toBeCloseTo(-RING, 6);
  });
});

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

  it('happy: every point is finite and the picture is centred on the origin', () => {
    const pts = layoutGraph(nodes, links);
    expect(pts.size).toBe(nodes.length);
    const xs = [...pts.values()].map((p) => p.x);
    const ys = [...pts.values()].map((p) => p.y);
    for (const p of pts.values()) {
      expect(Number.isFinite(p.x)).toBe(true);
      expect(Number.isFinite(p.y)).toBe(true);
    }
    expect((Math.min(...xs) + Math.max(...xs)) / 2).toBeCloseTo(0, 2);
    expect((Math.min(...ys) + Math.max(...ys)) / 2).toBeCloseTo(0, 2);
  });

  it('happy: a same-cluster link sits closer than a cross-cluster one', () => {
    const pts = layoutGraph(
      [
        node('A/One.md', 'A/One'),
        node('A/Two.md', 'A/Two'),
        node('A/Three.md', 'A/One'),
        node('A/Four.md', 'A/Two'),
      ],
      [
        { source: 'A/One.md', target: 'A/Three.md' },
        { source: 'A/Two.md', target: 'A/Four.md' },
        // tie the two clusters together so the fit scale is shared
        { source: 'A/Three.md', target: 'A/Two.md' },
      ],
    );
    const dist = (a: string, b: string) =>
      Math.hypot(pts.get(a)!.x - pts.get(b)!.x, pts.get(a)!.y - pts.get(b)!.y);
    // A same-cluster pair sits closer than a pair across clusters (the cross link is barely felt).
    expect(dist('A/One.md', 'A/Three.md')).toBeLessThan(dist('A/One.md', 'A/Two.md'));
  });

  it('sad: one note sits at the origin alone', () => {
    const pts = layoutGraph([node('Solo.md', '')], []);
    expect(pts.get('Solo.md')).toEqual({ x: 0, y: 0 });
  });

  it('sad: no notes lays out nothing', () => {
    expect(layoutGraph([], []).size).toBe(0);
  });

  it('bad: a link to an unknown node is ignored', () => {
    const pts = layoutGraph([node('A.md', 'A')], [{ source: 'A.md', target: 'Ghost.md' }]);
    expect([...pts.keys()]).toEqual(['A.md']);
  });

  it('bad: nodes survive in one cluster and the view box constants still frame a cloud', () => {
    const pts = layoutGraph(
      [node('A.md', 'A'), node('B.md', 'A'), node('C.md', 'B')],
      [{ source: 'A.md', target: 'B.md' }],
    );
    expect(pts.size).toBe(3);
    expect(VIEW_W).toBeGreaterThan(0);
    expect(VIEW_H).toBeGreaterThan(0);
  });
});
