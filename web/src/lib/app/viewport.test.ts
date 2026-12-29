// @vitest-environment jsdom
import { afterEach, describe, expect, it, vi } from 'vitest';

import {
  estimateKeyboardHeight,
  preLiftForKeyboard,
  releasePreLift,
  trackViewport,
  viewportMetrics,
} from './viewport';

type ViewportStub = {
  height: number;
  offsetTop: number;
  scale: number;
  addEventListener: (type: string, fn: () => void) => void;
  removeEventListener: (type: string, fn: () => void) => void;
  emit: (type: string) => void;
};

function fakeViewport(height: number, offsetTop = 0, scale = 1): ViewportStub {
  const listeners = new Map<string, Set<() => void>>();
  return {
    height,
    offsetTop,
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

function setupWindow(opts: {
  width?: number;
  height?: number;
  clientHeight?: number;
  viewport?: ViewportStub | null;
  coarse?: boolean;
}): void {
  const width = opts.width ?? 390;
  const height = opts.height ?? 844;
  const clientHeight = opts.clientHeight ?? height;
  stub(window, 'innerWidth', width);
  stub(window, 'innerHeight', height);
  stub(window, 'matchMedia', (query: string) => ({
    matches:
      query === '(max-width: 760px)'
        ? width <= 760
        : query === '(pointer: coarse)'
          ? (opts.coarse ?? true)
          : false,
  }));
  if (opts.viewport !== null) stub(window, 'visualViewport', opts.viewport ?? fakeViewport(height));
  stub(document.documentElement, 'clientHeight', clientHeight);
}

afterEach(() => {
  releasePreLift();
  document.documentElement.style.removeProperty('--keyboard-inset');
  document.documentElement.style.removeProperty('--visual-height');
  document.documentElement.style.removeProperty('--keyboard-motion');
  for (const restore of restores.splice(0).reverse()) restore();
  vi.unstubAllGlobals();
  vi.useRealTimers();
  vi.restoreAllMocks();
});

describe('viewportMetrics', () => {
  it('happy: reports no keyboard when the visual viewport fills the layout viewport', () => {
    expect(viewportMetrics(844, { height: 844, offsetTop: 0, scale: 1 })).toEqual({
      visualHeight: 844,
      keyboardInset: 0,
    });
  });

  it('happy: reports the keyboard height when the visual viewport shrinks above it', () => {
    expect(viewportMetrics(844, { height: 544, offsetTop: 0, scale: 1 })).toEqual({
      visualHeight: 544,
      keyboardInset: 300,
    });
  });

  it('happy: subtracts a Safari pan from the keyboard inset so the bottom lands on the visual viewport', () => {
    expect(viewportMetrics(844, { height: 544, offsetTop: 120, scale: 1 })).toEqual({
      visualHeight: 544,
      keyboardInset: 180,
    });
  });

  it('bad: ignores a pinch zoom, a zero reading and a missing visual viewport', () => {
    expect(viewportMetrics(844, { height: 422, offsetTop: 0, scale: 2 })).toEqual({
      visualHeight: 844,
      keyboardInset: 0,
    });
    expect(viewportMetrics(844, { height: 0, offsetTop: 0, scale: 1 })).toEqual({
      visualHeight: 844,
      keyboardInset: 0,
    });
    expect(viewportMetrics(844, null)).toEqual({ visualHeight: 844, keyboardInset: 0 });
  });
});

describe('estimateKeyboardHeight', () => {
  it('happy: uses the short side in portrait and the height in landscape, inside sane bounds', () => {
    expect(estimateKeyboardHeight(390, 844)).toBe(293);
    expect(estimateKeyboardHeight(844, 390)).toBe(180);
    expect(estimateKeyboardHeight(768, 1024)).toBe(340);
    expect(estimateKeyboardHeight(320, 568)).toBe(240);
  });

  it('bad: falls back to a phone-sized estimate for missing dimensions', () => {
    expect(estimateKeyboardHeight(0, 0)).toBe(300);
    expect(estimateKeyboardHeight(Number.NaN, 844)).toBe(300);
  });
});

describe('trackViewport', () => {
  it('happy: publishes the visual height and keyboard inset on the root as the keyboard comes and goes', () => {
    vi.stubGlobal('requestAnimationFrame', (cb: FrameRequestCallback) => {
      cb(0);
      return 0;
    });
    vi.stubGlobal('cancelAnimationFrame', () => undefined);
    const vv = fakeViewport(544, 0, 1);
    setupWindow({ width: 390, height: 844, clientHeight: 844, viewport: vv });
    const stop = trackViewport();
    const root = document.documentElement.style;
    expect(root.getPropertyValue('--visual-height')).toBe('544px');
    expect(root.getPropertyValue('--keyboard-inset')).toBe('300px');

    vv.height = 844;
    vv.emit('resize');
    expect(root.getPropertyValue('--visual-height')).toBe('844px');
    expect(root.getPropertyValue('--keyboard-inset')).toBe('0px');
    stop();
  });
});

describe('preLiftForKeyboard', () => {
  it('happy: lifts the sheet by a keyboard estimate before a phone field takes focus, then settles if none comes', () => {
    vi.useFakeTimers();
    const vv = fakeViewport(844, 0, 1);
    setupWindow({ width: 390, height: 844, clientHeight: 844, viewport: vv });
    preLiftForKeyboard();
    const root = document.documentElement.style;
    const inset = parseFloat(root.getPropertyValue('--keyboard-inset'));
    expect(inset).toBeGreaterThan(200);
    expect(parseFloat(root.getPropertyValue('--visual-height'))).toBeLessThan(844);
    // The pre-lift must land before focus's visibility check, without waiting out a transition.
    expect(root.getPropertyValue('--keyboard-motion')).toBe('0ms');

    vi.advanceTimersByTime(500);
    expect(parseFloat(root.getPropertyValue('--keyboard-inset'))).toBe(0);
    expect(root.getPropertyValue('--keyboard-motion')).toBe('120ms');
  });

  it('bad: does nothing on the desktop layout or in a narrow desktop window with a mouse', () => {
    setupWindow({ width: 1280, height: 800, clientHeight: 800, viewport: fakeViewport(800) });
    preLiftForKeyboard();
    expect(document.documentElement.style.getPropertyValue('--keyboard-inset')).toBe('');

    setupWindow({
      width: 390,
      height: 844,
      clientHeight: 844,
      viewport: fakeViewport(844),
      coarse: false,
    });
    preLiftForKeyboard();
    expect(document.documentElement.style.getPropertyValue('--keyboard-inset')).toBe('');
  });

  it('bad: leaves a real open keyboard inset alone', () => {
    const vv = fakeViewport(544, 0, 1);
    setupWindow({ width: 390, height: 844, clientHeight: 844, viewport: vv });
    preLiftForKeyboard();
    expect(document.documentElement.style.getPropertyValue('--keyboard-inset')).toBe('300px');
  });
});
