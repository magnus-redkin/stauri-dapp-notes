#ifndef STAURI_STDLIB_H
#define STAURI_STDLIB_H

#include <stddef.h>

void *malloc(size_t n);
void free(void *p);
void *realloc(void *p, size_t n);
void *calloc(size_t n, size_t size);
void abort(void);
void exit(int status);

#endif
