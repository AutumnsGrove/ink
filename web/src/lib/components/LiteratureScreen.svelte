<script lang="ts">
  import { filterShelf, kindLabel, shelfChips, shelfMeta, sortShelf } from '../app/literature';
  import type { InkSession } from '../app/session.svelte';

  let { session }: { session: InkSession } = $props();

  /** The pressed kind chip; '' is All. */
  let kind = $state('');

  const items = $derived(sortShelf(session.literature));
  const chips = $derived(shelfChips(items));
  /** The chip only counts while its kind is still on the shelf (a sync can empty one). */
  const active = $derived(chips.some((chip) => chip.kind === kind) ? kind : '');
  const shown = $derived(filterShelf(items, active));
  const count = $derived(items.length.toLocaleString('en-US'));
</script>

<section class="prefs literature-screen" aria-label="Literature">
  <h1>Literature</h1>
  {#if items.length === 0}
    <p class="note"><b>Nothing saved here yet.</b></p>
    <p class="note">
      Things Harbor and Glimmer send land in <code>Literature/</code> and show up here on the next sync.
    </p>
  {:else}
    <p class="dim lit-sub">
      {count} things you read, listened to or watched · saved into <code>Literature/</code>
    </p>
    <div class="chips" role="group" aria-label="Kind filters">
      <button class="fchip" type="button" aria-pressed={active === ''} onclick={() => (kind = '')}>
        All <span class="lit-count">{items.length}</span>
      </button>
      {#each chips as chip (chip.kind)}
        <button
          class="fchip"
          type="button"
          aria-pressed={active === chip.kind}
          onclick={() => (kind = chip.kind)}
        >
          {chip.label} <span class="lit-count">{chip.count}</span>
        </button>
      {/each}
    </div>
    <div class="results">
      {#each shown as it (it.path)}
        <button class="srow lit-row" type="button" onclick={() => void session.openNote(it.path)}>
          <span class="lit-top">
            <span class="srow-title">{it.title}</span>
            {#if it.kind !== ''}<span class="lit-kind">{it.kind}</span>{/if}
          </span>
          <span class="srow-path">{shelfMeta(it)}</span>
          {#if it.snippet}
            <span class="srow-snippet lit-snippet">{it.snippet}</span>
          {/if}
          {#if it.progress && it.progress > 0}
            <span class="lit-progress">
              <span class="lit-bar" aria-hidden="true">
                <span class="lit-fill" style="width: {it.progress}%"></span>
              </span>
              <span class="lit-pct">{it.progress}%</span>
            </span>
          {/if}
          {#if it.tags.length > 0}
            <span class="lit-tags">
              {#each it.tags as tag (tag)}<span class="lit-tag">#{tag}</span>{/each}
            </span>
          {/if}
        </button>
      {/each}
    </div>
    {#if active !== '' && shown.length === 0}
      <p class="note">Nothing in {kindLabel(active)} yet.</p>
    {/if}
  {/if}
</section>
