<script>
  // Notes: the list, the search and the editor. All storage is behind the bridge:
  // the host owns the log, the plugin owns this shape.
  let notes = $state([]);
  let query = $state('');
  let isLoading = $state(true);
  let error = $state('');
  let editing = $state(null);
  let saving = $state(false);
  let searchTimer = 0;

  async function call(fn, payload) {
    // Same-origin bridge: Stauri serves the module behind POST api/call.
    const res = await fetch('api/call', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ function: fn, input: JSON.stringify(payload ?? {}) }),
    });
    const body = await res.json();
    if (!res.ok || (body && body.error)) {
      throw new Error(body && body.error ? body.error : `HTTP ${res.status}`);
    }
    return body;
  }

  async function load() {
    isLoading = true;
    error = '';
    try {
      notes = await call('note_list', { query });
    } catch (e) {
      error = String(e.message ?? e);
    } finally {
      isLoading = false;
    }
  }

  function search() {
    clearTimeout(searchTimer);
    searchTimer = setTimeout(load, 200);
  }

  function startNew() {
    editing = { id: '', title: '', body: '' };
  }

  function startEdit(note) {
    editing = { id: note.id, title: note.title, body: note.body };
  }

  function cancel() {
    editing = null;
  }

  async function save() {
    if (!editing || saving) return;
    saving = true;
    error = '';
    try {
      await call('note_put', { id: editing.id, title: editing.title, body: editing.body });
      editing = null;
      await load();
    } catch (e) {
      error = String(e.message ?? e);
    } finally {
      saving = false;
    }
  }

  async function remove(note) {
    if (!confirm(`Delete "${note.title || 'Untitled note'}"?`)) return;
    error = '';
    try {
      await call('note_remove', { id: note.id });
      await load();
    } catch (e) {
      error = String(e.message ?? e);
    }
  }

  function onKeydown(event) {
    if (event.key === 'Escape' && editing) cancel();
    if (event.key === 'Enter' && (event.metaKey || event.ctrlKey) && editing) save();
  }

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

  load();
</script>

<svelte:window on:keydown={onKeydown} />

<main>
  {#if editing}
    <header class="bar">
      <button class="ghost" onclick={cancel}>← Back</button>
      <h1>{editing.id ? 'Edit note' : 'New note'}</h1>
      <button class="primary" onclick={save} disabled={saving}>
        {saving ? 'Saving…' : 'Save'}
      </button>
    </header>

    <section class="editor">
      <input
        class="title"
        placeholder="Title"
        bind:value={editing.title}
        aria-label="Title"
      />
      <textarea
        class="body"
        placeholder="Write the note…"
        bind:value={editing.body}
        aria-label="Body"
      ></textarea>
      {#if error}<p class="error">{error}</p>{/if}
      <p class="hint">Esc — cancel · Ctrl+Enter — save</p>
    </section>
  {:else}
    <header class="bar">
      <h1>Notes</h1>
      <button class="primary" onclick={startNew}>+ New note</button>
    </header>

    <section class="search">
      <input
        type="search"
        placeholder="Search title and text"
        bind:value={query}
        oninput={search}
        aria-label="Search notes"
      />
    </section>

    {#if error}
      <p class="error">{error}</p>
    {/if}

    {#if isLoading}
      <p class="muted">Loading notes…</p>
    {:else if notes.length === 0}
      <p class="muted">
        {query ? 'Nothing matches this search.' : 'No notes yet. The first one is yours.'}
      </p>
    {:else}
      <ul class="list">
        {#each notes as note (note.id)}
          <li>
            <button class="note" onclick={() => startEdit(note)}>
              <span class="note-title">{note.title || 'Untitled note'}</span>
              {#if note.body}<span class="note-body">{snippet(note.body)}</span>{/if}
              <span class="note-time">{when(note.updated_at)}</span>
            </button>
            <button class="remove" title="Delete" onclick={() => remove(note)}>✕</button>
          </li>
        {/each}
      </ul>
    {/if}
  {/if}
</main>
