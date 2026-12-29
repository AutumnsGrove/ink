// @vitest-environment jsdom
import { afterEach, describe, expect, it, vi } from 'vitest';

import { trackViewport, visualHeight } from './viewport';

type ViewportStub = {
  height: number;
  scale: number;
  addEventListener: (type: string, fn: () => void) => void;
  removeEventListener: (type: string, fn: () => void) => void;
  emit: (type: string) => void;
};

function fakeViewport(height: number, scale = 1): ViewportStub {
  const listeners = new Map<string, Set<() => void>>();
  return {
    height,
    scale,
    addEventListener(type, fn) {
      let set = listeners.get(type);
      if (!set) listeners.set(type, (set = new Set()));
      set.add(fn);
    },
    removeEventListener(type, fn) {
      listeners.get(type)?.delete(fn);
    },
    emit(type) {
      for (const fn of listeners.get(type) ?? []) fn();
    },
  };
}

const restores: (() => void)[] = [];

function stub(target: object, key: string, value: unknown): void {
  const original = Object.getOwnPropertyDescriptor(target, key);
  Object.defineProperty(target, key, { configurable: true, value });
  restores.push(() => {
    if (original) Object.defineProperty(target, key, original);
    else delete (target as Record<string, unknown>)[key];
  });
}

afterEach(() => {
  document.documentElement.style.removeProperty('--visual-height');
  for (const restore of restores.splice(0).reverse()) restore();
  vi.unstubAllGlobals();
});

describe('visualHeight', () => {
  it('happy: follows the visual viewport as the keyboard shrinks it', () => {
    expect(visualHeight(844, { height: 844, scale: 1 })).toBe(844);
    expect(visualHeight(844, { height: 544, scale: 1 })).toBe(544);
  });

  it('bad: ignores a pinch zoom, a zero reading and a missing visual viewport', () => {
    expect(visualHeight(844, { height: 422, scale: 2 })).toBe(844);
    expect(visualHeight(844, { height: 0, scale: 1 })).toBe(844);
    expect(visualHeight(844, null)).toBe(844);
  });

  it('sad: publishes nothing without a layout height', () => {
    expect(visualHeight(0, { height: 544 })).toBe(0);
    expect(visualHeight(Number.NaN, null)).toBe(0);
  });
});

describe('trackViewport', () => {
  it('happy: publishes the visual height on the root as the keyboard comes and goes', () => {
    vi.stubGlobal('requestAnimationFrame', (cb: FrameRequestCallback) => {
      cb(0);
      return 0;
    });
    vi.stubGlobal('cancelAnimationFrame', () => undefined);
    const vv = fakeViewport(544);
    stub(window, 'visualViewport', vv);
    stub(document.documentElement, 'clientHeight', 844);
    const stop = trackViewport();
    const root = document.documentElement.style;
    expect(root.getPropertyValue('--visual-height')).toBe('544px');

    vv.height = 844;
    vv.emit('resize');
    expect(root.getPropertyValue('--visual-height')).toBe('844px');
    stop();
  });
});
