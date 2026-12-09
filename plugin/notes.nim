## Notes — the reference dApp for Stauri, written in Nim.
##
## The plugin owns no storage: the notes log belongs to the user and lives in the
## host, which the user grants with the `notes`, `notes.write` and `messages`
## permissions. What the plugin adds is the shape of a notebook: a list that can
## be searched, an editor that saves, removal, and sending a note to a chat.
##
## Exports (called by the sandbox bridge, no arguments):
##   note_list       {"query": "…"}        -> [note, …]
##   note_put        {"id","title","body","tags","color"} -> record
##   note_remove     {"id"}                -> record
##   message_targets {}                    -> {contacts, channels}
##   message_send    {"chatId","communityId","text"} -> {"ok": true}
##
## The Extism ABI is handwritten in pdk.h/pdk.c: Nim's C backend cannot attach an
## import module to a declaration, so the attributes live on the C side. There are
## no exceptions on this target (the standalone runtime has no setjmp), so the
## JSON work is done by `jsonn`, which reports malformed input by returning nothing.

{.compile: "pdk.c".}

import jsonn

# --- extism:host/env -------------------------------------------------------

proc extism_alloc(n: uint64): uint64 {.importc, nodecl, header: "pdk.h".}
proc extism_free(off: uint64) {.importc, nodecl, header: "pdk.h".}
proc extism_length(off: uint64): uint64 {.importc, nodecl, header: "pdk.h".}
proc extism_load_u8(off: uint64): int32 {.importc, nodecl, header: "pdk.h".}
proc extism_store_u8(off: uint64, v: int32) {.importc, nodecl, header: "pdk.h".}
proc extism_input_length(): uint64 {.importc, nodecl, header: "pdk.h".}
proc extism_input_load_u8(i: uint64): int32 {.importc, nodecl, header: "pdk.h".}
proc extism_output_set(off, len: uint64) {.importc, nodecl, header: "pdk.h".}
proc extism_error_set(off: uint64) {.importc, nodecl, header: "pdk.h".}

# --- extism:host/user (the Stauri sandbox) ---------------------------------

proc host_notes_list(off: uint64): uint64 {.importc: "stauri_notes_list", nodecl, header: "pdk.h".}
proc host_notes_put(off: uint64): uint64 {.importc: "stauri_notes_put", nodecl, header: "pdk.h".}
proc host_notes_remove(off: uint64): uint64 {.importc: "stauri_notes_remove", nodecl, header: "pdk.h".}
proc host_message_targets(off: uint64): uint64 {.importc: "stauri_message_targets", nodecl, header: "pdk.h".}
proc host_message_send(off: uint64): uint64 {.importc: "stauri_message_send", nodecl, header: "pdk.h".}
proc host_note_export(off: uint64): uint64 {.importc: "stauri_note_export", nodecl, header: "pdk.h".}

# --- ABI plumbing ----------------------------------------------------------

proc readInput(): string =
  let n = extism_input_length()
  result = newString(int(n))
  var i = 0'u64
  while i < n:
    result[int(i)] = char(extism_input_load_u8(i))
    i += 1

proc writeBlock(off: uint64, payload: string) =
  var i = 0
  while i < payload.len:
    extism_store_u8(off + uint64(i), int32(ord(payload[i])))
    i += 1

proc readBlock(off: uint64): string =
  let n = extism_length(off)
  result = newString(int(n))
  var i = 0'u64
  while i < n:
    result[int(i)] = char(extism_load_u8(off + i))
    i += 1

proc callHost(fn: proc (off: uint64): uint64 {.nimcall.}, payload: string): string =
  let off = extism_alloc(uint64(payload.len))
  writeBlock(off, payload)
  let res = fn(off)
  extism_free(off)
  result = readBlock(res)
  extism_free(res)

proc output(s: string) =
  let off = extism_alloc(uint64(s.len))
  writeBlock(off, s)
  extism_output_set(off, uint64(s.len))

proc fail(msg: string) =
  let off = extism_alloc(uint64(msg.len))
  writeBlock(off, msg)
  extism_error_set(off)

# --- Notebook --------------------------------------------------------------

proc visible(note: string): bool =
  ## The host returns tombstones too: the note is gone, its last record is not.
  not findKeyBool(note, "deleted")

proc matches(note, needle: string): bool =
  containsSub(toLower(findKeyString(note, "title")), needle) or
    containsSub(toLower(findKeyString(note, "body")), needle)

# --- Exports ---------------------------------------------------------------

proc note_list() {.exportc: "note_list", cdecl.} =
  let query = toLower(findKeyString(readInput(), "query"))
  let listed = callHost(host_notes_list, "{}")
  if query.len == 0:
    var kept: seq[string] = @[]
    for note in arrayElements(listed):
      if visible(note): kept.add(note)
    output(joinArray(kept))
    return
  var kept: seq[string] = @[]
  for note in arrayElements(listed):
    if visible(note) and matches(note, query):
      kept.add(note)
  output(joinArray(kept))

proc note_put() {.exportc: "note_put", cdecl.} =
  let payload = readInput()
  if not isObject(payload):
    fail("note_put: a JSON object is required")
    return
  output(callHost(host_notes_put, payload))

proc note_remove() {.exportc: "note_remove", cdecl.} =
  let payload = readInput()
  if not isObject(payload):
    fail("note_remove: a JSON object is required")
    return
  if findKeyString(payload, "id").len == 0:
    fail("note_remove: id is required")
    return
  output(callHost(host_notes_remove, payload))

## The contacts and channels a note can be sent to. The host holds the lists;
## the module only passes the request and the answer through.
proc message_targets() {.exportc: "message_targets", cdecl.} =
  output(callHost(host_message_targets, "{}"))

proc message_send() {.exportc: "message_send", cdecl.} =
  let payload = readInput()
  if not isObject(payload):
    fail("message_send: a JSON object is required")
    return
  output(callHost(host_message_send, payload))

## Saves the composed export wherever the user picks in the system dialog.
proc note_export() {.exportc: "note_export", cdecl.} =
  let payload = readInput()
  if not isObject(payload):
    fail("note_export: a JSON object is required")
    return
  output(callHost(host_note_export, payload))
