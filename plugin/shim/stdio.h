/* Declarations only: the plugin never writes to a stream (panicoverride drops
 * output), but Nim's system includes this header on every target. */
#ifndef STAURI_STDIO_H
#define STAURI_STDIO_H

#include <stddef.h>

typedef struct STAURI_FILE FILE;

extern FILE *stderr;

int fprintf(FILE *stream, const char *format, ...);
int fputs(const char *s, FILE *stream);
int fputc(int c, FILE *stream);
int fflush(FILE *stream);
size_t fwrite(const void *ptr, size_t size, size_t nmemb, FILE *stream);

#endif
