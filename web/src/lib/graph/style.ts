/**
 * Folder looks for the graph (S7, D107): each folder gets a colour and a shape, assigned by the folder's
 * place in the sorted list so a vault always draws the same way. The colours are the mockup's estate set;
 * the shapes are the mockup's node shapes.
 */
export type NodeShape = 'circle' | 'square' | 'diamond' | 'tri' | 'pent' | 'hex';

export interface FolderStyle {
  color: string;
  shape: NodeShape;
}

// Amber, green, blue, rose, yellow, violet, stone: the palette the mockups draw folders in.
const COLORS = ['#d9a066', '#9bb88f', '#8fb4d4', '#e6a1a1', '#e3cf7a', '#c9a3d0', '#a39a8b'];
const SHAPES: NodeShape[] = ['circle', 'square', 'diamond', 'tri', 'pent', 'hex'];

export function folderStyles(folders: readonly string[]): Map<string, FolderStyle> {
  const sorted = [...new Set(folders)].sort((a, b) => (a < b ? -1 : a > b ? 1 : 0));
  const out = new Map<string, FolderStyle>();
  sorted.forEach((folder, i) => {
    out.set(folder, { color: COLORS[i % COLORS.length], shape: SHAPES[i % SHAPES.length] });
  });
  return out;
}

/** The SVG path for a node of this shape and radius, centred on the origin (the mockup's geometry). */
export function shapePath(shape: NodeShape, r: number): string {
  const f = (n: number) => Number(n.toFixed(2));
  switch (shape) {
    case 'circle':
      return `M${f(-r)} 0a${f(r)} ${f(r)} 0 1 0 ${f(2 * r)} 0a${f(r)} ${f(r)} 0 1 0 ${f(-2 * r)} 0z`;
    case 'square':
      return `M${f(-r)} ${f(-r)}h${f(2 * r)}v${f(2 * r)}h${f(-2 * r)}z`;
    case 'diamond':
      return `M0 ${f(-r * 1.3)}L${f(r * 1.3)} 0L0 ${f(r * 1.3)}L${f(-r * 1.3)} 0z`;
    case 'tri':
      return `M0 ${f(-r * 1.25)}L${f(r * 1.2)} ${f(r * 0.9)}L${f(-r * 1.2)} ${f(r * 0.9)}z`;
    case 'pent': {
      const q = [0, 1, 2, 3, 4].map(
        (i) =>
          `${f(Math.cos((Math.PI * 2 * i) / 5 - Math.PI / 2) * r * 1.2)} ${f(Math.sin((Math.PI * 2 * i) / 5 - Math.PI / 2) * r * 1.2)}`,
      );
      return `M${q.join('L')}z`;
    }
    case 'hex': {
      const q = [0, 1, 2, 3, 4, 5].map(
        (i) =>
          `${f(Math.cos((Math.PI / 3) * i) * r * 1.15)} ${f(Math.sin((Math.PI / 3) * i) * r * 1.15)}`,
      );
      return `M${q.join('L')}z`;
    }
  }
}

/** Node radius grows with the number of links, as the mockup draws it. */
export function nodeRadius(degree: number): number {
  return 6 + Math.sqrt(degree) * 2.3;
}
