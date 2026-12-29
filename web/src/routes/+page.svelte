<script lang="ts">
  import { onMount } from 'svelte';

  import { InkSession } from '../lib/app/session.svelte';
  import { trackViewport } from '../lib/app/viewport';
  import Shell from '../lib/components/Shell.svelte';

  const session = new InkSession();

  onMount(() => {
    const stopViewport = trackViewport();
    void session.boot();
    return stopViewport;
  });
</script>

<Shell {session} />
