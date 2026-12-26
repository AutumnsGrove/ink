import { describe, expect, it } from 'vitest';

import type { LinkFile } from '../markdown/resolve';
import { appendLink, linkTargetFor } from './accept';

describe('appendLink', () => {
  it('happy: adds the link as its own line at the end, keeping every word above it', () => {
    expect(appendLink('Some prose.\n', 'Slow software')).toBe('Some prose.\n\n[[Slow software]]\n');
  });

  it('happy: an empty or blank note becomes the link alone', () => {
    expect(appendLink('', 'Slow software')).toBe('[[Slow software]]\n');
    expect(appendLink('\n\n', 'Slow software')).toBe('[[Slow software]]\n');
  });

  it('happy: trailing blank lines collapse so repeated taps never grow a gap', () => {
    expect(appendLink('Prose.\n\n\n', 'Alpha')).toBe('Prose.\n\n[[Alpha]]\n');
  });

  it('bad: a title that cannot be written inside [[ ]] is refused rather than mangled', () => {
    expect(appendLink('Prose.', 'A ]] B')).toBeNull();
    expect(appendLink('Prose.', '[[x]]')).toBeNull();
    expect(appendLink('Prose.', 'line\nbreak')).toBeNull();
    expect(appendLink('Prose.', '   ')).toBeNull();
  });
});

describe('linkTargetFor', () => {
  const notes: LinkFile[] = [
    { path: 'Notes/Slow software.md', kind: 'note' },
    { path: 'Notes/Garden of small tools.md', kind: 'note' },
    { path: 'People/Maya Chen.md', kind: 'note', aliases: ['maya'] },
    { path: 'attachments/plot.png', kind: 'attachment' },
  ];
  const source = 'Inbox/new note.md';

  it('happy: a unique title is written bare and resolves back to the note', () => {
    expect(linkTargetFor(source, 'Notes/Garden of small tools.md', notes)).toBe(
      'Garden of small tools',
    );
    expect(appendLink('Prose.', 'Garden of small tools')).toBe(
      'Prose.\n\n[[Garden of small tools]]\n',
    );
  });

  it('happy: two notes with the same title fall back to the path, so the link lands on the right one', () => {
    const twins: LinkFile[] = [
      ...notes,
      { path: 'Notes/Alpha.md', kind: 'note' },
      { path: 'Projects/Alpha.md', kind: 'note' },
    ];
    expect(linkTargetFor('Notes/Other.md', 'Projects/Alpha.md', twins)).toBe('Projects/Alpha');
    expect(linkTargetFor('Notes/Other.md', 'Notes/Alpha.md', twins)).toBe('Notes/Alpha');
  });

  it("happy: a title that is another note's alias still resolves to the note that owns the title", () => {
    const aliased: LinkFile[] = [
      { path: 'Notes/Calm.md', kind: 'note', aliases: ['slow start'] },
      { path: 'Ideas/Slow start.md', kind: 'note' },
    ];
    expect(linkTargetFor('Inbox/x.md', 'Notes/Calm.md', aliased)).toBe('Calm');
    // The basename wins over the alias, so the bare title lands on the note it names.
    expect(linkTargetFor('Inbox/x.md', 'Ideas/Slow start.md', aliased)).toBe('Slow start');
  });

  it('bad: a title with wikilink syntax in it is refused rather than written as a broken link', () => {
    const tricky: LinkFile[] = [
      { path: 'Inbox/C# notes.md', kind: 'note' },
      { path: 'Inbox/A | B.md', kind: 'note' },
      { path: 'Inbox/base^2.md', kind: 'note' },
    ];
    expect(linkTargetFor(source, 'Inbox/C# notes.md', tricky)).toBeNull();
    expect(linkTargetFor(source, 'Inbox/A | B.md', tricky)).toBeNull();
    expect(linkTargetFor(source, 'Inbox/base^2.md', tricky)).toBeNull();
  });

  it('sad: a note that is not in the file list cannot be linked', () => {
    expect(linkTargetFor(source, 'Inbox/missing.md', notes)).toBeNull();
  });
});
