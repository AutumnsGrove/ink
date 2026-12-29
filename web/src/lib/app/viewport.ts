/**
 * The phone viewport while the software keyboard is open (D120).
 *
 * iOS shrinks only the visual viewport; the layout viewport (and 100dvh) keeps its full screen height, so a
 * bottom sheet anchored to the layout sits behind the keyboard and Safari pans the page to reveal a focused
 * field. This module publishes the visible height and the gap below it as CSS variables so the sheet can
 * sit on the keyboard, and pre-lifts the sheet before focus so Safari has no reason to pan in the first place.
 */

export interface ViewportLike {
  height: number;
  offsetTop: number;
  scale?: number;
}

export interface Metrics {
  /** Height of the visible area above the keyboard. */
  visualHeight: number;
  /** Gap between the visual viewport's bottom and the layout viewport's bottom. */
  keyboardInset: number;
}

const PHONE_QUERY = '(max-width: 760px)';
const INSET_PROP = '--keyboard-inset';
const HEIGHT_PROP = '--visual-height';
const MOTION_PROP = '--keyboard-motion';
const PRE_LIFT_MS = 450;

let rootEl: HTMLElement | null = null;
let latest: Metrics = { visualHeight: 0, keyboardInset: 0 };
let lastKeyboardInset = 0;
let preLiftInset = 0;
let preLiftTimer: ReturnType<typeof setTimeout> | null = null;

function isPhoneViewport(): boolean {
  if (typeof window === 'undefined') return false;
  if (typeof window.matchMedia === 'function') {
    // A narrow desktop window with a mouse is not a phone: pre-lifting there would bounce on every click.
    return window.matchMedia(PHONE_QUERY).matches && window.matchMedia('(pointer: coarse)').matches;
  }
  return (
    window.innerWidth <= 760 && (typeof navigator === 'undefined' || navigator.maxTouchPoints > 0)
  );
}

function layoutHeight(): number {
  if (typeof window === 'undefined') return 0;
  const client = typeof document !== 'undefined' ? document.documentElement.clientHeight : 0;
  return client > 0 ? client : window.innerHeight;
}

/**
 * Pure viewport arithmetic: the visual height stays what the browser reports, and the inset is the distance
 * from the visible bottom edge down to the layout viewport's bottom. A pan moves the visual viewport's top
 * down, so it reduces the inset by the same amount; subtracting it keeps a fixed sheet on the keyboard.
 */
export function viewportMetrics(layout: number, vv: ViewportLike | null): Metrics {
  if (!Number.isFinite(layout) || layout <= 0) return { visualHeight: 0, keyboardInset: 0 };
  if (!vv || !Number.isFinite(vv.height) || vv.height <= 0) {
    return { visualHeight: layout, keyboardInset: 0 };
  }
  const scale = vv.scale ?? 1;
  // A shrunk visual viewport while pinch-zoomed is zoom, not the keyboard.
  if (Number.isFinite(scale) && scale > 1.01) {
    return { visualHeight: layout, keyboardInset: 0 };
  }
  const visualHeight = Math.min(vv.height, layout);
  const offsetTop = Number.isFinite(vv.offsetTop) ? vv.offsetTop : 0;
  const visualBottom = Math.max(0, Math.min(layout, offsetTop + visualHeight));
  return { visualHeight, keyboardInset: Math.max(0, layout - visualBottom) };
}

/** A first guess for the keyboard height before iOS reports one, used only to pre-lift the sheet. */
export function estimateKeyboardHeight(width: number, height: number): number {
  if (!Number.isFinite(width) || !Number.isFinite(height) || width <= 0 || height <= 0) return 300;
  const guess = Math.min(Math.min(width, height) * 0.75, height * 0.45);
  return Math.round(Math.min(340, Math.max(180, guess)));
}

function publish(metrics: Metrics): void {
  if (!rootEl) return;
  rootEl.style.setProperty(HEIGHT_PROP, `${Math.round(metrics.visualHeight)}px`);
  rootEl.style.setProperty(INSET_PROP, `${Math.round(metrics.keyboardInset)}px`);
  // The estimated lift must be instant, before Safari's pre-focus visibility check; a real keyboard
  // resize keeps the short smooth transition.
  rootEl.style.setProperty(MOTION_PROP, preLiftInset > 0 ? '0ms' : '120ms');
}

function clearPreLiftTimer(): void {
  if (preLiftTimer) {
    clearTimeout(preLiftTimer);
    preLiftTimer = null;
  }
}

function refresh(): Metrics {
  if (typeof window === 'undefined' || typeof document === 'undefined') return latest;
  const layout = layoutHeight();
  if (layout <= 0) return latest;
  if (!rootEl) rootEl = document.documentElement;
  const metrics = viewportMetrics(layout, window.visualViewport ?? null);
  latest = metrics;
  // A keyboard shrinks the visual height even when Safari pans the viewport all the way down, where the
  // remaining bottom gap is zero. Keep the full keyboard height for the next pre-lift and stop guessing.
  const keyboardOpen = metrics.visualHeight < layout - 1;
  if (keyboardOpen) {
    lastKeyboardInset = Math.max(1, layout - metrics.visualHeight);
    preLiftInset = 0;
    clearPreLiftTimer();
  }
  if (!keyboardOpen && preLiftInset > 0) {
    publish({ visualHeight: Math.max(1, layout - preLiftInset), keyboardInset: preLiftInset });
  } else {
    publish(metrics);
  }
  return metrics;
}

/** Watches the visual viewport and publishes its geometry on the root for the stylesheet to consume. */
export function trackViewport(): () => void {
  if (typeof window === 'undefined' || typeof document === 'undefined') return () => undefined;
  rootEl = document.documentElement;
  let raf = 0;
  const schedule = (): void => {
    if (raf !== 0) return;
    if (typeof requestAnimationFrame !== 'function') {
      refresh();
      return;
    }
    raf = requestAnimationFrame(() => {
      raf = 0;
      refresh();
    });
  };
  const vv = window.visualViewport;
  vv?.addEventListener('resize', schedule);
  vv?.addEventListener('scroll', schedule);
  window.addEventListener('resize', schedule);
  window.addEventListener('orientationchange', schedule);
  document.addEventListener('focusout', schedule);
  document.addEventListener('visibilitychange', schedule);
  refresh();

  return () => {
    if (raf !== 0 && typeof cancelAnimationFrame === 'function') cancelAnimationFrame(raf);
    vv?.removeEventListener('resize', schedule);
    vv?.removeEventListener('scroll', schedule);
    window.removeEventListener('resize', schedule);
    window.removeEventListener('orientationchange', schedule);
    document.removeEventListener('focusout', schedule);
    document.removeEventListener('visibilitychange', schedule);
    if (rootEl === document.documentElement) rootEl = null;
  };
}

/**
 * Lifts the sheet before a tap focuses a field. iOS decides whether to pan the page during its pre-focus
 * visibility check, before any keyboard resize event arrives, so the sheet has to already be above where
 * the keyboard will be. If no keyboard follows (hardware keyboard, cancelled tap), it settles back.
 */
export function preLiftForKeyboard(): void {
  if (typeof window === 'undefined' || typeof document === 'undefined') return;
  if (!isPhoneViewport()) return;
  if (!rootEl) rootEl = document.documentElement;
  const layout = layoutHeight();
  if (layout <= 0) return;
  const metrics = refresh();
  if (metrics.visualHeight < layout - 1) return;
  preLiftInset = lastKeyboardInset || estimateKeyboardHeight(window.innerWidth, layout);
  publish({ visualHeight: Math.max(1, layout - preLiftInset), keyboardInset: preLiftInset });
  clearPreLiftTimer();
  preLiftTimer = setTimeout(() => {
    preLiftTimer = null;
    const now = layoutHeight();
    if (preLiftInset > 0 && latest.visualHeight >= now - 1) {
      preLiftInset = 0;
      publish(latest);
    }
  }, PRE_LIFT_MS);
}

/** Clears an estimated lift, e.g. when the sheet closes without a keyboard ever arriving. */
export function releasePreLift(): void {
  clearPreLiftTimer();
  if (preLiftInset === 0) return;
  preLiftInset = 0;
  refresh();
}
