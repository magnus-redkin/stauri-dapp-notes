# Notes — a Stauri dApp in Nim

A notebook for Stauri, written in Nim and compiled to `wasm32`. It is the second
plugin after Market and the first that is not Rust: the sandbox contract is a
WASM module plus a static UI, so the language of the module is the author's
choice.

```
plugin/     notes.nim, jsonn.nim — the module, with the Extism ABI shim in C
ui/         Svelte 5 bundle: list, search, editor
dev-host/   a local host with the same bridge, for development
dist/       notes.wasm, notes-ui.tar.gz, notes-manifest.json
manifest.json
```

## What it does

The plugin owns no storage. The notes log belongs to the user and lives in
Stauri; the manifest asks for three permissions — `notes`, `notes.write` and
`messages` — and the host checks them on every call. What the plugin adds is the
shape of a notebook:

| export            | input                                        | output          |
|-------------------|----------------------------------------------|-----------------|
| `note_list`       | `{"query": "…"}` (any JSON)                  | `[note, …]`     |
| `note_put`        | `{"id", "title", "body", "tags", "color"}`   | the record      |
| `note_remove`     | `{"id"}`                                     | the record      |
| `message_targets` | `{}`                                         | contacts and channels |
| `message_send`    | `{"chatId", "communityId", "text"}`          | `{"ok": true}`  |
| `note_export`     | `{"suggestedName", "text"}`                  | `{"path": "…"}` (empty when cancelled) |

`note_list` drops tombstones and matches the query against title and body,
case-insensitively. Everything else is the host's: ids, the logical clock, the
device id, and the transport that carries the records to the user's other
devices (a personal chat → a pointer → a community channel).

### In the UI

* **Markdown.** The body is Markdown: `**bold**`, `*italic*`, `` `code` ``,
  `- list`, `1. list`, `#`–`###` headings and fenced code. The toolbar and
  Ctrl+B / Ctrl+I wrap the selection; **Preview** renders the note. Rendering is
  a deliberately small subset with HTML escaped first, so a note that contains
  HTML shows it instead of running it.
* **Tags and colours.** A note has any number of flat tags and one palette
  colour. The editor offers a comma-separated tag field and a row of swatches.
  The list shows a colour dot and the tags, and filters by one tag at a time and
  by the search text — both combine.
* **Send.** Right-click a note to choose a contact or a community channel from
  the host's lists (blocked contacts and chats that cannot take a post are not
  offered); the title and body go as one message. The picker plus the Send
  confirmation is the user's consent — the host checks the `messages` permission
  on every call and exposes no history to the plugin.
* **Export.** All notes as one file — Markdown (`# Title` headings) or TXT —
  separated by `---`. The host opens the system save dialog, so the user picks
  the place, and the next export opens in the same folder. Organisation travels
  too, as one comment line after the title:
  `<!-- stauri: tags=work, ideas; color=blue -->`. A note containing a line of
  exactly `---` splits the export at that point; nothing else does.
* **Import.** Reads the same layout back: one note per `---`, the first line is
  the title (the `#` of a Markdown heading is dropped), the rest is the Markdown
  body. Every import creates new notes; it never edits existing ones.

## Building

Requirements: Nim 2.2, clang and lld with the `wasm32` target, pnpm.

```bash
./scripts/build.sh          # module, ui.tar.gz, manifest with hashes
./scripts/build.sh --module # module + manifest only
```

### Why the module is built this way

Nim reaches `wasm32` through its C backend, and the target is freestanding — no
libc, no WASI. That costs four things, all of them in `plugin/`:

* `pdk.h` — the Extism guest ABI declared by hand. Nim's `importc` cannot attach
  an import module to a declaration, so `alloc`, `input_load_u8`, `output_set`,
  and the three `notes_*` host functions get their `import_module` attributes
  from C.
* `pdk.c` — a first-fit heap over a static arena, plus the string and stdio
  functions the generated C references. The plugin never prints: its errors go
  through `error_set`.
* `shim/` — `<string.h>`, `<stdio.h>`, `<stdlib.h>` stand-ins for the headers
  Nim's output includes and the target does not have.
* `jsonn.nim` — a small JSON reader instead of `std/json`, because the standalone
  runtime has no exceptions. It never raises: malformed input yields an empty
  result, and the host rejects what it cannot use.

The flags are in `scripts/build.sh`; `-d:useMalloc` hands Nim's allocator to
`pdk.c`, and `-Wl,--export-memory` is what the Extism host needs to read results.

## Trying it without Stauri

```bash
cd dev-host && cargo run --release -- --port 8100
# open http://127.0.0.1:8100 — the same UI, the same bridge, an in-memory log
```

`--once '{"query":""}'` calls `note_list` and prints the JSON.

## Installing in Stauri

Open **dApps**, paste the manifest URL of a release into the address field and
press Enter:

```
https://github.com/magnus-redkin/stauri-dapp-notes/releases/download/v0.1.0/notes-manifest.json
```

Stauri checks the SHA-256 of the module and of the UI bundle, then runs the
module with the two notes permissions. The UI is served from the dApp's own
origin inside the sandbox.
