import { describe, expect, it } from 'vitest';

import { appendLink } from './accept';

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
