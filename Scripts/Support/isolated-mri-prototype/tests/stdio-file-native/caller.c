/* Separate caller TU: Darwin headers, no namespace macros or implementation. */
#include <stdio.h>
#include <stddef.h>

extern FILE *open_base(const char *, const char *) __asm__("_fopen");
extern FILE *open_extended(const char *, const char *) __asm__("_fopen$DARWIN_EXTSN");
extern FILE *fdopen_base(int, const char *) __asm__("_fdopen");
extern FILE *fdopen_extended(int, const char *) __asm__("_fdopen$DARWIN_EXTSN");
#define EXPORT __attribute__((visibility("default")))
EXPORT FILE *fixture_open(const char *path, const char *mode, int extended) {
    return extended ? open_extended(path, mode) : open_base(path, mode);
}
EXPORT FILE *fixture_fdopen(int fd, const char *mode, int extended) {
    return extended ? fdopen_extended(fd, mode) : fdopen_base(fd, mode);
}
EXPORT FILE *fixture_reopen(const char *path, const char *mode, FILE *file) {
    return freopen(path, mode, file);
}
EXPORT int fixture_close_file(FILE *file) { return fclose(file); }
EXPORT int fixture_flush(FILE *file) { return fflush(file); }
EXPORT size_t fixture_write(const char *data, size_t length, FILE *file) {
    return fwrite(data, 1, length, file);
}
