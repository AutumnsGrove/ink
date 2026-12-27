<script lang="ts">
  import { Sparkles, RotateCcw, Search, X, Zap, ZoomIn, ZoomOut } from '@lucide/svelte';
  import { SvelteMap, SvelteSet } from 'svelte/reactivity';
  import { untrack } from 'svelte';
  import { select } from 'd3-selection';
  import { zoom, zoomIdentity, type ZoomBehavior } from 'd3-zoom';

  import type { InkSession } from '../app/session.svelte';
  import { fuzzyScore } from '../app/switcher';
  import {
    EMPTY_GRAPH,
    localGraph,
    orphans,
    type Graph,
    type GraphLink,
    type GraphNode,
  } from '../graph/build';
  import { layoutGraph, VIEW_H, VIEW_W } from '../graph/layout';
  import { clusterStyles, dotRadius, hitRadius } from '../graph/style';

  let { session }: { session: InkSession } = $props();

  let graph = $state<Graph>(EMPTY_GRAPH);
  let loading = $state(true);
  let scope = $state<'vault' | 'local'>('vault');
  let localAnchor = $state<string | null>(null);
  let selected = $state<string | null>(null);
  let hovered = $state<string | null>(null);
  /** Clusters hidden from the drawing (D113: clusters are the folder's top two levels). */
  let hidden = $state<Record<string, boolean>>({});
  let showLabels = $state(true);
  let listView = $state(false);
  let showOrphans = $state(false);
  let showSuggestions = $state(false);
  let filter = $state('');
  let suggestions = $state<{ path: string; score: number }[]>([]);
  /** The note those suggestions were fetched for; anything else on screen ignores them. */
  let suggestionsFor = $state<string | null>(null);

  // The device's own graph, read from the replica whenever the screen opens or the replica changes (D107).
  $effect(() => {
    if (session.screen !== 'graph') return;
    void session.graphEpoch;
    let live = true;
    loading = true;
    void session.graphFromReplica().then((g) => {
      if (!live) return;
      graph = g;
      loading = false;
    });
    return () => {
      live = false;
    };
  });

  const clusters = $derived.by(() => {
    const counts = new SvelteMap<string, number>();
    for (const n of graph.nodes) counts.set(n.cluster, (counts.get(n.cluster) ?? 0) + 1);
    return [...counts.entries()]
      .map(([cluster, count]) => ({ cluster, count }))
      .sort((a, b) => b.count - a.count || a.cluster.localeCompare(b.cluster));
  });
  const styles = $derived(clusterStyles(clusters.map((c) => c.cluster)));

  /** The note "Around a note" would start from right now: the selected one, else the open one. */
  const localCandidate = $derived.by(() => {
    for (const p of [selected, session.currentPath]) {
      if (p && graph.nodes.some((n) => n.path === p)) return p;
    }
    return null;
  });
  /**
   * Which note the local scope is drawn around: the one picked when the scope opened, fixed until it
   * closes, so selecting a neighbour shows its card instead of re-centring the picture (pi-review on #56).
   */
  const anchor = $derived.by(() => {
    if (scope !== 'local') return null;
    for (const p of [localAnchor, localCandidate]) {
      if (p && graph.nodes.some((n) => n.path === p)) return p;
    }
    return null;
  });
  const scoped = $derived(
    scope === 'local' ? (anchor ? localGraph(graph, anchor) : EMPTY_GRAPH) : graph,
  );
  const points = $derived(layoutGraph(scoped.nodes, scoped.links));
  const orphanSet = $derived(new Set(orphans(scoped)));
  const orphanCount = $derived(orphans(graph).length);
  const clusterOfPath = $derived(new Map(scoped.nodes.map((n) => [n.path, n.cluster])));
  const visibleNodes = $derived(scoped.nodes.filter((n) => !hidden[n.cluster]));
  const visibleLinks = $derived(
    scoped.links.filter(
      (l) =>
        !hidden[clusterOfPath.get(l.source) ?? ''] && !hidden[clusterOfPath.get(l.target) ?? ''],
    ),
  );

  function degree(path: string): number {
    return (scoped.out[path]?.length ?? 0) + (scoped.inn[path]?.length ?? 0);
  }
  function isOrphan(path: string): boolean {
    return orphanSet.has(path);
  }

  /** The note the card shows, when it is part of what is drawn. */
  const selNode = $derived<GraphNode | null>(scoped.nodes.find((n) => n.path === selected) ?? null);

  // Suggested links for the selected note only, from the meaning index (D100, D107). Online only, and
  // the results are keyed to the note they were asked for so a new selection never shows the old ones
  // while its own request is in flight (pi-review on #56).
  $effect(() => {
    const path = selected;
    const on = showSuggestions;
    suggestions = [];
    suggestionsFor = null;
    if (!on || !path || session.screen !== 'graph') return;
    let live = true;
    void session.relatedFor(path, 5).then((list) => {
      if (!live) return;
      suggestionsFor = path;
      suggestions = list.map((r) => ({ path: r.path, score: r.score }));
    });
    return () => {
      live = false;
    };
  });

  /** Suggestions that are live in this scope, for this note, and not already linked either way. */
  const shownSuggestions = $derived.by(() => {
    if (!selNode || suggestionsFor !== selNode.path) return [];
    const linked = new Set([
      ...(scoped.out[selNode.path] ?? []),
      ...(scoped.inn[selNode.path] ?? []),
    ]);
    return suggestions.filter(
      (s) =>
        !linked.has(s.path) &&
        scoped.nodes.some((n) => n.path === s.path) &&
        s.path !== selNode.path,
    );
  });

  // The filter: the switcher's fuzzy title ranking dims what does not match (D107).
  const query = $derived(filter.trim());
  const matches = $derived.by(() => {
    if (query === '') return null;
    const set = new SvelteSet<string>();
    for (const n of scoped.nodes) if (fuzzyScore(query, n.title, n.path) !== null) set.add(n.path);
    return set;
  });

  const focus = $derived.by(() => {
    const p = hovered ?? selected;
    return p && scoped.nodes.some((n) => n.path === p) ? p : null;
  });
  const around = $derived.by(() => {
    const set = new SvelteSet<string>();
    const p = focus;
    if (!p) return set;
    set.add(p);
    for (const o of scoped.out[p] ?? []) set.add(o);
    for (const o of scoped.inn[p] ?? []) set.add(o);
    return set;
  });

  function nodeDimmed(path: string): boolean {
    if (matches && !matches.has(path)) return true;
    return focus !== null && !around.has(path);
  }
  function edgeHot(l: GraphLink): boolean {
    return focus !== null && (l.source === focus || l.target === focus);
  }
  function edgeDimmed(l: GraphLink): boolean {
    return !!matches && !(matches.has(l.source) && matches.has(l.target));
  }

  function toggleCluster(cluster: string): void {
    hidden = { ...hidden, [cluster]: !hidden[cluster] };
  }

  function pick(path: string): void {
    selected = selected === path ? null : path;
  }

  function setScope(next: 'vault' | 'local'): void {
    if (next === 'local' && !localCandidate) return;
    // Opening the local scope anchors to the note in hand now, never to a previous visit's anchor.
    localAnchor = next === 'local' ? localCandidate : null;
    scope = next;
  }

  function showLocal(path: string): void {
    localAnchor = path;
    scope = 'local';
  }

  function onFilterKey(event: KeyboardEvent): void {
    if (event.key !== 'Enter' || query === '') return;
    event.preventDefault();
    const best = visibleNodes
      .map((n) => ({ n, score: fuzzyScore(query, n.title, n.path) ?? -1 }))
      .filter((m) => m.score >= 0)
      .sort(
        (a, b) =>
          b.score - a.score ||
          a.n.title.localeCompare(b.n.title) ||
          a.n.path.localeCompare(b.n.path),
      )[0];
    if (best) selected = best.n.path;
  }

  async function acceptSuggestion(target: string): Promise<void> {
    if (!selNode) return;
    const error = await session.addLinkFromGraph(selNode.path, target);
    if (error) session.toast = { message: error };
  }

  // --- the canvas: zoom transform, screen-size dots and labels (D113) ---------------------------------
  // Layout points stay in force units; d3-zoom moves and scales the whole picture; every drawn size is
  // converted from CSS pixels to those units per frame, so a dot is 2-3 px in the whole-vault view and
  // the same note is still 2-3 px when zoomed in; labels appear when there is room for them.

  let svgEl = $state<SVGSVGElement | undefined>(undefined);
  let zoomer: ZoomBehavior<SVGSVGElement, unknown> | null = null;
  let view = $state({ k: 1, x: 0, y: 0 });
  let canvasW = $state(0);
  let canvasH = $state(0);
  /** View-box units per CSS pixel on this canvas (preserveAspectRatio="xMidYMid meet"). */
  const pxPerUnit = $derived(
    canvasW > 0 && canvasH > 0 ? Math.min(canvasW / VIEW_W, canvasH / VIEW_H) : 0.64,
  );
  /** Layout units per CSS pixel at the current zoom: multiply a CSS pixel size by this. */
  const unit = $derived(view.k > 0 && pxPerUnit > 0 ? 1 / (view.k * pxPerUnit) : 1);

  const PAD = 28;
  /** The transform that frames the whole scope inside the view box. */
  const fit = $derived.by(() => {
    const pts = [...points.values()];
    if (pts.length === 0) return { k: 1, x: VIEW_W / 2, y: VIEW_H / 2 };
    let x0 = Infinity;
    let x1 = -Infinity;
    let y0 = Infinity;
    let y1 = -Infinity;
    for (const p of pts) {
      x0 = Math.min(x0, p.x);
      x1 = Math.max(x1, p.x);
      y0 = Math.min(y0, p.y);
      y1 = Math.max(y1, p.y);
    }
    const dx = x1 - x0;
    const dy = y1 - y0;
    let k = Math.min(
      dx > 0 ? (VIEW_W - 2 * PAD) / dx : Infinity,
      dy > 0 ? (VIEW_H - 2 * PAD) / dy : Infinity,
    );
    if (!Number.isFinite(k)) k = 1;
    k = Math.min(k, 2.2);
    return { k, x: VIEW_W / 2 - ((x0 + x1) / 2) * k, y: VIEW_H / 2 - ((y0 + y1) / 2) * k };
  });

  $effect(() => {
    const el = svgEl;
    if (!el) return;
    const behavior = zoom<SVGSVGElement, unknown>()
      .scaleExtent([0.05, 8])
      .on('zoom', (event) => {
        view = { k: event.transform.k, x: event.transform.x, y: event.transform.y };
      });
    zoomer = behavior;
    // Double-click is not a zoom here: a tap on a note is a selection.
    select(el).call(behavior).on('dblclick.zoom', null);
    const v = untrack(() => view);
    select(el).call(behavior.transform, zoomIdentity.translate(v.x, v.y).scale(v.k));
    return () => {
      select(el).on('.zoom', null);
      if (zoomer === behavior) zoomer = null;
    };
  });

  /** Frames the current scope again: opening the screen, switching scope or Reset zoom. */
  function resetView(): void {
    const f = fit;
    view = { ...f };
    if (svgEl && zoomer) {
      select(svgEl).call(zoomer.transform, zoomIdentity.translate(f.x, f.y).scale(f.k));
    }
  }

  let framedKey = '';
  $effect(() => {
    const key = scope === 'local' ? `local:${anchor ?? ''}` : 'vault';
    if (key === framedKey || points.size === 0) return;
    framedKey = key;
    resetView();
  });

  function zoomBy(factor: number): void {
    if (!svgEl || !zoomer) return;
    select(svgEl).call(zoomer.scaleBy, factor);
  }

  /** Notes whose dot lands inside the view box at the current zoom. */
  const inView = $derived.by(() => {
    const out: string[] = [];
    for (const n of visibleNodes) {
      const p = points.get(n.path);
      if (!p) continue;
      const vx = p.x * view.k + view.x;
      const vy = p.y * view.k + view.y;
      if (vx >= -20 && vx <= VIEW_W + 20 && vy >= -20 && vy <= VIEW_H + 20) out.push(n.path);
    }
    return out;
  });

  /** Below this many notes in view, names are readable: every one of them is labelled. */
  const LABEL_LIMIT = 40;
  const labelled = $derived.by(() => {
    const set = new SvelteSet<string>();
    // Show labels off means no labels at all, even the hovered or selected note and its neighbours
    // (D113, pi-review on #61); a filter query still labels its matches.
    if (!showLabels && query === '') return set;
    const all = showLabels && (scope === 'local' || inView.length <= LABEL_LIMIT);
    const inViewSet = all && scope === 'vault' ? new SvelteSet(inView) : null;
    for (const n of visibleNodes) {
      if (
        (showLabels && around.has(n.path)) ||
        (matches?.has(n.path) ?? false) ||
        (all && (!inViewSet || inViewSet.has(n.path)))
      ) {
        set.add(n.path);
      }
    }
    return set;
  });

  const empty = $derived(graph.nodes.length === 0);
  const oneNote = $derived(scoped.nodes.length === 1 && scoped.links.length === 0);
  const listRows = $derived(
    [...visibleNodes]
      .filter((n) => !matches || matches.has(n.path))
      .sort(
        (a, b) =>
          degree(b.path) - degree(a.path) ||
          a.title.localeCompare(b.title) ||
          a.path.localeCompare(b.path),
      ),
  );
  const graphLabel = $derived(
    `Note graph: ${visibleNodes.length} ${visibleNodes.length === 1 ? 'note' : 'notes'}, ${visibleLinks.length} ${visibleLinks.length === 1 ? 'link' : 'links'}`,
  );
</script>

<section class="graph-screen" aria-label="Graph">
  {#if loading && graph.nodes.length === 0}
    <div class="gempty">
      <h1>Graph</h1>
      <p class="note">Reading your notes.</p>
    </div>
  {:else if empty}
    <div class="gempty">
      <h1>Graph</h1>
      <p class="lead">Nothing to draw yet.</p>
      <button class="btn accent" type="button" onclick={() => session.openCapture()}>
        Write the first note
      </button>
    </div>
  {:else if scope === 'local' && oneNote}
    <div class="gempty">
      <h1>Graph around a note</h1>
      <svg class="glone" viewBox="0 0 320 130" role="img" aria-label="One note, no links yet">
        <circle cx="160" cy="46" r="26" fill="none" stroke="var(--accent-line)" />
        <circle cx="160" cy="46" r="8" fill="var(--accent)" />
        <text x="160" y="100" text-anchor="middle" fill="var(--ink-dim)" font-size="13">
          {scoped.nodes[0].title}
        </text>
      </svg>
      <p class="lead">Nothing links to this note yet, and it links nowhere.</p>
      <button class="btn" type="button" onclick={() => setScope('vault')}>Whole vault</button>
    </div>
  {:else if oneNote}
    <div class="gempty">
      <h1>Graph</h1>
      <svg class="glone" viewBox="0 0 320 130" role="img" aria-label="One note, no links yet">
        <circle cx="160" cy="46" r="26" fill="none" stroke="var(--accent-line)" />
        <circle cx="160" cy="46" r="8" fill="var(--accent)" />
        <text x="160" y="100" text-anchor="middle" fill="var(--ink-dim)" font-size="13">
          {scoped.nodes[0].title}
        </text>
      </svg>
      <p class="lead">
        One note so far, and nothing links to it. Links between notes show up here. Type [[ in a
        note to link another.
      </p>
      <button class="btn" type="button" onclick={() => void session.openNote(scoped.nodes[0].path)}>
        Back to the note
      </button>
    </div>
  {:else}
    <div class="gwrap">
      <aside class="gside">
        <h1>{scope === 'local' ? 'Graph around a note' : 'Graph'}</h1>
        <div class="seg" role="group" aria-label="Scope">
          <button type="button" aria-pressed={scope === 'vault'} onclick={() => setScope('vault')}>
            Whole vault
          </button>
          <button
            type="button"
            aria-pressed={scope === 'local'}
            disabled={!localCandidate}
            onclick={() => setScope('local')}
          >
            Around a note
          </button>
        </div>
        <div class="gfind">
          <Search size={15} aria-hidden="true" />
          <input
            type="text"
            aria-label="Filter notes"
            placeholder="Filter notes"
            autocomplete="off"
            spellcheck="false"
            bind:value={filter}
            onkeydown={onFilterKey}
          />
          {#if filter !== ''}
            <button
              class="btn icon sm"
              type="button"
              aria-label="Clear the filter"
              onclick={() => (filter = '')}
            >
              <X size={14} aria-hidden="true" />
            </button>
          {/if}
        </div>
        {#if matches}
          <p class="note" role="status">
            {matches.size} matching {matches.size === 1 ? 'note' : 'notes'}
          </p>
        {/if}
        <div>
          <h2 class="ghead2">Clusters</h2>
          <div class="lgs">
            {#each clusters as c (c.cluster)}
              {@const st = styles.get(c.cluster)}
              {#if st}
                <button
                  type="button"
                  class="lg"
                  aria-pressed={!hidden[c.cluster]}
                  aria-label={`${c.cluster || '(root)'}, ${c.count} ${c.count === 1 ? 'note' : 'notes'}`}
                  onclick={() => toggleCluster(c.cluster)}
                >
                  <svg viewBox="-8 -8 16 16" aria-hidden="true">
                    <circle r="5.5" fill={st.color} />
                  </svg>
                  <span>{c.cluster === '' ? '(root)' : c.cluster}</span>
                  <span class="n">{c.count}</span>
                </button>
              {/if}
            {/each}
          </div>
        </div>
        <div>
          <h2 class="ghead2">Help me connect</h2>
          <div class="gopts">
            <button
              class="fchip"
              type="button"
              aria-pressed={showSuggestions}
              onclick={() => (showSuggestions = !showSuggestions)}
            >
              <Sparkles size={14} aria-hidden="true" /> Suggested links
            </button>
            <button
              class="fchip"
              type="button"
              aria-pressed={showOrphans}
              onclick={() => (showOrphans = !showOrphans)}
            >
              <Zap size={14} aria-hidden="true" /> Orphans
            </button>
          </div>
        </div>
        <div class="gdisplay">
          <h2 class="ghead2">Display</h2>
          <div class="gswitch glabels">
            <button
              class="switch"
              type="button"
              role="switch"
              aria-checked={showLabels}
              aria-label="Show labels"
              onclick={() => (showLabels = !showLabels)}
            >
              <span></span>
            </button>
            <span>Show labels</span>
          </div>
          <div class="gswitch">
            <button
              class="switch"
              type="button"
              role="switch"
              aria-checked={listView}
              aria-label="List view"
              onclick={() => (listView = !listView)}
            >
              <span></span>
            </button>
            <span>List view</span>
          </div>
        </div>
        <p class="note ghelp">
          {orphanCount}
          {orphanCount === 1 ? 'note has' : 'notes have'} no links at all: tiny grey dots. Dashed grey
          lines cross clusters. Dashed amber lines are suggestions, and do not pull at all.
        </p>
      </aside>

      {#if listView}
        <div class="gcanvas glist">
          <table class="gtable">
            <caption class="sr-only">{graphLabel}</caption>
            <thead>
              <tr>
                <th scope="col">Note</th>
                <th scope="col">Folder</th>
                <th scope="col">Out</th>
                <th scope="col">In</th>
              </tr>
            </thead>
            <tbody>
              {#each listRows as n (n.path)}
                <tr class:sel={selected === n.path}>
                  <th scope="row">
                    <button type="button" class="grow" onclick={() => pick(n.path)}>
                      {n.title}
                    </button>
                  </th>
                  <td>{n.folder || '(root)'}</td>
                  <td>{scoped.out[n.path]?.length ?? 0}</td>
                  <td>{scoped.inn[n.path]?.length ?? 0}</td>
                </tr>
              {/each}
            </tbody>
          </table>
          {#if selNode}
            {@render card()}
          {/if}
        </div>
      {:else}
        <div class="gcanvas" data-noswipe bind:clientWidth={canvasW} bind:clientHeight={canvasH}>
          <svg
            class="g"
            viewBox="0 0 {VIEW_W} {VIEW_H}"
            preserveAspectRatio="xMidYMid meet"
            role="img"
            aria-label={graphLabel}
            bind:this={svgEl}
          >
            <g transform="translate({view.x} {view.y}) scale({view.k})">
              {#each visibleLinks as l (l.source + '\u0000' + l.target)}
                {@const a = points.get(l.source)}
                {@const b = points.get(l.target)}
                {#if a && b}
                  <line
                    class="edge"
                    class:cross={(clusterOfPath.get(l.source) ?? '') !==
                      (clusterOfPath.get(l.target) ?? '')}
                    class:hot={edgeHot(l)}
                    class:dim={edgeDimmed(l)}
                    x1={a.x}
                    y1={a.y}
                    x2={b.x}
                    y2={b.y}
                  />
                {/if}
              {/each}
              {#if showSuggestions && selNode}
                {@const from = points.get(selNode.path)}
                {#if from}
                  {#each shownSuggestions as s (s.path)}
                    {@const to = points.get(s.path)}
                    {#if to && !hidden[clusterOfPath.get(s.path) ?? '']}
                      <line class="edge sug" x1={from.x} y1={from.y} x2={to.x} y2={to.y} />
                    {/if}
                  {/each}
                {/if}
              {/if}
              {#each visibleNodes as n (n.path)}
                {@const pt = points.get(n.path)}
                {@const st = styles.get(n.cluster)}
                {@const deg = degree(n.path)}
                {@const orphan = isOrphan(n.path)}
                {#if pt && st}
                  {@const r = dotRadius(deg, orphan, scope === 'local')}
                  <circle
                    class="ndot"
                    class:sel={selected === n.path}
                    class:hot={hovered === n.path}
                    class:dim={nodeDimmed(n.path)}
                    class:ring={orphan && showOrphans}
                    cx={pt.x}
                    cy={pt.y}
                    r={r * unit}
                    fill={orphan ? 'var(--ink-faint)' : st.color}
                  />
                  <circle
                    class="nhit"
                    cx={pt.x}
                    cy={pt.y}
                    r={hitRadius(r) * unit}
                    fill="transparent"
                    role="presentation"
                    onclick={() => pick(n.path)}
                    onpointerenter={() => (hovered = n.path)}
                    onpointerleave={() => {
                      if (hovered === n.path) hovered = null;
                    }}
                  />
                {/if}
              {/each}
              {#each visibleNodes as n (n.path)}
                {#if labelled.has(n.path)}
                  {@const pt = points.get(n.path)}
                  {#if pt}
                    {@const deg = degree(n.path)}
                    {@const orphan = isOrphan(n.path)}
                    {@const r = dotRadius(deg, orphan, scope === 'local')}
                    <text
                      class="lbl"
                      class:dim={nodeDimmed(n.path)}
                      x={pt.x + (r + 4) * unit}
                      y={pt.y + 4 * unit}
                      font-size={11.5 * unit}
                    >
                      {n.title}
                    </text>
                  {/if}
                {/if}
              {/each}
            </g>
          </svg>
          <div class="gtools">
            <button
              class="btn icon sm"
              type="button"
              aria-label="Zoom in"
              onclick={() => zoomBy(1.4)}
            >
              <ZoomIn size={16} aria-hidden="true" />
            </button>
            <button
              class="btn icon sm"
              type="button"
              aria-label="Zoom out"
              onclick={() => zoomBy(1 / 1.4)}
            >
              <ZoomOut size={16} aria-hidden="true" />
            </button>
            <button class="btn icon sm" type="button" aria-label="Reset zoom" onclick={resetView}>
              <RotateCcw size={16} aria-hidden="true" />
            </button>
          </div>
          {#if selNode}
            {@render card()}
          {/if}
        </div>
      {/if}
    </div>
  {/if}
</section>

{#snippet card()}
  {@const node = selNode}
  {#if node}
    <div class="gcard" role="region" aria-label="Selected note">
      <h3>{node.title}</h3>
      <span class="note">
        {node.folder || '(root)'}{#if node.tags.length > 0}
          · {node.tags.map((t) => `#${t}`).join(' ')}{/if}
      </span>
      <span class="note">
        {scoped.out[node.path]?.length ?? 0} links out · {scoped.inn[node.path]?.length ?? 0} linked from
      </span>
      {#if showSuggestions && shownSuggestions.length > 0}
        <div class="gsugg">
          <span class="sgl"><Sparkles size={14} aria-hidden="true" /> Could link to</span>
          <ul>
            {#each shownSuggestions.slice(0, 3) as s (s.path)}
              {@const target = scoped.nodes.find((n) => n.path === s.path)}
              {#if target}
                <li>
                  <button
                    class="btn sm"
                    type="button"
                    aria-label={`Add [[${target.title}]] to the end of ${node.title}`}
                    onclick={() => void acceptSuggestion(s.path)}
                  >
                    + [[{target.title}]]
                  </button>
                  <span class="n">{Math.round(s.score * 100)}%</span>
                </li>
              {/if}
            {/each}
          </ul>
          <span class="note">One tap adds the link on its own line at the end of the note.</span>
        </div>
      {/if}
      <div class="row2">
        <button
          class="btn accent sm"
          type="button"
          onclick={() => void session.openNote(node.path)}
        >
          Open note
        </button>
        <button class="btn sm" type="button" onclick={() => showLocal(node.path)}>
          Show 1 hop
        </button>
        <button
          class="btn icon sm"
          type="button"
          aria-label="Close card"
          onclick={() => (selected = null)}
        >
          <X size={16} aria-hidden="true" />
        </button>
      </div>
    </div>
  {/if}
{/snippet}
