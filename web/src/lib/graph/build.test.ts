import { describe, expect, it } from 'vitest';

import type { AttachmentRecord, LinkIndexRecord, NoteRecord } from '../sync/types';
import { buildGraph, localGraph, orphans } from './build';

function note(path: string, content = '', extra: Partial<NoteRecord> = {}): NoteRecord {
  return { path, hash: 'h', content, updatedAt: 1, deleted: false, ...extra };
}

function index(path: string, links: string[], aliases: string[] = []): LinkIndexRecord {
  return { path, aliases, links: links.map((dst_raw) => ({ dst_raw, kind: 'wikilink' })) };
}

function attachment(path: string, deleted = false): AttachmentRecord {
  return { path, hash: 'h', size: 1, updatedAt: 1, deleted };
}

describe('buildGraph', () => {
  it('happy: nodes sorted by path, one undirected link per pair, out and in both ways', () => {
    const notes = [
      note('Projects/Weekend.md', 'with [[Alpha]]'),
      note('Notes/Alpha.md', 'points at [[Beta]] and [[Alpha]]'),
      note('Notes/Beta.md', ''),
    ];
    const g = buildGraph(
      notes,
      [index('Projects/Weekend.md', ['Alpha']), index('Notes/Alpha.md', ['Beta', 'Alpha'])],
      [],
    );
    expect(g.nodes.map((n) => n.path)).toEqual([
      'Notes/Alpha.md',
      'Notes/Beta.md',
      'Projects/Weekend.md',
    ]);
    expect(g.nodes[0]).toMatchObject({ title: 'Alpha', folder: 'Notes', cluster: 'Notes' });
    expect(g.links).toEqual([
      { source: 'Notes/Alpha.md', target: 'Notes/Beta.md' },
      { source: 'Notes/Alpha.md', target: 'Projects/Weekend.md' },
    ]);
    expect(g.out['Notes/Alpha.md']).toEqual(['Notes/Beta.md']);
    expect(g.inn['Notes/Beta.md']).toEqual(['Notes/Alpha.md']);
    // nobody links to the weekend yet: it is out only
    expect(g.inn['Projects/Weekend.md']).toEqual([]);
    expect(g.out['Projects/Weekend.md']).toEqual(['Notes/Alpha.md']);
    // a self-link connects nothing and is dropped
    expect(g.out['Notes/Alpha.md']).not.toContain('Notes/Alpha.md');
    expect(g.inn['Notes/Alpha.md']).toEqual(['Projects/Weekend.md']);
  });

  it('happy: two links between the same pair collapse to one edge', () => {
    const notes = [note('A.md', '[[B]]'), note('B.md', '[[A]]')];
    const g = buildGraph(notes, [index('A.md', ['B']), index('B.md', ['A'])], []);
    expect(g.links).toEqual([{ source: 'A.md', target: 'B.md' }]);
    expect(g.out['A.md']).toEqual(['B.md']);
    expect(g.inn['A.md']).toEqual(['B.md']);
  });

  it('happy: tags come from the body when held and from the index row when not', () => {
    const notes = [
      note('Notes/A.md', '---\ntags: [work]\n---\n#tag\n'),
      note('Notes/B.md', '', { hasBody: false, tags: ['daily'] }),
    ];
    const g = buildGraph(notes, [], []);
    expect(g.nodes[0].tags).toEqual(expect.arrayContaining(['work', 'tag']));
    expect(g.nodes[1].tags).toEqual(['daily']);
  });

  it('happy: an alias resolves like the server does', () => {
    const notes = [note('People/Maya Chen.md'), note('Notes/Morning.md', '[[maya]]')];
    const g = buildGraph(notes, [index('Notes/Morning.md', ['maya'])], []);
    // the index carries the alias for the target note
    const withAlias = buildGraph(
      notes,
      [index('People/Maya Chen.md', [], ['maya']), index('Notes/Morning.md', ['maya'])],
      [],
    );
    expect(g.links).toEqual([]);
    expect(withAlias.links).toEqual([
      { source: 'Notes/Morning.md', target: 'People/Maya Chen.md' },
    ]);
  });

  it('bad: a dangling link, a stale index row and a deleted note are dropped', () => {
    const notes = [
      note('A.md', '[[Nowhere]]'),
      note('B.md', '', { deleted: true }),
      note('C.md', '[[A]]'),
    ];
    const g = buildGraph(
      notes,
      [index('A.md', ['Nowhere', 'B']), index('Gone.md', ['A']), index('C.md', ['A'])],
      [],
    );
    expect(g.nodes.map((n) => n.path)).toEqual(['A.md', 'C.md']);
    expect(g.links).toEqual([{ source: 'A.md', target: 'C.md' }]);
    expect(g.out['A.md']).toEqual([]);
  });

  it('happy: notes under a month folder share their year’s cluster (D108)', () => {
    const notes = [
      note('Journal/2024/3 - March/2024-03-02.md', ''),
      note('Journal/2024/5 - May/2024-05-01.md', ''),
      note('Journal/2025/2025-01-01.md', ''),
      note('Inbox/Idea.md', ''),
    ];
    const g = buildGraph(notes, [], []);
    const byPath = new Map(g.nodes.map((n) => [n.path, n]));
    expect(byPath.get('Journal/2024/3 - March/2024-03-02.md')!.cluster).toBe('Journal/2024');
    expect(byPath.get('Journal/2024/5 - May/2024-05-01.md')!.cluster).toBe('Journal/2024');
    expect(byPath.get('Journal/2025/2025-01-01.md')!.cluster).toBe('Journal/2025');
    expect(byPath.get('Inbox/Idea.md')!.cluster).toBe('Inbox');
    // the full folder is still what the card shows
    expect(byPath.get('Journal/2024/3 - March/2024-03-02.md')!.folder).toBe(
      'Journal/2024/3 - March',
    );
  });

  it('bad: _ink/ notes are not part of the graph', () => {
    const notes = [note('_ink/settings.md'), note('A.md', '[[settings]]')];
    const g = buildGraph(notes, [index('A.md', ['settings'])], []);
    expect(g.nodes.map((n) => n.path)).toEqual(['A.md']);
    expect(g.links).toEqual([]);
  });

  it('bad: a bare name that resolves to an attachment is not a note edge', () => {
    // The resolver sees attachments too, as the server's does: the embed resolves to the image, not a note.
    const notes = [note('A.md', '![[shot.png]]'), note('Notes/Link playground.md', '')];
    const g = buildGraph(
      notes,
      [index('A.md', ['shot.png'])],
      [attachment('attachments/shot.png')],
    );
    expect(g.links).toEqual([]);
  });

  it('bad: an _ink/ file shadows a bare name during resolution, as it does on the server', () => {
    // pi-review on #56: the server resolves against every live file, including _ink/, so [[settings]]
    // lands on _ink/settings.md and the edge is dropped. The device must resolve the same way, or it
    // would draw a link the server does not have.
    const notes = [
      note('_ink/settings.md', '---\ntimezone: America/New_York\n---\n'),
      note('journal/sub/settings.md', 'A deeper note with the same name.'),
      note('Inbox/note.md', 'A bare link to [[settings]].'),
    ];
    const g = buildGraph(notes, [index('Inbox/note.md', ['settings'])], []);
    expect(g.nodes.map((n) => n.path)).toEqual(['Inbox/note.md', 'journal/sub/settings.md']);
    expect(g.links).toEqual([]);
    expect(g.out['Inbox/note.md']).toEqual([]);
  });

  it('sad: an empty vault is an empty graph', () => {
    expect(buildGraph([], [], [])).toEqual({ nodes: [], links: [], out: {}, inn: {} });
  });
});

describe('orphans', () => {
  it('happy: a note with no link either way is an orphan', () => {
    const notes = [note('A.md'), note('B.md'), note('Lonely.md')];
    const g = buildGraph(notes, [index('A.md', ['B'])], []);
    expect(orphans(g)).toEqual(['Lonely.md']);
  });
});

describe('localGraph', () => {
  const notes = [note('A.md'), note('B.md'), note('C.md'), note('D.md')];
  const g = buildGraph(
    notes,
    [index('A.md', ['B', 'C']), index('B.md', ['A']), index('C.md', ['B']), index('D.md', ['C'])],
    [],
  );

  it('happy: one hop keeps the anchor and its direct neighbours, and the links between them', () => {
    const local = localGraph(g, 'A.md');
    expect(local.nodes.map((n) => n.path)).toEqual(['A.md', 'B.md', 'C.md']);
    expect(local.links).toEqual([
      { source: 'A.md', target: 'B.md' },
      { source: 'A.md', target: 'C.md' },
      { source: 'B.md', target: 'C.md' },
    ]);
    expect(local.out['A.md']).toEqual(['B.md', 'C.md']);
    // only B links back to A; C links to B
    expect(local.inn['A.md']).toEqual(['B.md']);
  });

  it('bad: an anchor that is not in the graph has no local graph', () => {
    expect(localGraph(g, 'Missing.md')).toEqual({ nodes: [], links: [], out: {}, inn: {} });
  });

  it('sad: an anchor with no links is itself alone', () => {
    const lonely = buildGraph([note('A.md')], [], []);
    const local = localGraph(lonely, 'A.md');
    expect(local.nodes.map((n) => n.path)).toEqual(['A.md']);
    expect(local.links).toEqual([]);
  });
});
