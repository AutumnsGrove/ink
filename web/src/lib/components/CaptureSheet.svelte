<script lang="ts">
  import { CalendarDays, Check, FilePlus, Folder, Send, X, Zap, ChevronDown } from '@lucide/svelte';
  import { onDestroy, onMount, tick, untrack } from 'svelte';

  import type { InkSession } from '../app/session.svelte';
  import { CAPTURE_DESTS, captureTarget, type CaptureDest } from '../app/capture';
  import type { Command } from '../app/commands';
  import type { Draft } from '../app/draft';
  import { folderCrumb } from '../app/folders';
  import { folderOf } from '../app/paths';
  import { applyTrigger, formatText, triggerInText, type TextCommand } from '../app/textedit';
  import { imageMediaType, MAX_ATTACHMENT_BYTES } from '../app/attachmentName';
  import { preLiftForKeyboard, releasePreLift } from '../app/viewport';
  import type { LinkTrigger, PickerOption } from '../app/wiki';
  import { dismissal, swipeable } from '../gesture/touch';
  import CommandList from './CommandList.svelte';
  import FormatBar from './FormatBar.svelte';
  import LinkPicker from './LinkPicker.svelte';

  let { session }: { session: InkSession } = $props();

  const kept = untrack(() => session.drafts.read());
  // A kept draft goes back to the folder it was headed for.
  if (kept) untrack(() => (session.captureFolder = kept.folder));

  let title = $state(kept?.title ?? '');
  let text = $state(kept?.text ?? '');
  let alsoLog = $state(kept?.alsoLog ?? false);
  let discardArmed = $state(false);
  let folderOpen = $state(false);
  let error = $state<string | null>(null);
  let saving = $state(false);
  let sheetEl = $state<HTMLElement | undefined>(undefined);
  let commandActive = $state(0);
  let textareaEl = $state<HTMLTextAreaElement | undefined>(undefined);
  let opener: HTMLElement | null = null;

  const dest = $derived(session.captureDest);
  const folder = $derived(session.captureFolder);

  // Picked photos wait here until Save (D119): Discard or closing without saving leaves nothing in the
  // vault. On Save each is written through session.saveAttachment and appended as `![[name]]`.
  type PendingPhoto = {
    file: File;
    name: string;
    url: string;
    /** Set once the bytes are written on a save attempt, so a retry never writes a second copy. */
    saved?: { path: string; name: string };
  };
  let photos = $state<PendingPhoto[]>([]);

  const dirty = $derived(title.trim() !== '' || text.trim() !== '' || photos.length > 0);

  // A slash typed into an EMPTY sheet turns it into the command list (D98). A typed title or a draft in
  // the box is never hidden or thrown away by it: the mode is entered only from nothing and left as soon
  // as the slash goes. The slash text is a query, never part of the kept draft.
  let commandMode = $state(false);
  // Start from the text the sheet mounted with: a kept draft that happens to begin with `/` (a path, with
  // its title since cleared) is a draft, not a slash typed into an empty box, and must never be dropped.
  let lastText = untrack(() => text);

  $effect(() => {
    const now = text;
    const was = lastText;
    lastText = now;
    if (!commandMode) {
      const entered = was === '' && now.startsWith('/') && !now.includes('\n') && title === '';
      if (entered) commandMode = true;
      return;
    }
    if (!now.startsWith('/') || now.includes('\n')) commandMode = false;
  });

  const commandQuery = $derived(commandMode ? text.slice(1).trim() : '');
  const commandSections = $derived(commandMode ? session.paletteSections(commandQuery) : []);
  const commandFlat = $derived(commandSections.flatMap((s) => s.commands));

  $effect(() => {
    if (commandActive >= commandFlat.length) {
      commandActive = Math.max(0, commandFlat.length - 1);
    }
  });

  /** Runs a command picked in the `/` list: the slash text was a query, so the draft starts clean. */
  async function runSlashCommand(cmd: Command | undefined): Promise<void> {
    if (!cmd) return;
    text = '';
    title = '';
    error = null;
    // The slash text was a query, not a draft; drop the kept copy at once so a sheet reopened in the
    // same tick (a Capture command) starts empty.
    session.drafts.keep(null);
    session.closeCapture();
    await session.runCommand(cmd.id);
  }

  /** In `/` mode the arrows move and Enter runs; the textarea still edits the filter. With the
   * link picker open (and not in `/` mode) the same arrows, Enter/Tab and Escape drive the picker. */
  function onTextKeydown(event: KeyboardEvent): void {
    if (!commandMode && pickerVisible && !event.metaKey && !event.ctrlKey && !event.altKey) {
      if (event.key === 'ArrowDown') {
        event.preventDefault();
        event.stopPropagation();
        const n = pickerOptions.length;
        pickerSelected = n === 0 ? 0 : (pickerSelected + 1) % n;
        return;
      }
      if (event.key === 'ArrowUp') {
        event.preventDefault();
        event.stopPropagation();
        const n = pickerOptions.length;
        pickerSelected = n === 0 ? 0 : (pickerSelected + n - 1) % n;
        return;
      }
      if (event.key === 'Enter' || event.key === 'Tab') {
        if (acceptPickerKey()) {
          event.preventDefault();
          event.stopPropagation();
          return;
        }
      }
      if (event.key === 'Escape') {
        if (dismissPickerKey()) {
          event.preventDefault();
          event.stopPropagation();
          return;
        }
      }
    }
    if (!commandMode || event.metaKey || event.ctrlKey || event.altKey) return;
    if (event.key === 'ArrowDown') {
      event.preventDefault();
      const n = commandFlat.length;
      commandActive = n === 0 ? 0 : (commandActive + 1) % n;
    } else if (event.key === 'ArrowUp') {
      event.preventDefault();
      const n = commandFlat.length;
      commandActive = n === 0 ? 0 : (commandActive + n - 1) % n;
    } else if (event.key === 'Enter' && !event.shiftKey) {
      event.preventDefault();
      void runSlashCommand(commandFlat[commandActive]);
    } else if (event.key === 'Escape') {
      // Back to writing: never the sheet's own Escape, which would close it.
      event.preventDefault();
      event.stopPropagation();
      text = '';
      focusBox();
    }
  }

  // The `[[` / `![[` / `#` picker inside the capture box (D119), the editor's own LinkPicker and
  // resolution: notes, attachments, tags and create-new, keyboard-driven, anchored under the box.
  let pickerTrigger = $state<LinkTrigger | null>(null);
  let pickerOptions = $state<PickerOption[]>([]);
  let pickerSelected = $state(0);
  let pickerLabel = $state('Link to a note or create one');
  let pickerDismissedAt = $state(-1);
  let pickerToken = 0;
  let pickerTimer: ReturnType<typeof setTimeout> | null = null;

  const pickerVisible = $derived(
    !commandMode &&
      pickerTrigger !== null &&
      pickerOptions.length > 0 &&
      pickerDismissedAt !== pickerTrigger.start,
  );

  function clearPickerTimer(): void {
    if (pickerTimer) {
      clearTimeout(pickerTimer);
      pickerTimer = null;
    }
  }

  function closePicker(): void {
    clearPickerTimer();
    pickerToken++;
    pickerTrigger = null;
    pickerOptions = [];
    pickerSelected = 0;
  }

  function sameTrigger(a: LinkTrigger, b: LinkTrigger): boolean {
    return (
      a.kind === b.kind &&
      a.start === b.start &&
      a.end === b.end &&
      a.query === b.query &&
      a.embed === b.embed
    );
  }

  async function refreshPicker(trigger: LinkTrigger, token: number): Promise<void> {
    clearPickerTimer();
    pickerOptions = [];
    pickerSelected = 0;
    if (trigger.kind === 'tag') {
      pickerLabel = 'Tags';
      const options = await session.pickerTags(trigger.query, text);
      if (token !== pickerToken) return;
      pickerOptions = options;
      return;
    }
    pickerLabel = trigger.embed ? 'Embed a note or file' : 'Link to a note or create one';
    const local = await session.pickerLocal(trigger.query, trigger.embed, linkSource);
    if (token !== pickerToken) return;
    pickerOptions = session.pickerMerge(local.local, [], local.files, local.create);
    const query = trigger.query;
    if (query.trim() === '' || (typeof navigator !== 'undefined' && !navigator.onLine)) return;
    pickerTimer = setTimeout(() => {
      pickerTimer = null;
      void session.pickerRemote(query).then((remote) => {
        if (token !== pickerToken || remote.length === 0) return;
        const merged = session.pickerMerge(local.local, remote, local.files, local.create);
        pickerOptions = merged;
        if (pickerSelected >= merged.length) pickerSelected = Math.max(merged.length - 1, 0);
      });
    }, 120);
  }

  /** Reads the trigger under the textarea caret and opens/updates/closes the picker to match. */
  function syncPicker(): void {
    if (commandMode) {
      if (pickerTrigger) closePicker();
      return;
    }
    const el = textareaEl;
    if (!el) return;
    const trigger = triggerInText(el.value, el.selectionStart);
    if (!trigger) {
      pickerDismissedAt = -1;
      if (pickerTrigger) closePicker();
      return;
    }
    if (pickerDismissedAt === trigger.start) {
      pickerTrigger = trigger;
      return;
    }
    if (pickerTrigger && sameTrigger(pickerTrigger, trigger)) {
      pickerTrigger = trigger;
      return;
    }
    pickerDismissedAt = -1;
    pickerTrigger = trigger;
    pickerOptions = [];
    pickerSelected = 0;
    const token = ++pickerToken;
    void refreshPicker(trigger, token);
  }

  async function applyPickerInsert(trigger: LinkTrigger, insert: string): Promise<void> {
    const next = applyTrigger(text, trigger, insert);
    text = next.value;
    closePicker();
    await tick();
    focusBox();
    textareaEl?.setSelectionRange(next.caret, next.caret);
  }

  function acceptPicker(index: number): void {
    if (!pickerVisible) return;
    const option = pickerOptions[index];
    const trigger = pickerTrigger;
    if (!option || !trigger) return;
    if (option.type === 'create') {
      const token = pickerToken;
      void session.createLinkedNote(option.insert, linkSource).then((res) => {
        if (!res.ok) {
          if (pickerToken === token) {
            session.toast = { message: res.error };
            closePicker();
          }
          return;
        }
        if (pickerToken !== token) return;
        void applyPickerInsert(trigger, option.insert);
      });
      return;
    }
    void applyPickerInsert(trigger, option.insert);
  }

  function acceptPickerKey(): boolean {
    if (!pickerVisible) return false;
    acceptPicker(pickerSelected);
    return true;
  }

  function dismissPickerKey(): boolean {
    if (!pickerVisible) return false;
    pickerDismissedAt = pickerTrigger?.start ?? -1;
    clearPickerTimer();
    pickerToken++;
    return true;
  }

  /** Runs one FormatBar command against the textarea selection (the editor's markdown semantics). */
  async function runFormat(name: string): Promise<void> {
    const el = textareaEl;
    if (!el) return;
    const out = formatText(
      { value: el.value, start: el.selectionStart, end: el.selectionEnd },
      name as TextCommand,
    );
    text = out.value;
    await tick();
    focusBox();
    textareaEl?.setSelectionRange(out.start, out.end);
    syncPicker();
  }

  /** Adds picked photos as pending chips; they are written to the vault only on Save (D119). */
  function addPhotos(files: FileList): void {
    error = null;
    for (const file of Array.from(files)) {
      if (!imageMediaType(file.name, file.type)) {
        error = 'That is not an image Inky stores (PNG, JPEG, GIF or WebP).';
        continue;
      }
      if (file.size === 0) {
        error = 'That image is empty.';
        continue;
      }
      if (file.size > MAX_ATTACHMENT_BYTES) {
        error = 'That image is over the 64 MiB cap.';
        continue;
      }
      photos = [...photos, { file, name: file.name, url: URL.createObjectURL(file) }];
    }
  }

  function removePhoto(index: number): void {
    const gone = photos[index];
    if (gone) URL.revokeObjectURL(gone.url);
    photos = photos.filter((_, i) => i !== index);
  }

  // Every change is kept at once (D95), and an open draft still holds off an update's reload.
  $effect(() => {
    session.captureDraftDirty = dirty;
    session.drafts.keep(snapshot());
  });

  // Typing again withdraws a half-confirmed Discard.
  $effect(() => {
    void title;
    void text;
    discardArmed = false;
  });

  function discard(): void {
    if (!discardArmed) {
      discardArmed = true;
      return;
    }
    title = '';
    text = '';
    alsoLog = false;
    error = null;
    for (const p of photos) URL.revokeObjectURL(p.url);
    photos = [];
    closePicker();
    focusBox();
  }
  const todayPath = $derived(session.todayInfo?.path ?? 'today');
  const offline = $derived(session.syncDot === 'offline');
  // A create row names and creates a new note relative to the capture's own destination folder (D119):
  // the New note folder, Inbox for Fleeting, or the daily note's folder for Today — not whatever note
  // happens to be open behind the sheet.
  const linkFolder = $derived(
    dest === 'note' ? folder : dest === 'fleeting' ? 'Inbox' : folderOf(todayPath),
  );
  const linkSource = $derived(linkFolder === '' ? '' : `${linkFolder}/`);

  const destIcons = { note: FilePlus, fleeting: Zap, today: CalendarDays } as const;
  const destPhrase: Record<CaptureDest, string> = {
    note: 'a new note',
    fleeting: 'the slip box',
    today: "today's note",
  };

  const folders = $derived.by(() => {
    // The vault root is always offered, under its visible name (D96).
    const all: string[] = ['', 'Inbox'];
    const add = (value: string): void => {
      if (!all.includes(value)) all.push(value);
    };
    for (const n of session.notes) {
      const at = n.path.lastIndexOf('/');
      if (at <= 0) continue;
      const parts = n.path.slice(0, at).split('/');
      for (let i = 1; i <= parts.length; i++) add(parts.slice(0, i).join('/'));
    }
    if (folder.trim() !== '') add(folder.replace(/^\/+|\/+$/g, ''));
    return all.sort((a, b) => {
      if (a === '' || b === '') return a === b ? 0 : a === '' ? -1 : 1;
      return a.localeCompare(b);
    });
  });

  /** Focus without asking iOS to scroll the page (D120); the sheet itself sits above the keyboard. */
  function focusBox(): void {
    textareaEl?.focus({ preventScroll: true });
  }

  onMount(() => {
    opener = document.activeElement as HTMLElement | null;
    focusBox();
  });

  onDestroy(() => {
    session.captureDraftDirty = false;
    clearPickerTimer();
    releasePreLift();
    for (const p of photos) URL.revokeObjectURL(p.url);
    opener?.focus({ preventScroll: true });
  });

  function pickDest(id: CaptureDest): void {
    session.rememberCaptureDest(id);
    folderOpen = false;
    error = null;
    focusBox();
  }

  function pickFolder(next: string): void {
    session.captureFolder = next;
    folderOpen = false;
    error = null;
    focusBox();
  }

  function snapshot(): Draft {
    // The slash query is a command filter, not words: it never reaches the kept draft.
    return { title, text: commandMode ? '' : text, folder: session.captureFolder, alsoLog };
  }

  /**
   * Removes the attachments this save attempt wrote, dropping the chips' saved result only for the ones
   * actually removed: an attachment that was already pushed (or could not be removed) stays live, and
   * its chip keeps `saved` so a retry reuses it instead of writing a suffixed copy.
   */
  async function cleanupWritten(
    written: { file: File; path: string; name: string }[],
  ): Promise<void> {
    for (const entry of written) {
      if (await session.removeAttachment(entry.path)) {
        photos = photos.map((p) => (p.file === entry.file ? { ...p, saved: undefined } : p));
      }
    }
  }

  async function save(): Promise<void> {
    if (saving) return;
    // The chips present when Save was pressed; a chip picked while this save is in flight is left alone.
    const picked = photos.slice();
    if (text.trim() === '' && picked.length === 0) return;
    const sent = snapshot();
    const destNow = dest;
    const baseText = sent.text.replace(/\r\n/g, '\n').trim();
    const placeholder = baseText === '' && picked.length > 0 ? 'photo' : baseText;
    // Validate the target before writing any photo: a refused title must not leave attachments behind.
    if (placeholder === '') {
      error = 'Write something to capture first.';
      return;
    }
    if (destNow !== 'today') {
      const target = captureTarget({
        titleInput: destNow === 'fleeting' ? '' : sent.title,
        text: placeholder,
        folder: destNow === 'fleeting' ? 'Inbox' : sent.folder,
        existingPaths: session.notes.map((n) => n.path),
      });
      if (!target.ok) {
        error = target.error;
        return;
      }
    }
    saving = true;
    error = null;
    // The opening this save belongs to. Comparing at resolution detects a close/reopen while it was in
    // flight without misfiring on a reopen that happened before Save (the sheet can stay mounted across
    // its own slash-command reopen, D119).
    const startedAt = session.captureGeneration;
    const written: { file: File; path: string; name: string }[] = [];
    const embeds: string[] = [];
    for (const photo of picked) {
      let saved = photo.saved;
      if (!saved) {
        const res = await session.saveAttachment(photo.file, false);
        if (!res.ok) {
          // Keep `saving` true until cleanup finishes, so no retry can start mid-removal.
          await cleanupWritten(written);
          error = res.error;
          saving = false;
          return;
        }
        saved = { path: res.path, name: res.name };
        written.push({ file: photo.file, path: res.path, name: res.name });
        // Stamp the chip at once so a cleanup that cannot remove the file still lets a retry reuse it.
        photos = photos.map((p) => (p.file === photo.file ? { ...p, saved } : p));
      }
      embeds.push(`![[${saved.name}]]`);
    }
    let outText = sent.text;
    if (embeds.length > 0) {
      const base = sent.text.replace(/\r\n/g, '\n').trimEnd();
      outText = base === '' ? embeds.join('\n') : `${base}\n\n${embeds.join('\n')}`;
    }
    const captureError = await session.capture({
      dest: destNow,
      title: sent.title,
      text: outText,
      folder: sent.folder,
      alsoLog: destNow === 'today' ? false : sent.alsoLog,
    });
    if (captureError !== null) {
      // Still `saving` while cleanup runs: a retry must not start against attachments being removed.
      await cleanupWritten(written);
      error = captureError;
      saving = false;
      return;
    }
    saving = false;
    // Saved: consume the photos that were sent, leaving any chip picked while the save was in flight.
    const sentFiles = new Set(picked.map((p) => p.file));
    for (const p of photos) if (sentFiles.has(p.file)) URL.revokeObjectURL(p.url);
    photos = photos.filter((p) => !sentFiles.has(p.file));
    // Changed means this sheet's own fields moved on, a newer kept draft exists, or the sheet was closed
    // and reopened while the save was in flight (a reopened sheet can hold pending photo chips that the
    // draft store knows nothing about).
    const sentSnap = JSON.stringify(sent);
    const draftNow = session.drafts.read();
    const changed =
      JSON.stringify(snapshot()) !== sentSnap ||
      JSON.stringify(draftNow ?? sent) !== sentSnap ||
      session.captureGeneration !== startedAt;
    // A chip picked while Save was in flight keeps the sheet open. The words it already captured are
    // cleared when they did not change, so saving the late chip does not repeat the whole capture.
    if (photos.length > 0) {
      if (!changed) {
        title = '';
        text = '';
        session.drafts.keep(null);
        return;
      }
      error = 'Saved. What you changed since then is still here.';
      return;
    }
    // Only what was sent is forgotten. Anything changed meanwhile, here or in a reopened sheet, stays.
    if (changed) {
      error = 'Saved. What you changed since then is still here.';
      return;
    }
    session.drafts.keep(null);
    session.closeCapture();
  }

  /** Swipe down to close (D94); the words are kept like any other close (D95). */
  const swipeDown = () =>
    dismissal(
      () => sheetEl,
      ['down'],
      () => session.closeCapture(),
    );

  function onKeydown(event: KeyboardEvent): void {
    if (event.key === 'Escape' && !commandMode) {
      event.preventDefault();
      event.stopPropagation();
      session.closeCapture();
      return;
    }
    if ((event.metaKey || event.ctrlKey) && event.key === 'Enter') {
      // Sending in command mode would store the slash query as a note: swallow the shortcut instead.
      event.preventDefault();
      if (!commandMode) void save();
      return;
    }
    if (event.key === 'Tab' && sheetEl) {
      const nodes = [
        ...sheetEl.querySelectorAll<HTMLElement>(
          'button:not([disabled]), input:not([disabled]), textarea:not([disabled])',
        ),
      ].filter((el) => el.offsetParent !== null);
      if (nodes.length === 0) return;
      const first = nodes[0];
      const last = nodes[nodes.length - 1];
      if (event.shiftKey && document.activeElement === first) {
        event.preventDefault();
        last.focus();
      } else if (!event.shiftKey && document.activeElement === last) {
        event.preventDefault();
        first.focus();
      }
    }
  }
</script>

<svelte:window onkeydown={onKeydown} />

<div
  class="scrim capture-scrim"
  role="presentation"
  use:swipeable={swipeDown}
  onclick={() => session.closeCapture()}
></div>
<div
  class="capture-sheet"
  role="dialog"
  aria-modal="true"
  aria-label="Quick capture"
  bind:this={sheetEl}
  use:swipeable={swipeDown}
>
  <div class="grab" aria-hidden="true"></div>
  <header class="capture-head">
    <h2>Capture</h2>
    <div class="seg capseg" role="group" aria-label="Where it goes">
      {#each CAPTURE_DESTS as d (d.id)}
        {@const Icon = destIcons[d.id]}
        <button type="button" aria-pressed={dest === d.id} onclick={() => pickDest(d.id)}>
          <Icon size={15} aria-hidden="true" />
          <span>{d.label}</span>
        </button>
      {/each}
    </div>
    <button
      class="btn sm icon"
      type="button"
      aria-label="Close"
      onclick={() => session.closeCapture()}
    >
      <X size={18} aria-hidden="true" />
    </button>
  </header>

  <div class="capture-body" class:cap-commands={commandMode}>
    {#if dest === 'note' && !commandMode}
      <input
        class="capture-title"
        type="text"
        aria-label="Title"
        placeholder="Title, or leave empty to use the first line"
        autocomplete="off"
        bind:value={title}
        onfocus={() => closePicker()}
        onpointerdown={() => preLiftForKeyboard()}
      />
    {/if}
    <textarea
      aria-label={commandMode ? 'Command' : 'What do you want to capture?'}
      placeholder={commandMode
        ? 'Type a command'
        : `Type a thought. It becomes ${destPhrase[dest]}.`}
      bind:value={text}
      bind:this={textareaEl}
      onkeydown={onTextKeydown}
      oninput={() => syncPicker()}
      onkeyup={() => syncPicker()}
      onclick={() => syncPicker()}
      onpointerdown={() => preLiftForKeyboard()}></textarea>

    {#if pickerVisible && pickerTrigger}
      <LinkPicker
        inline
        options={pickerOptions}
        selected={pickerSelected}
        left={0}
        top={0}
        width={0}
        maxHeight={240}
        label={pickerLabel}
        onpick={(index) => acceptPicker(index)}
        onhover={(index) => (pickerSelected = index)}
      />
    {/if}

    {#if commandMode}
      <div class="pal-res cap-pal" role="listbox" aria-label="Commands">
        {#if commandSections.length === 0}
          <p class="note">No command matches. Delete the slash to go back to writing.</p>
        {:else}
          <CommandList
            sections={commandSections}
            active={commandActive}
            pinned={session.palettePins}
            pinable
            idPrefix="cap"
            onrun={(cmd) => void runSlashCommand(cmd)}
            onpin={(cmd) => session.pinCommand(cmd.id)}
            onhover={(i) => (commandActive = i)}
          />
        {/if}
      </div>
      <div class="capture-actions">
        <span class="faint capture-hint">
          Arrows move, Enter runs. Delete the slash to go back to writing.
        </span>
      </div>
    {:else}
      {#if photos.length > 0}
        <div class="photo-strip" role="group" aria-label="Photos to attach">
          {#each photos as photo, i (photo.url)}
            <span class="photo-chip">
              <img class="thumb" src={photo.url} alt="" />
              <span class="pname">{photo.name}</span>
              <button
                class="remove"
                type="button"
                aria-label={`Remove ${photo.name}`}
                onclick={() => removePhoto(i)}
              >
                ×
              </button>
            </span>
          {/each}
        </div>
      {/if}
      <FormatBar onCommand={(name) => void runFormat(name)} onPhoto={(files) => addPhotos(files)} />
      <div class="capture-meta">
        {#if dest === 'note'}
          <div class="fpick-wrap">
            <button
              class="fpick"
              type="button"
              aria-haspopup="listbox"
              aria-expanded={folderOpen}
              aria-label={`Folder: ${folderCrumb(folder)}`}
              onclick={() => (folderOpen = !folderOpen)}
            >
              <Folder size={15} aria-hidden="true" />
              <span>{folderCrumb(folder)}</span>
              <ChevronDown size={14} aria-hidden="true" />
            </button>
            {#if folderOpen}
              <div class="fmenu" role="listbox" aria-label="Folder">
                {#each folders as f (f)}
                  <button
                    type="button"
                    role="option"
                    aria-selected={f === folder}
                    onclick={() => pickFolder(f)}
                  >
                    {#if f === folder}
                      <Check size={15} aria-hidden="true" />
                    {:else}
                      <Folder size={15} aria-hidden="true" />
                    {/if}
                    <span>{folderCrumb(f)}</span>
                  </button>
                {/each}
                <p class="faint">
                  New folders: type a path in the title, such as Ideas/Drafts/Name.
                </p>
              </div>
            {/if}
          </div>
        {:else if dest === 'fleeting'}
          <span class="fpick static">
            <Folder size={15} aria-hidden="true" />
            <span>Inbox, waits in the slip box</span>
          </span>
        {:else}
          <span class="fpick static">
            <CalendarDays size={15} aria-hidden="true" />
            <span>{todayPath}</span>
          </span>
        {/if}
        <span class="grow"></span>
        {#if offline}<span class="tag">Offline, will queue</span>{/if}
      </div>

      {#if dest !== 'today'}
        <div class="capture-log">
          <button
            class="switch"
            type="button"
            role="switch"
            aria-checked={alsoLog}
            aria-label="Also log it in today's journal"
            onclick={() => (alsoLog = !alsoLog)}
          >
            <span></span>
          </button>
          <span>Also log it in today's journal under the date</span>
        </div>
      {/if}

      {#if error}<p class="capture-error" role="alert">{error}</p>{/if}

      <div class="capture-actions">
        <span class="faint capture-hint">
          Cmd/Ctrl+Enter sends. The day comes from your home time zone.
        </span>
        {#if dirty}
          <button class="btn sm" class:danger={discardArmed} type="button" onclick={discard}>
            {discardArmed ? 'Tap again to discard' : 'Discard'}
          </button>
        {/if}
        <button
          class="btn accent"
          type="button"
          disabled={(text.trim() === '' && photos.length === 0) || saving}
          onclick={() => void save()}
        >
          <Send size={15} aria-hidden="true" />
          Save
        </button>
      </div>
    {/if}
  </div>
</div>
