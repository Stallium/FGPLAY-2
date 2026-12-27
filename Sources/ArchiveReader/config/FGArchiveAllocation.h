#ifndef FG_ARCHIVE_ALLOCATION_H
#define FG_ARCHIVE_ALLOCATION_H

#include <stdlib.h>

#include "FGArchiveMemoryLimit.h"

// Every block the libraries ask for goes through the reader's memory limit, so
// an archive that asks for more is refused instead of closing the app.
static inline void *FGArchiveAllocate(size_t bytes) {
    return FGArchiveMayAllocate(bytes) ? malloc(bytes) : NULL;
}

static inline void *FGArchiveAllocateZeroed(size_t count, size_t size) {
    size_t bytes;
    if (__builtin_mul_overflow(count, size, &bytes) || !FGArchiveMayAllocate(bytes)) return NULL;
    return calloc(count, size);
}

static inline void *FGArchiveReallocate(void *block, size_t bytes) {
    return FGArchiveMayAllocate(bytes) ? realloc(block, bytes) : NULL;
}

#define malloc(bytes) FGArchiveAllocate(bytes)
#define calloc(count, size) FGArchiveAllocateZeroed(count, size)
#define realloc(block, bytes) FGArchiveReallocate(block, bytes)

#endif
