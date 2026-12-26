/**
 * Cluster looks for the graph (S7, D107; retuned in D108 after she saw the real vault): notes are grouped
 * by the top two levels of their folder — `Journal/2026`, `Journal/2025`, `Journal/2024`, `Inbox` — each
 * cluster getting one colour from the estate palette, in sorted order so a vault always draws the same
 * way. Every note is a circle; colour alone names the cluster.
 */

/**
 * The cluster a note belongs to: its folder's first two segments (`Journal/2024/3 - March` is
 * `Journal/2024`), so month folders under a year are one colour instead of twenty.
 */
export function clusterOf(folder: string): string {
  if (folder === '') return '';
  return folder.split('/').slice(0, 2).join('/');
}

// Amber, green, blue, rose, yellow, violet, stone, teal, clay: the estate palette the mockups draw in.
const COLORS = [
  '#d9a066',
  '#9bb88f',
  '#8fb4d4',
  '#e6a1a1',
  '#e3cf7a',
  '#c9a3d0',
  '#a39a8b',
  '#8fc1b5',
  '#c98f7a',
];

export interface ClusterStyle {
  color: string;
}

export function clusterStyles(clusters: readonly string[]): Map<string, ClusterStyle> {
  const sorted = [...new Set(clusters)].sort((a, b) => (a < b ? -1 : a > b ? 1 : 0));
  const out = new Map<string, ClusterStyle>();
  sorted.forEach((cluster, i) => {
    out.set(cluster, { color: COLORS[i % COLORS.length] });
  });
  return out;
}

/** A node's radius in CSS pixels on screen, whatever the zoom: small dots that grow with degree (D108). */
export function dotRadius(degree: number, orphan = false, local = false): number {
  if (orphan) return 1.7;
  const base = local ? 4.5 : 2.4;
  const growth = local ? 1.5 : 1.05;
  return Math.min(base + Math.sqrt(degree) * growth, local ? 11 : 8.5);
}

/** How big a note's hit area is (CSS pixels): comfortable around the dot without swallowing neighbours. */
export function hitRadius(radiusPx: number): number {
  return Math.max(radiusPx + 4, 7);
}
