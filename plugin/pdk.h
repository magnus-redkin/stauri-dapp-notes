/* Extism guest ABI, declared by hand: Nim's importc cannot name the import
 * module, so the declarations live here with the attributes clang needs. */
#ifndef STAURI_PDK_H
#define STAURI_PDK_H

#include <stdint.h>

#define STAURI_IMPORT(mod, name) __attribute__((import_module(mod), import_name(name)))

STAURI_IMPORT("extism:host/env", "alloc")         uint64_t extism_alloc(uint64_t n);
STAURI_IMPORT("extism:host/env", "free")          void     extism_free(uint64_t off);
STAURI_IMPORT("extism:host/env", "length")        uint64_t extism_length(uint64_t off);
STAURI_IMPORT("extism:host/env", "load_u8")       int32_t  extism_load_u8(uint64_t off);
STAURI_IMPORT("extism:host/env", "store_u8")      void     extism_store_u8(uint64_t off, int32_t v);
STAURI_IMPORT("extism:host/env", "input_length")  uint64_t extism_input_length(void);
STAURI_IMPORT("extism:host/env", "input_load_u8") int32_t  extism_input_load_u8(uint64_t i);
STAURI_IMPORT("extism:host/env", "output_set")    void     extism_output_set(uint64_t off, uint64_t len);
STAURI_IMPORT("extism:host/env", "error_set")     void     extism_error_set(uint64_t off);

/* Host functions of the Stauri sandbox. Each takes one Extism memory offset and
 * returns one; the length of both is read with extism_length. */
STAURI_IMPORT("extism:host/user", "notes_list")      uint64_t stauri_notes_list(uint64_t off);
STAURI_IMPORT("extism:host/user", "notes_put")       uint64_t stauri_notes_put(uint64_t off);
STAURI_IMPORT("extism:host/user", "notes_remove")    uint64_t stauri_notes_remove(uint64_t off);
STAURI_IMPORT("extism:host/user", "message_targets") uint64_t stauri_message_targets(uint64_t off);
STAURI_IMPORT("extism:host/user", "message_send")    uint64_t stauri_message_send(uint64_t off);
STAURI_IMPORT("extism:host/user", "note_export")     uint64_t stauri_note_export(uint64_t off);

#endif
