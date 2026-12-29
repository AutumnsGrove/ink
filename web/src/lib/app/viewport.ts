/**
 * The phone viewport while the software keyboard is open (D120, D122).
 *
 * iOS shrinks only the visual viewport; the layout viewport (and 100dvh) keeps its full screen height. This
 * module publishes the visible height so the capture sheet can fit it. The sheet hangs from the top, so a
 * missing or late reading costs some room and never hides it: nothing positions itself from this number.
 */

export interface ViewportLike {
  height: number;
  scale?: number;
}

const HEIGHT_PROP = '--visual-height';

function layoutHeight(): number {
  const client = document.documentElement.clientHeight;
  return client > 0 ? client : window.innerHeight;
}

/** The visible height, or the whole layout viewport when the reading cannot be trusted. */
export function visualHeight(layout: number, vv: ViewportLike | null): number {
  if (!Number.isFinite(layout) || layout <= 0) return 0;
  if (!vv || !Number.isFinite(vv.height) || vv.height <= 0) return layout;
  // A shrunk visual viewport while pinch-zoomed is zoom, not the keyboard.
  if ((vv.scale ?? 1) > 1.01) return layout;
  return Math.min(vv.height, layout);
}

function refresh(): void {
  const height = visualHeight(layoutHeight(), window.visualViewport ?? null);
  if (height <= 0) return;
  document.documentElement.style.setProperty(HEIGHT_PROP, `${Math.round(height)}px`);
}

/** Watches the visual viewport and publishes its height on the root for the stylesheet to consume. */
export function trackViewport(): () => void {
  if (typeof window === 'undefined' || typeof document === 'undefined') return () => undefined;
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
  window.addEventListener('resize', schedule);
  window.addEventListener('orientationchange', schedule);
  document.addEventListener('focusout', schedule);
  document.addEventListener('visibilitychange', schedule);
  refresh();

  return () => {
    if (raf !== 0 && typeof cancelAnimationFrame === 'function') cancelAnimationFrame(raf);
    vv?.removeEventListener('resize', schedule);
    window.removeEventListener('resize', schedule);
    window.removeEventListener('orientationchange', schedule);
    document.removeEventListener('focusout', schedule);
    document.removeEventListener('visibilitychange', schedule);
  };
}
