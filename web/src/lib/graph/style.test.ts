import { describe, expect, it } from 'vitest';

import { clusterOf, clusterStyles, dotRadius, hitRadius } from './style';

describe('clusterOf', () => {
  it('happy: the folder’s top two levels name the cluster', () => {
    expect(clusterOf('Journal/2024/3 - March')).toBe('Journal/2024');
    expect(clusterOf('Journal/2025')).toBe('Journal/2025');
    expect(clusterOf('Journal/Trans/Journal/Pre/attachments')).toBe('Journal/Trans');
    expect(clusterOf('Inbox')).toBe('Inbox');
    expect(clusterOf('Journal')).toBe('Journal');
  });

  it('bad: the root folder has no cluster name', () => {
    expect(clusterOf('')).toBe('');
  });
});

describe('clusterStyles', () => {
  it('happy: clusters are sorted and walk the palette, so every vault gets the same look', () => {
    const a = clusterStyles(['Journal/2026', 'Inbox', 'Journal/2024', 'Journal/2025']);
    const b = clusterStyles(['Journal/2025', 'Journal/2024', 'Inbox', 'Journal/2026']);
    expect([...a.keys()]).toEqual(['Inbox', 'Journal/2024', 'Journal/2025', 'Journal/2026']);
    expect([...a.entries()]).toEqual([...b.entries()]);
    expect(new Set([...a.values()].map((s) => s.color)).size).toBe(4);
  });

  it('bad: more clusters than colours wraps around instead of returning nothing', () => {
    const many = Array.from({ length: 11 }, (_, i) => `Cluster ${i}`);
    const styles = clusterStyles(many);
    expect(styles.size).toBe(11);
    // Sorted names put 'Cluster 9' at index 10: the palette wraps, index 1 again.
    expect(styles.get('Cluster 1')!.color).toBe(styles.get('Cluster 9')!.color);
  });

  it('sad: no clusters is an empty map', () => {
    expect(clusterStyles([]).size).toBe(0);
  });
});

describe('dotRadius', () => {
  it('happy: dots are screen pixels, grow with degree, and stop growing at the cap', () => {
    expect(dotRadius(1)).toBeGreaterThan(dotRadius(0));
    expect(dotRadius(14)).toBeGreaterThan(dotRadius(4));
    expect(dotRadius(200)).toBeLessThanOrEqual(8.5);
  });

  it('happy: an orphan is a tiny quiet dot; a local graph draws larger dots', () => {
    expect(dotRadius(0, true)).toBe(1.7);
    expect(dotRadius(4, false, true)).toBeGreaterThan(dotRadius(4));
  });

  it('happy: the hit area is always bigger than the dot', () => {
    for (const r of [1.7, 3, 6, 8.5]) expect(hitRadius(r)).toBeGreaterThan(r);
  });
});
