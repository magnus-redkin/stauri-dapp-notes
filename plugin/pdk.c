/* The heap and the few libc pieces Nim's C output expects on a freestanding
 * target. A first-fit free list over one static arena: no libc, no growth. */
#include <stdint.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "pdk.h"

#define ARENA_BYTES (2u * 1024u * 1024u)
#define ALIGN 8u

typedef struct Block {
    size_t size;          /* payload bytes, aligned; 0 marks the last block */
    struct Block *next;
    int used;
} Block;

static unsigned char arena[ARENA_BYTES] __attribute__((aligned(8)));

static Block *free_list;

static size_t align_up(size_t n) {
    return (n + (ALIGN - 1)) & ~((size_t)(ALIGN - 1));
}

static void arena_init(void) {
    Block *first = (Block *)arena;
    first->size = ARENA_BYTES - sizeof(Block);
    first->next = 0;
    first->used = 0;
    free_list = first;
}

void *malloc(size_t n) {
    if (n == 0) n = 1;
    n = align_up(n);
    if (!free_list) arena_init();
    Block *prev = 0;
    Block *block = free_list;
    while (block) {
        if (!block->used && block->size >= n) {
            if (block->size >= n + sizeof(Block) + ALIGN) {
                Block *rest = (Block *)((unsigned char *)block + sizeof(Block) + n);
                rest->size = block->size - n - sizeof(Block);
                rest->used = 0;
                rest->next = block->next;
                block->size = n;
                block->next = rest;
            }
            block->used = 1;
            return (unsigned char *)block + sizeof(Block);
        }
        prev = block;
        block = block->next;
    }
    (void)prev;
    return 0;
}

void free(void *p) {
    if (!p) return;
    Block *block = (Block *)((unsigned char *)p - sizeof(Block));
    block->used = 0;
}

void *calloc(size_t n, size_t size) {
    size_t total = n * size;
    void *p = malloc(total);
    if (p) memset(p, 0, total);
    return p;
}

void *realloc(void *p, size_t n) {
    if (!p) return malloc(n);
    Block *block = (Block *)((unsigned char *)p - sizeof(Block));
    size_t have = block->size;
    if (have >= n) return p;
    void *fresh = malloc(n);
    if (!fresh) return 0;
    memcpy(fresh, p, have < n ? have : n);
    free(p);
    return fresh;
}

void *memcpy(void *dst, const void *src, size_t n) {
    unsigned char *d = dst;
    const unsigned char *s = src;
    for (size_t i = 0; i < n; i++) d[i] = s[i];
    return dst;
}

void *memmove(void *dst, const void *src, size_t n) {
    unsigned char *d = dst;
    const unsigned char *s = src;
    if (d < s) {
        for (size_t i = 0; i < n; i++) d[i] = s[i];
    } else {
        for (size_t i = n; i > 0; i--) d[i - 1] = s[i - 1];
    }
    return dst;
}

void *memset(void *dst, int c, size_t n) {
    unsigned char *d = dst;
    for (size_t i = 0; i < n; i++) d[i] = (unsigned char)c;
    return dst;
}

int memcmp(const void *a, const void *b, size_t n) {
    const unsigned char *x = a, *y = b;
    for (size_t i = 0; i < n; i++) {
        if (x[i] != y[i]) return x[i] < y[i] ? -1 : 1;
    }
    return 0;
}

size_t strlen(const char *s) {
    size_t n = 0;
    while (s[n]) n++;
    return n;
}

/* --- stdio stubs ----------------------------------------------------------
 * Nim's system references the C streams even when nothing is ever written:
 * `panicoverride` drops the output. The stubs keep the linker quiet and the
 * plugin silent. */

#include <stdarg.h>

struct STAURI_FILE { int unused; };

static struct STAURI_FILE stauri_stderr_file;
FILE *stderr = &stauri_stderr_file;

int fprintf(FILE *stream, const char *format, ...) {
    (void)stream; (void)format;
    return 0;
}

int fputs(const char *s, FILE *stream) {
    (void)s; (void)stream;
    return 0;
}

int fputc(int c, FILE *stream) {
    (void)c; (void)stream;
    return 0;
}

size_t fwrite(const void *ptr, size_t size, size_t nmemb, FILE *stream) {
    (void)ptr; (void)size; (void)stream;
    return nmemb;
}

int fflush(FILE *stream) {
    (void)stream;
    return 0;
}

void exit(int status) {
    (void)status;
    __builtin_trap();
}

void abort(void) {
    __builtin_trap();
}
