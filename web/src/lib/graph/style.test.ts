import { describe, expect, it } from 'vitest';

import { folderStyles, shapePath } from './style';

describe('folderStyles', () => {
  it('happy: folders are sorted and walk the palette, so every vault gets the same look', () => {
    const a = folderStyles(['Journal', 'Inbox', 'Journal/2026 Autumn', '']);
    const b = folderStyles(['Journal/2026 Autumn', '', 'Inbox', 'Journal']);
    expect([...a.keys()]).toEqual(['', 'Inbox', 'Journal', 'Journal/2026 Autumn']);
    expect([...a.entries()]).toEqual([...b.entries()]);
    const styles = [...a.values()];
    expect(new Set(styles.map((s) => s.color)).size).toBe(4);
    expect(new Set(styles.map((s) => s.shape)).size).toBe(4);
  });

  it('bad: more folders than colours wraps around instead of returning nothing', () => {
    const many = Array.from({ length: 9 }, (_, i) => `Folder ${i}`);
    const styles = folderStyles(many);
    expect(styles.size).toBe(9);
    expect(styles.get('Folder 0')!.color).toBe(styles.get('Folder 7')!.color);
  });

  it('sad: no folders is an empty map', () => {
    expect(folderStyles([]).size).toBe(0);
  });
});

describe('shapePath', () => {
  it('happy: every shape is a closed path around the origin', () => {
    for (const shape of ['circle', 'square', 'diamond', 'tri', 'pent', 'hex'] as const) {
      const d = shapePath(shape, 8);
      expect(d.startsWith('M')).toBe(true);
      expect(d.endsWith('z')).toBe(true);
      expect(d).not.toContain('NaN');
    }
  });
});
