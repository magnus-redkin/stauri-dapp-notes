<script>
  // Notes: the list, the search and an editor that saves itself.
  //
  // Every save is a record in Stauri's append-only log, and the host pushes it
  // to the sync channel: one save per keystroke would flood both. A change is
  // therefore written after 1.5 s of typing silence, and forced out when the
  // note is closed, another note is opened, or the page is hidden.
  //
  // The list is the editor's sibling, not its neighbour: an open note expands
  // in place, Keep-style, so the user never loses the list.
  import { call } from './bridge.js';

  /** Note whose editor is open; a new note has an empty id. */
  let editing = $state(null);
  let notes = $state([]);
  let query = $state('');
  let isLoading = $state(true);
  let error = $state('');
  /** `saved` | `typing` | `saving` | `error`. */
  let status = $state('saved');
  /** Title and body as the last save sent them; the diff decides whether to save. */
  let savedSnapshot = '';
  let saveTimer = 0;
  let searchTimer = 0;
  let searchInput = $state(null);

  const AUTOSAVE_MS = 1500;

  function snapshot(note) {
    return JSON.stringify([note.title, note.body]);
  }

  async function callList() {
    return call('note_list', { query });
  }

  async function load({ quiet = false } = {}) {
    if (!quiet) isLoading = true;
    try {
      notes = await callList();
      error = '';
    } catch (e) {
      error = String(e.message ?? e);
    } finally {
      if (!quiet) isLoading = false;
    }
  }

  function scheduleSave() {
    if (!editing) return;
    status = 'typing';
    clearTimeout(saveTimer);
    saveTimer = setTimeout(() => void flush(), AUTOSAVE_MS);
  }

  /**
   * Writes the open note, if it changed.
   *
   * Returns a promise the callers await before closing the editor; the debounce
   * path ignores it. A new note learns its id from the host's answer — that id
   * is what makes the next change an update instead of a second note.
   */
  async function flush() {
    clearTimeout(saveTimer);
    const draft = editing;
    if (!draft) return;
    if (!draft.id && !draft.title.trim() && !draft.body.trim()) return;
    if (snapshot(draft) === savedSnapshot) {
      status = 'saved';
      return;
    }
    status = 'saving';
    try {
      const saved = await call('note_put', {
        id: draft.id,
        title: draft.title,
        body: draft.body,
      });
      savedSnapshot = snapshot(draft);
      if (!draft.id && saved && saved.id) draft.id = saved.id;
      status = 'saved';
      error = '';
      notes = await callList();
    } catch (e) {
      status = 'error';
      error = String(e.message ?? e);
    }
  }

  function resetEditor() {
    clearTimeout(saveTimer);
    editing = null;
    savedSnapshot = '';
    status = 'saved';
  }

  async function closeEditor() {
    await flush();
    resetEditor();
  }

  function startNew() {
    if (editing) void closeEditor();
    savedSnapshot = '';
    status = 'saved';
    editing = { id: '', title: '', body: '' };
  }

  function startEdit(note) {
    if (editing && editing.id === note.id) return;
    // The open note is written out first: `flush` reads `editing` synchronously,
    // so replacing it right after is safe.
    if (editing) void flush();
    editing = { id: note.id, title: note.title, body: note.body };
    savedSnapshot = snapshot(editing);
    status = 'saved';
    error = '';
  }

  async function remove(note) {
    if (!confirm(`Delete "${note.title || 'Untitled note'}"?`)) return;
    if (editing && editing.id === note.id) resetEditor();
    try {
      await call('note_remove', { id: note.id });
      error = '';
      notes = await callList();
    } catch (e) {
      error = String(e.message ?? e);
    }
  }

  function search() {
    clearTimeout(searchTimer);
    searchTimer = setTimeout(() => void load({ quiet: true }), 200);
  }

  function onKeydown(event) {
    const inField =
      event.target instanceof HTMLElement &&
      event.target.closest('input, textarea, [contenteditable="true"]');
    if ((event.metaKey || event.ctrlKey) && event.key.toLowerCase() === 'n') {
      event.preventDefault();
      startNew();
      return;
    }
    if (event.key === '/' && !inField) {
      event.preventDefault();
      searchInput?.focus();
      return;
    }
    if (event.key === 'Escape' && editing) {
      void closeEditor();
      return;
    }
    if ((event.metaKey || event.ctrlKey) && event.key === 'Enter' && editing) {
      event.preventDefault();
      void flush();
    }
  }

  // Leaving the page must not lose the last second of typing.
  function flushNow() {
    void flush();
  }
  document.addEventListener('visibilitychange', () => {
    if (document.visibilityState === 'hidden') flushNow();
  });
  window.addEventListener('pagehide', flushNow);

  function when(ms) {
    const d = new Date(ms);
    return d.toLocaleString(undefined, {
      year: 'numeric', month: 'short', day: 'numeric',
      hour: '2-digit', minute: '2-digit',
    });
  }

  function snippet(text) {
    const flat = (text || '').replace(/\s+/g, ' ').trim();
    return flat.length > 160 ? `${flat.slice(0, 160)}…` : flat;
  }

  const statusText = $derived(
    status === 'typing'
      ? 'Editing…'
      : status === 'saving'
        ? 'Saving…'
        : status === 'error'
          ? 'Not saved'
          : 'Saved',
  );

  load();
</script>

<svelte:window onkeydown={onKeydown} />

<main>
  <header class="bar">
    <h1>Notes</h1>
    <span class="status" class:error={status === 'error'} aria-live="polite">{statusText}</span>
    <button class="primary" onclick={startNew}>+ New note</button>
  </header>

  <section class="search">
    <input
      bind:this={searchInput}
      type="search"
      placeholder="Search title and text  ( / )"
      bind:value={query}
      oninput={search}
      aria-label="Search notes"
    />
  </section>

  {#if error}
    <p class="error" role="alert">{error}</p>
  {/if}

  {#if isLoading}
    <p class="muted">Loading notes…</p>
  {:else if notes.length === 0 && !editing}
    <p class="muted">
      {query ? 'Nothing matches this search.' : 'No notes yet. The first one is yours.'}
    </p>
  {:else}
    <ul class="list">
      {#if editing && !editing.id}
        <li class="card open">
          <input
            class="title"
            placeholder="Title"
            bind:value={editing.title}
            oninput={scheduleSave}
            aria-label="Title"
          />
          <textarea
            class="body"
            placeholder="Write the note…"
            bind:value={editing.body}
            oninput={scheduleSave}
            aria-label="Body"
          ></textarea>
          <div class="card-actions">
            <span class="hint">Esc — close · Ctrl+Enter — save now</span>
            <button class="ghost" onclick={() => void closeEditor()}>Done</button>
          </div>
        </li>
      {/if}

      {#each notes as note (note.id)}
        {#if editing && editing.id === note.id}
          <li class="card open">
            <input
              class="title"
              placeholder="Title"
              bind:value={editing.title}
              oninput={scheduleSave}
              aria-label="Title"
            />
            <textarea
              class="body"
              placeholder="Write the note…"
              bind:value={editing.body}
              oninput={scheduleSave}
              aria-label="Body"
            ></textarea>
            <div class="card-actions">
              <span class="hint">{when(note.updated_at)}</span>
              <button class="danger" onclick={() => void remove(note)}>Delete</button>
              <button class="ghost" onclick={() => void closeEditor()}>Done</button>
            </div>
          </li>
        {:else}
          <li class="card">
            <button class="note" onclick={() => startEdit(note)}>
              <span class="note-title">{note.title || 'Untitled note'}</span>
              {#if note.body}<span class="note-body">{snippet(note.body)}</span>{/if}
              <span class="note-time">{when(note.updated_at)}</span>
            </button>
            <button class="remove" title="Delete" onclick={() => void remove(note)}>✕</button>
          </li>
        {/if}
      {/each}
    </ul>
  {/if}
</main>
