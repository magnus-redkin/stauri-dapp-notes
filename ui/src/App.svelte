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
  import { tick } from 'svelte';
  import { call } from './bridge.js';

  /** Note whose editor is open; a new note has an empty id. */
  let editing = $state(null);
  /** Note expanded into the read-only preview, or ''. One at a time. */
  let expandedId = $state('');
  let titleEl = $state(null);
  /** Every note from the host; `notes` below is the filtered view of it. */
  let allNotes = $state([]);
  let query = $state('');
  let tagFilter = $state('');
  let isLoading = $state(true);
  let error = $state('');
  /** `saved` | `typing` | `saving` | `error`. */
  let status = $state('saved');
  /** Title, body and organisation as the last save sent them. */
  let savedSnapshot = '';
  let saveTimer = 0;
  let searchInput = $state(null);
  /** `write` shows the textarea, `preview` the rendered Markdown. */
  let mode = $state('write');
  let bodyEl = $state(null);
  /** Export panel: open, format, the copy confirmation and a short notice. */
  let exportOpen = $state(false);
  let exportFormat = $state('md');
  let copied = $state(false);
  let exportBox = $state(null);
  let importInput = $state(null);
  let importing = $state(false);
  let notice = $state('');
  /** The note being sent and the contacts/channels it can go to. */
  let shareNote = $state(null);
  let targets = $state(null);
  let targetsError = $state('');
  let sending = $state('');

  const AUTOSAVE_MS = 1500;

  function snapshot(note) {
    return JSON.stringify([note.title, note.body, note.tagsText, note.color]);
  }

  /** All notes; the search and the filters run here, not in the module. */
  async function callList() {
    return call('note_list', { query: '' });
  }

  async function load({ quiet = false } = {}) {
    if (!quiet) isLoading = true;
    try {
      allNotes = await callList();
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
        tags: parseTags(draft.tagsText),
        color: draft.color,
      });
      savedSnapshot = snapshot(draft);
      if (!draft.id && saved && saved.id) draft.id = saved.id;
      status = 'saved';
      error = '';
      await load({ quiet: true });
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
    mode = 'write';
  }

  async function closeEditor() {
    await flush();
    resetEditor();
  }

  async function startNew() {
    if (editing) await closeEditor();
    savedSnapshot = '';
    status = 'saved';
    mode = 'write';
    expandedId = '';
    editing = { id: '', title: '', body: '', tagsText: '', color: '', updatedAt: 0 };
    // The title is the first thing to type in a new note.
    await tick();
    titleEl?.focus();
  }

  function startEdit(note) {
    if (editing && editing.id === note.id) return;
    // The open note is written out first: `flush` reads `editing` synchronously,
    // so replacing it right after is safe.
    if (editing) void flush();
    expandedId = '';
    editing = {
      id: note.id,
      title: note.title,
      body: note.body,
      tagsText: (note.tags || []).join(', '),
      color: note.color || '',
      updatedAt: note.updated_at || 0,
    };
    savedSnapshot = snapshot(editing);
    status = 'saved';
    error = '';
  }

  /** Header title: back to the whole list. */
  function goHome() {
    if (editing) void closeEditor();
    expandedId = '';
    clearFilters();
  }

  /**
   * Expands one note in place, in the read-only view, and collapses the rest.
   * Another note open in the editor is saved and closed first.
   */
  function toggleNote(note) {
    if (editing) void closeEditor();
    expandedId = expandedId === note.id ? '' : note.id;
  }

  /** A tag anywhere in the list filters the list by it. */
  function pickTag(tag) {
    if (editing) void closeEditor();
    expandedId = '';
    tagFilter = tagFilter === tag ? '' : tag;
  }

  async function remove(note) {
    if (!confirm(`Delete "${note.title || 'Untitled note'}"?`)) return;
    if (editing && editing.id === note.id) resetEditor();
    try {
      await call('note_remove', { id: note.id });
      error = '';
      await load({ quiet: true });
    } catch (e) {
      error = String(e.message ?? e);
    }
  }

  // --- Organisation: tags and colours ------------------------------------

  /** The palette the host accepts; keep in sync with `notes::COLORS`. */
  const COLORS = ['red', 'orange', 'yellow', 'green', 'blue', 'purple'];

  /**
   * Tags are separated by a space, a comma, or both: "apple pear",
   * "apple,pear" and "apple, pear" all give two tags. A tag itself cannot
   * contain whitespace.
   */
  function parseTags(text) {
    const seen = new Set();
    const tags = [];
    for (const raw of (text || '').split(/[\s,]+/)) {
      const tag = raw.trim();
      if (tag && !seen.has(tag.toLowerCase())) {
        seen.add(tag.toLowerCase());
        tags.push(tag);
      }
    }
    return tags;
  }

  const allTags = $derived.by(() => {
    const set = new Set();
    for (const note of allNotes) {
      if (note.deleted) continue;
      for (const tag of note.tags || []) set.add(tag);
    }
    return [...set].sort((a, b) => a.localeCompare(b));
  });

  const noteCount = $derived(allNotes.filter((note) => !note.deleted).length);

  /** The list as shown: search, then tag. */
  const notes = $derived.by(() => {
    const needle = query.trim().toLowerCase();
    return allNotes.filter((note) => {
      if (note.deleted) return false;
      if (needle) {
        const hit =
          (note.title || '').toLowerCase().includes(needle) ||
          (note.body || '').toLowerCase().includes(needle);
        if (!hit) return false;
      }
      if (tagFilter && !(note.tags || []).includes(tagFilter)) return false;
      return true;
    });
  });

  function clearFilters() {
    query = '';
    tagFilter = '';
  }

  function onKeydown(event) {
    const inField =
      event.target instanceof HTMLElement &&
      event.target.closest('input, textarea, [contenteditable="true"]');
    if (editing && event.target instanceof HTMLTextAreaElement && (event.metaKey || event.ctrlKey)) {
      const key = event.key.toLowerCase();
      if (key === 'b') {
        event.preventDefault();
        wrapSelection('**');
        return;
      }
      if (key === 'i') {
        event.preventDefault();
        wrapSelection('*');
        return;
      }
    }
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
    if (event.key === 'Escape' && shareNote) {
      closeShare();
      return;
    }
    if (event.key === 'Escape' && editing) {
      void closeEditor();
      return;
    }
    if ((event.metaKey || event.ctrlKey) && event.key === 'Enter' && editing) {
      // Done: save and close, the same as the button, not just save.
      event.preventDefault();
      void closeEditor();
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

  /**
   * Two-line Markdown preview for a card: bold, italic and code stay formatted,
   * headings and list markers are dropped. Each line is cut at a word boundary
   * near 50 characters; an ellipsis marks text that did not fit.
   */
  function snippetLines(text) {
    const flat = (text || '')
      .replace(/```[\s\S]*?```/g, ' ')
      .replace(/^\s*#+\s*/gm, '')
      .replace(/^\s*[-+]\s+/gm, '')
      .replace(/\s+/g, ' ')
      .trim();
    if (!flat) return [];
    const lines = [];
    let rest = flat;
    for (let i = 0; i < 2 && rest; i += 1) {
      if (rest.length <= 50) {
        lines.push(rest);
        rest = '';
        break;
      }
      let cut = rest.slice(0, 50);
      const space = cut.lastIndexOf(' ');
      if (space >= 25) cut = cut.slice(0, space);
      lines.push(cut.trimEnd());
      rest = rest.slice(cut.length).trimStart();
    }
    return lines.map((line, index) => {
      const tail = index === lines.length - 1 && rest ? '…' : '';
      return `${renderInline(line).replace(/\*\*/g, '')}${tail}`;
    });
  }

  // --- Markdown ----------------------------------------------------------

  const ESCAPES = { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' };

  function escapeHtml(text) {
    return String(text).replace(/[&<>"']/g, (ch) => ESCAPES[ch]);
  }

  /** Inline Markdown: code, bold, italic and http(s) links. Escaped first. */
  function renderInline(line) {
    let html = escapeHtml(line);
    html = html.replace(/`([^`]+)`/g, '<code>$1</code>');
    html = html.replace(/\*\*([^*]+)\*\*/g, '<strong>$1</strong>');
    html = html.replace(/(^|[^*])\*([^*\n]+)\*/g, '$1<em>$2</em>');
    html = html.replace(
      /\[([^\]]+)\]\((https?:\/\/[^)\s]+)\)/g,
      '<a href="$2" target="_blank" rel="noopener noreferrer">$1</a>',
    );
    return html;
  }

  /**
   * A deliberately small Markdown subset: headings #–###, bullet and numbered
   * lists, fenced code, bold, italic, inline code and http(s) links.
   *
   * The text is escaped before any tag is added, so a note that contains HTML
   * shows the HTML instead of running it.
   */
  function renderMarkdown(text) {
    const lines = (text || '').split('\n');
    const out = [];
    let list = null;
    let fenced = false;
    let code = [];
    const closeList = () => {
      if (list) out.push(`</${list}>`);
      list = null;
    };
    for (const line of lines) {
      if (line.trimStart().startsWith('```')) {
        closeList();
        if (fenced) {
          out.push(`<pre><code>${escapeHtml(code.join('\n'))}</code></pre>`);
          code = [];
        }
        fenced = !fenced;
        continue;
      }
      if (fenced) {
        code.push(line);
        continue;
      }
      const bullet = line.match(/^\s*[-*]\s+(.*)$/);
      if (bullet) {
        if (list !== 'ul') {
          closeList();
          out.push('<ul>');
          list = 'ul';
        }
        out.push(`<li>${renderInline(bullet[1])}</li>`);
        continue;
      }
      const ordered = line.match(/^\s*\d+[.)]\s+(.*)$/);
      if (ordered) {
        if (list !== 'ol') {
          closeList();
          out.push('<ol>');
          list = 'ol';
        }
        out.push(`<li>${renderInline(ordered[1])}</li>`);
        continue;
      }
      closeList();
      const heading = line.match(/^(#{1,3})\s+(.*)$/);
      if (heading) {
        const level = heading[1].length;
        out.push(`<h${level}>${renderInline(heading[2])}</h${level}>`);
        continue;
      }
      if (line.trim() === '') {
        out.push('');
        continue;
      }
      out.push(`<p>${renderInline(line)}</p>`);
    }
    if (fenced) out.push(`<pre><code>${escapeHtml(code.join('\n'))}</code></pre>`);
    closeList();
    return out.join('\n');
  }

  // --- The editor toolbar ------------------------------------------------

  /** Keeps the textarea's selection when a toolbar button is pressed. */
  function keepSelection(event) {
    event.preventDefault();
  }

  function caretAfter(from, length) {
    queueMicrotask(() => {
      if (!bodyEl) return;
      bodyEl.focus();
      bodyEl.setSelectionRange(from, from + length);
    });
  }

  function selection() {
    const value = editing.body ?? '';
    if (!bodyEl) return { value, start: value.length, end: value.length };
    return { value, start: bodyEl.selectionStart, end: bodyEl.selectionEnd };
  }

  /** Wraps the selection in `marker`, or inserts it with a placeholder. */
  function wrapSelection(marker) {
    if (!editing || mode !== 'write') return;
    const { value, start, end } = selection();
    const selected = value.slice(start, end) || 'text';
    editing.body = value.slice(0, start) + marker + selected + marker + value.slice(end);
    scheduleSave();
    caretAfter(start + marker.length, selected.length);
  }

  /** Prefixes the selected lines with `- `, or removes it when all have it. */
  function toggleBulletList() {
    if (!editing || mode !== 'write') return;
    const { value, start, end } = selection();
    const lineStart = value.lastIndexOf('\n', start - 1) + 1;
    const newline = value.indexOf('\n', end);
    const lineEnd = newline === -1 ? value.length : newline;
    const lines = value.slice(lineStart, lineEnd).split('\n');
    const allBullets = lines.every((line) => line.trim() === '' || /^[-*]\s+/.test(line));
    const next = lines
      .map((line) => {
        if (line.trim() === '') return line;
        return allBullets ? line.replace(/^[-*]\s+/, '') : `- ${line}`;
      })
      .join('\n');
    editing.body = value.slice(0, lineStart) + next + value.slice(lineEnd);
    scheduleSave();
    caretAfter(lineStart, next.length);
  }

  /** Toggles a `## ` heading on the current line. */
  function toggleHeading() {
    if (!editing || mode !== 'write') return;
    const { value, start } = selection();
    const lineStart = value.lastIndexOf('\n', start - 1) + 1;
    const newline = value.indexOf('\n', start);
    const lineEnd = newline === -1 ? value.length : newline;
    const line = value.slice(lineStart, lineEnd);
    const next = /^#{1,3}\s+/.test(line) ? line.replace(/^#{1,3}\s+/, '') : `## ${line}`;
    editing.body = value.slice(0, lineStart) + next + value.slice(lineEnd);
    scheduleSave();
    caretAfter(lineStart + next.length, 0);
  }

  function togglePreview() {
    mode = mode === 'preview' ? 'write' : 'preview';
    if (mode === 'write') queueMicrotask(() => bodyEl?.focus());
  }

  // --- Export and import -------------------------------------------------

  function openExport() {
    exportOpen = !exportOpen;
  }

  /**
   * Organisation as one HTML comment, so it survives a round trip without
   * colliding with the `---` note separator: `<!-- stauri: tags=…; color=… -->`.
   */
  function noteHeader(note) {
    const clean = (value) => value.replace(/[;>]/g, ' ').trim();
    const parts = [];
    if (note.tags && note.tags.length) parts.push(`tags=${clean(note.tags.join(', '))}`);
    if (note.color) parts.push(`color=${note.color}`);
    return parts.length ? `<!-- stauri: ${parts.join('; ')} -->\n\n` : '';
  }

  function exportText() {
    // All notes: the search and the filters shape the list, not the export.
    const blocks = allNotes.filter((note) => !note.deleted).map((note) => {
      const title = note.title || 'Untitled note';
      const body = (note.body || '').trimEnd();
      // Markdown keeps the heading; TXT starts with the bare title line. Both
      // import back through the same separator and title heuristics.
      const head = exportFormat === 'md' ? `# ${title}` : title;
      return `${head}\n\n${noteHeader(note)}${body}`;
    });
    return `${blocks.join('\n\n---\n\n')}\n`;
  }

  /**
   * The system save dialog, not an anchor download: the user picks the place,
   * and the host remembers the folder for the next export.
   */
  async function downloadExport() {
    const markdown = exportFormat === 'md';
    notice = '';
    try {
      const saved = await call('note_export', {
        suggestedName: markdown ? 'notes.md' : 'notes.txt',
        text: exportText(),
      });
      if (saved && saved.path) {
        notice = `Saved to ${saved.path}`;
        setTimeout(() => (notice = ''), 4000);
      }
    } catch (e) {
      error = String(e.message ?? e);
    }
  }

  async function copyExport() {
    try {
      await navigator.clipboard.writeText(exportText());
      copied = true;
      setTimeout(() => (copied = false), 1500);
    } catch {
      // The clipboard can be refused; the textarea is there for a manual copy.
      exportBox?.focus();
      exportBox?.select();
    }
  }

  /**
   * Splits an export back into notes: one note per `---` line. A first line of
   * `# Title` (Markdown export) or any first line (TXT export) becomes the
   * title; the rest is the body, kept as Markdown so formatting survives.
   */
  function parseImport(text) {
    return text
      .split(/^---\s*$/m)
      .map((chunk) => chunk.trim())
      .filter(Boolean)
      .map((chunk) => {
        const lines = chunk.split('\n');
        const heading = lines[0]?.match(/^#{1,6}\s+(.*)$/);
        const title = heading ? heading[1].trim() : (lines[0] || '').trim();
        lines.shift();
        while (lines.length && lines[0].trim() === '') lines.shift();

        let tags = [];
        let color = '';
        const meta = lines[0]?.match(/^<!--\s*stauri:\s*(.*?)\s*-->$/);
        if (meta) {
          for (const pair of meta[1].split(';')) {
            const [key, ...rest] = pair.split('=');
            const value = rest.join('=').trim();
            if (key.trim() === 'tags') {
              tags = parseTags(value);
            }
            if (key.trim() === 'color') color = value;
          }
          lines.shift();
        }
        return {
          title,
          body: lines.join('\n').replace(/^\n+/, ''),
          tags,
          color,
        };
      });
  }

  async function importFile(event) {
    const file = event.target.files?.[0];
    event.target.value = '';
    if (!file) return;
    importing = true;
    notice = '';
    try {
      const chunks = parseImport(await file.text());
      for (const chunk of chunks) {
        await call('note_put', {
          id: '',
          title: chunk.title,
          body: chunk.body,
          tags: chunk.tags,
          color: chunk.color,
        });
      }
      await load({ quiet: true });
      notice = `Imported ${chunks.length} ${chunks.length === 1 ? 'note' : 'notes'}`;
    } catch (e) {
      error = String(e.message ?? e);
    } finally {
      importing = false;
      setTimeout(() => (notice = ''), 3000);
    }
  }

  // --- Sending a note to a chat or channel -------------------------------

  /** Right-click on a note: ask the host for the recipient lists. */
  async function openShare(note, event) {
    event?.preventDefault?.();
    shareNote = note;
    targets = null;
    targetsError = '';
    try {
      targets = await call('message_targets', {});
    } catch (e) {
      targetsError = String(e.message ?? e);
    }
  }

  function closeShare() {
    shareNote = null;
    targets = null;
    targetsError = '';
    sending = '';
  }

  /** Title and body as one message; Markdown is left as the user wrote it. */
  function shareText(note) {
    return [(note.title || '').trim(), (note.body || '').trim()]
      .filter(Boolean)
      .join('\n\n');
  }

  async function sendShare(target) {
    if (!shareNote || sending) return;
    const name = target.name || target.id;
    if (!confirm(`Send “${shareNote.title || 'Untitled note'}” to ${name}?`)) return;
    sending = target.id;
    targetsError = '';
    try {
      await call('message_send', {
        chatId: target.id,
        communityId: target.community || '',
        text: shareText(shareNote),
      });
      notice = `Sent to ${name}`;
      setTimeout(() => (notice = ''), 3000);
      closeShare();
    } catch (e) {
      targetsError = String(e.message ?? e);
    } finally {
      sending = '';
    }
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

{#snippet editorToolbar()}
  <div class="editor-toolbar">
    {#if mode === 'write'}
      <button
        type="button" class="tool" title="Bold (Ctrl+B)"
        onmousedown={keepSelection} onclick={() => wrapSelection('**')}
      ><b>B</b></button>
      <button
        type="button" class="tool" title="Italic (Ctrl+I)"
        onmousedown={keepSelection} onclick={() => wrapSelection('*')}
      ><i>I</i></button>
      <button
        type="button" class="tool" title="Inline code"
        onmousedown={keepSelection} onclick={() => wrapSelection('`')}
      ><code>`</code></button>
      <button
        type="button" class="tool" title="Bullet list"
        onmousedown={keepSelection} onclick={toggleBulletList}
      >• List</button>
      <button
        type="button" class="tool" title="Heading"
        onmousedown={keepSelection} onclick={toggleHeading}
      >H</button>
    {/if}
    <span class="spacer"></span>
    <button type="button" class="tool" class:active={mode === 'preview'} onclick={togglePreview}>
      {mode === 'preview' ? 'Edit' : 'Preview'}
    </button>
  </div>
{/snippet}

{#snippet editorFields()}
  <input
    class="title"
    placeholder="Title"
    bind:this={titleEl}
    bind:value={editing.title}
    oninput={scheduleSave}
    aria-label="Title"
  />
  <div class="organizer">
    <input
      class="tags"
      placeholder="Tags — work ideas, home"
      bind:value={editing.tagsText}
      oninput={scheduleSave}
      aria-label="Tags, comma separated"
    />
    <div class="swatches" role="group" aria-label="Colour">
      <button
        type="button"
        class="swatch none"
        class:active={!editing.color}
        title="No colour"
        aria-label="No colour"
        onclick={() => { editing.color = ''; scheduleSave(); }}
      ></button>
      {#each COLORS as color (color)}
        <button
          type="button"
          class="swatch"
          class:active={editing.color === color}
          data-color={color}
          title={color}
          aria-label={color}
          onclick={() => { editing.color = color; scheduleSave(); }}
        ></button>
      {/each}
    </div>
  </div>
  {@render editorToolbar()}
  {#if mode === 'preview'}
    <div class="markdown" aria-label="Preview">
      {#if editing.body.trim()}
        {@html renderMarkdown(editing.body)}
      {:else}
        <p class="muted">Nothing to preview yet.</p>
      {/if}
    </div>
  {:else}
    <textarea
      class="body"
      placeholder="Write the note… Markdown: **bold**, *italic*, - list"
      bind:this={bodyEl}
      bind:value={editing.body}
      oninput={scheduleSave}
      aria-label="Body"
    ></textarea>
  {/if}
{/snippet}

<main>
  <header class="bar">
    <button class="home" title="Back to all notes" onclick={goHome}>Notes</button>
    <span class="status" class:error={status === 'error'} aria-live="polite">{statusText}</span>
    <button class="ghost" class:active={exportOpen} title="Export all notes" onclick={openExport}>Export</button>
    <button
      class="ghost"
      title="Import Markdown or TXT"
      disabled={importing}
      onclick={() => importInput?.click()}
    >{importing ? 'Importing…' : 'Import'}</button>
    <button class="primary" onclick={startNew}>+ New note</button>
  </header>

  <input
    type="file"
    accept=".md,.markdown,.txt,text/markdown,text/plain"
    bind:this={importInput}
    onchange={importFile}
    hidden
  />

  {#if exportOpen}
    <section class="panel" aria-label="Export notes">
      <div class="panel-head">
        <strong>Export</strong>
        <div class="seg">
          <button
            class="ghost"
            class:active={exportFormat === 'md'}
            onclick={() => (exportFormat = 'md')}
          >Markdown</button>
          <button
            class="ghost"
            class:active={exportFormat === 'txt'}
            onclick={() => (exportFormat = 'txt')}
          >TXT</button>
        </div>
        <span class="hint">{noteCount} {noteCount === 1 ? 'note' : 'notes'}</span>
        <button class="ghost" onclick={copyExport}>{copied ? 'Copied' : 'Copy'}</button>
        <button class="primary" onclick={downloadExport}>Save file</button>
        <button class="ghost" onclick={() => (exportOpen = false)}>Close</button>
      </div>
      <textarea
        class="export-text"
        readonly
        bind:this={exportBox}
        value={exportText()}
        aria-label="Exported notes"
      ></textarea>
    </section>
  {/if}

  {#if notice}
    <p class="hint" aria-live="polite">{notice}</p>
  {/if}

  {#if shareNote}
    <section class="panel" aria-label="Send note">
      <div class="panel-head">
        <strong>Send “{shareNote.title || 'Untitled note'}” to</strong>
        <span class="hint">Right-click another note to change it</span>
        <button class="ghost" onclick={closeShare}>Close</button>
      </div>
      {#if targetsError}
        <p class="error" role="alert">{targetsError}</p>
      {/if}
      {#if !targets && !targetsError}
        <p class="muted">Loading contacts and channels…</p>
      {:else if targets}
        <div class="targets">
          <div class="target-group">
            <h3>Contacts</h3>
            {#if targets.contacts.length === 0}
              <p class="muted">No contacts.</p>
            {:else}
              {#each targets.contacts as target (target.id)}
                <button
                  type="button"
                  class="target"
                  disabled={sending === target.id}
                  onclick={() => void sendShare(target)}
                >
                  <span class="target-name">{target.name}</span>
                  <span class="target-id">{target.id}</span>
                </button>
              {/each}
            {/if}
          </div>
          <div class="target-group">
            <h3>Channels</h3>
            {#if targets.channels.length === 0}
              <p class="muted">No channels.</p>
            {:else}
              {#each targets.channels as target (target.id)}
                <button
                  type="button"
                  class="target"
                  disabled={sending === target.id}
                  onclick={() => void sendShare(target)}
                >
                  <span class="target-name">{target.name}</span>
                  <span class="target-id">{target.community}</span>
                </button>
              {/each}
            {/if}
          </div>
        </div>
      {/if}
    </section>
  {/if}

  <section class="search">
    <input
      bind:this={searchInput}
      type="search"
      placeholder="Search title and text  ( / )"
      bind:value={query}
      aria-label="Search notes"
    />
  </section>

  <section class="filters" aria-label="Filters">
    {#if allTags.length}
      <div class="tag-filter" role="group" aria-label="Tags">
        {#each allTags as tag (tag)}
          <button
            type="button"
            class="chip"
            class:active={tagFilter === tag}
            onclick={() => (tagFilter = tagFilter === tag ? '' : tag)}
          >{tag}</button>
        {/each}
      </div>
    {/if}

    {#if query || tagFilter}
      <button type="button" class="ghost clear" onclick={clearFilters}>Clear</button>
    {/if}
  </section>

  {#if error}
    <p class="error" role="alert">{error}</p>
  {/if}

  {#if isLoading}
    <p class="muted">Loading notes…</p>
  {:else if notes.length === 0 && !editing}
    <p class="muted">
      {query || tagFilter
        ? 'Nothing matches these filters.'
        : 'No notes yet. The first one is yours.'}
    </p>
  {:else}
    <ul class="list">
      <!-- A new note has no place in the list yet, so its editor stays on top. -->
      {#if editing && !editing.id}
        <li class="card open">
          {@render editorFields()}
          <div class="card-actions">
            <span class="hint">Esc — close · Ctrl+Enter — done · Ctrl+B/I — format</span>
            <button class="ghost" onclick={() => void closeEditor()}>Done</button>
          </div>
        </li>
      {/if}

      {#each notes as note (note.id)}
        <!-- One card per note, expanded where it stands: the editor in place,
             or the read-only preview, or the three-line summary. -->
        <li
          class="card"
          class:open={expandedId === note.id || (editing && editing.id === note.id)}
          title="Right-click to send this note"
          oncontextmenu={(event) => openShare(note, event)}
        >
          {#if editing && editing.id === note.id}
            {@render editorFields()}
            <div class="card-actions">
              <span class="hint">{editing.updatedAt ? when(editing.updatedAt) : ''}</span>
              <button class="danger" onclick={() => void remove(note)}>Delete</button>
              <button class="ghost" onclick={() => void closeEditor()}>Done</button>
            </div>
          {:else if expandedId === note.id}
            <div class="preview-head">
              <span class="preview-title">
                {#if note.color}<span class="dot" data-color={note.color}></span>{/if}
                <span>{note.title || 'Untitled note'}</span>
              </span>
              <button class="ghost" onclick={() => startEdit(note)}>Edit</button>
            </div>
            <div class="note-meta">
              <span class="note-time">{when(note.updated_at)}</span>
              {#each note.tags ?? [] as tag (tag)}
                <button type="button" class="tag" onclick={() => pickTag(tag)}>{tag}</button>
              {/each}
            </div>
            {#if note.body}
              <div class="markdown" aria-label="Note">{@html renderMarkdown(note.body)}</div>
            {/if}
          {:else}
            <div class="note-head">
              <button class="note-title" onclick={() => toggleNote(note)}>
                {#if note.color}<span class="dot" data-color={note.color}></span>{/if}
                <span class="note-title-text">{note.title || 'Untitled note'}</span>
              </button>
              <button class="remove" title="Delete" onclick={() => void remove(note)}>✕</button>
            </div>
            <div class="note-meta">
              <span class="note-time">{when(note.updated_at)}</span>
              {#each note.tags ?? [] as tag (tag)}
                <button type="button" class="tag" onclick={() => pickTag(tag)}>{tag}</button>
              {/each}
            </div>
            {#if note.body}
              <button class="note-body" onclick={() => toggleNote(note)}>
                {#each snippetLines(note.body) as line, index (index)}
                  <span class="line">{@html line}</span>
                {/each}
              </button>
            {/if}
          {/if}
        </li>
      {/each}
    </ul>
  {/if}
</main>
