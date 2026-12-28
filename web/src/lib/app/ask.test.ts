import { describe, expect, it } from 'vitest';

import { decorateCitations } from './ask';

describe('decorateCitations', () => {
  it('gives a bare citation its note title as the link text', () => {
    const titles: Record<string, string> = {
      'Journal/2026/2026-12-23.md': 'Saturday, 23 December',
    };
    const out = decorateCitations(
      'Slow mornings help [[Journal/2026/2026-12-23.md]].',
      (p) => titles[p],
    );
    expect(out).toBe('Slow mornings help [[Journal/2026/2026-12-23.md|Saturday, 23 December]].');
  });

  it('keeps a heading and only adds the label after it', () => {
    const out = decorateCitations(
      'See [[Journal/2026/2026-12-23.md#Habits]].',
      () => 'Saturday, 23 December',
    );
    expect(out).toBe('See [[Journal/2026/2026-12-23.md#Habits|Saturday, 23 December]].');
  });

  it('leaves explicit labels, embeds and unknown notes exactly as written', () => {
    const input = '[[Notes/a.md|already labelled]] and ![[Notes/a.md]] and [[Notes/unknown.md]]';
    expect(decorateCitations(input, (p) => (p === 'Notes/a.md' ? 'A' : undefined))).toBe(input);
  });

  it('leaves a citation whose title equals its path alone', () => {
    const input = '[[Notes/a.md]]';
    expect(decorateCitations(input, () => 'Notes/a.md')).toBe(input);
  });
});
