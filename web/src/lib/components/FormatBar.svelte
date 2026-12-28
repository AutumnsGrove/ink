<script lang="ts">
  import { ImagePlus } from '@lucide/svelte';

  let {
    onCommand,
    onPhoto,
  }: {
    onCommand: (name: string) => void;
    onPhoto?: (files: FileList) => void;
  } = $props();

  let photoInput = $state<HTMLInputElement | undefined>(undefined);

  const buttons = [
    { id: 'bold', label: 'B', title: 'Bold' },
    { id: 'italic', label: 'I', title: 'Italic' },
    { id: 'highlight', label: '==', title: 'Highlight' },
    { id: 'code', label: '`', title: 'Inline code' },
    { id: 'link', label: '[[', title: 'Link to a note' },
    { id: 'tag', label: '#', title: 'Tag' },
    { id: 'task', label: '[ ]', title: 'Task' },
    { id: 'callout', label: '>!', title: 'Callout' },
    { id: 'margin', label: '[^]', title: 'Margin note' },
  ];
</script>

<div class="format-bar" role="toolbar" aria-label="Formatting">
  {#each buttons as b (b.id)}
    <button type="button" aria-label={b.title} title={b.title} onclick={() => onCommand(b.id)}>
      {b.label}
    </button>
  {/each}
  {#if onPhoto}
    <button
      class="photo-btn"
      type="button"
      aria-label="Attach photo"
      title="Attach photo"
      onclick={() => photoInput?.click()}
    >
      <ImagePlus size={15} aria-hidden="true" />
      <span>Photo</span>
    </button>
    <input
      bind:this={photoInput}
      class="photo-input"
      type="file"
      accept="image/png,image/jpeg,image/webp,image/gif"
      multiple
      hidden
      onchange={(event) => {
        const input = event.currentTarget as HTMLInputElement;
        const files = input.files;
        if (files && files.length > 0) onPhoto(files);
        input.value = '';
      }}
    />
  {/if}
</div>
