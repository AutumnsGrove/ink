/**
 * The note graph, built on the device from the replica (S7, D107): the same link index the backlinks use
 * (D89), resolved with the same resolver, so the graph works offline and matches GET /api/graph.
 *
 * Pure functions only: the replica rows come in, the graph goes out. Nodes are sorted by path; links are
 * undirected pairs over live notes; links to dangling targets, tombstones, `_ink/` files or attachments are
 * not edges, and a note linking to itself connects nothing.
 */
import { folderOf, titleOf } from '../app/paths';
import { noteTags } from '../app/tags';
import { createLinkResolver, type LinkFile } from '../markdown/resolve';
import type { AttachmentRecord, LinkIndexRecord, NoteRecord } from '../sync/types';
import { clusterOf } from './style';

export interface GraphNode {
  path: string;
  title: string;
  folder: string;
  /** The colour group: the folder's top two levels (D108). */
  cluster: string;
  tags: string[];
}

/** One undirected edge between two live notes: `source` sorts before `target`. */
export interface GraphLink {
  source: string;
  target: string;
}

export interface Graph {
  nodes: GraphNode[];
  links: GraphLink[];
  /** path -> the live notes it links to (each once, sorted). */
  out: Record<string, string[]>;
  /** path -> the live notes that link to it (each once, sorted). */
  inn: Record<string, string[]>;
}

const EMPTY: Graph = { nodes: [], links: [], out: {}, inn: {} };

function liveNote(path: string): boolean {
  return !path.startsWith('_ink/');
}

export function buildGraph(
  notes: readonly NoteRecord[],
  index: readonly LinkIndexRecord[],
  attachments: readonly AttachmentRecord[],
): Graph {
  const liveAll = notes.filter((n) => !n.deleted);
  const live = liveAll.filter((n) => liveNote(n.path));
  if (live.length === 0) return { nodes: [], links: [], out: {}, inn: {} };
  const byPath = new Map(index.map((r) => [r.path, r]));
  const nodes: GraphNode[] = live
    .map((n) => ({
      path: n.path,
      title: titleOf(n.path),
      folder: folderOf(n.path),
      cluster: clusterOf(folderOf(n.path)),
      tags: n.hasBody === false ? (n.tags ?? []) : noteTags(n.content),
    }))
    .sort((a, b) => (a.path < b.path ? -1 : a.path > b.path ? 1 : 0));
  const livePaths = new Set(nodes.map((n) => n.path));

  // The resolver sees every live file, notes (including `_ink/`, so a bare name resolves where the
  // server's resolver sends it) and attachments — then `_ink/` nodes and any edge touching them drop out
  // (D107, pi-review on #56).
  const files: LinkFile[] = [];
  for (const n of liveAll)
    files.push({ path: n.path, kind: 'note', aliases: byPath.get(n.path)?.aliases ?? [] });
  for (const a of attachments) if (!a.deleted) files.push({ path: a.path, kind: 'attachment' });
  const resolver = createLinkResolver(files);

  const out: Record<string, string[]> = {};
  const inn: Record<string, string[]> = {};
  for (const n of nodes) {
    out[n.path] = [];
    inn[n.path] = [];
  }
  const pairs = new Set<string>();
  const links: GraphLink[] = [];
  for (const n of nodes) {
    for (const l of byPath.get(n.path)?.links ?? []) {
      const target = resolver.resolve(n.path, l.dst_raw);
      if (target === undefined || target === n.path || !livePaths.has(target)) continue;
      if (!out[n.path].includes(target)) out[n.path].push(target);
      if (!inn[target].includes(n.path)) inn[target].push(n.path);
      const [source, end] = n.path < target ? [n.path, target] : [target, n.path];
      const key = `${source}\u0000${end}`;
      if (pairs.has(key)) continue;
      pairs.add(key);
      links.push({ source, target: end });
    }
  }
  for (const n of nodes) {
    out[n.path].sort();
    inn[n.path].sort();
  }
  links.sort((a, b) =>
    a.source === b.source ? (a.target < b.target ? -1 : 1) : a.source < b.source ? -1 : 1,
  );
  return { nodes, links, out, inn };
}

/** Notes with no link either way (the Orphans toggle rings these). */
export function orphans(graph: Graph): string[] {
  return graph.nodes
    .filter((n) => graph.out[n.path].length === 0 && graph.inn[n.path].length === 0)
    .map((n) => n.path);
}

/** The anchor's neighbourhood: the note, the notes one hop from it, and the links among them (D107). */
export function localGraph(graph: Graph, anchor: string, hops = 1): Graph {
  const start = graph.nodes.find((n) => n.path === anchor);
  if (!start) return { nodes: [], links: [], out: {}, inn: {} };
  const keep = new Set<string>([anchor]);
  let frontier = [anchor];
  for (let hop = 0; hop < hops; hop++) {
    const next: string[] = [];
    for (const path of frontier) {
      for (const other of [...graph.out[path], ...graph.inn[path]]) {
        if (keep.has(other)) continue;
        keep.add(other);
        next.push(other);
      }
    }
    frontier = next;
  }
  const nodes = graph.nodes.filter((n) => keep.has(n.path));
  const links = graph.links.filter((l) => keep.has(l.source) && keep.has(l.target));
  const out: Record<string, string[]> = {};
  const inn: Record<string, string[]> = {};
  for (const n of nodes) {
    out[n.path] = graph.out[n.path].filter((p) => keep.has(p));
    inn[n.path] = graph.inn[n.path].filter((p) => keep.has(p));
  }
  return { nodes, links, out, inn };
}

export { EMPTY as EMPTY_GRAPH };
