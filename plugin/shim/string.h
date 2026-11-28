/* The freestanding target has no libc headers; these are the string functions
 * pdk.c implements, declared for Nim's generated C. */
#ifndef STAURI_STRING_H
#define STAURI_STRING_H

#include <stddef.h>

void *memcpy(void *dst, const void *src, size_t n);
void *memmove(void *dst, const void *src, size_t n);
void *memset(void *dst, int c, size_t n);
int memcmp(const void *a, const void *b, size_t n);
size_t strlen(const char *s);

#endif
