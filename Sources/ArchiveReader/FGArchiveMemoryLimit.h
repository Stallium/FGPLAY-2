#ifndef FG_ARCHIVE_MEMORY_LIMIT_H
#define FG_ARCHIVE_MEMORY_LIMIT_H

#include <stdbool.h>
#include <stdint.h>

// A .7z chooses its dictionary size, up to 4 GB, and the decoder allocates it
// whole. The limit is per thread: it applies to the archive the calling thread
// is reading.
void FGArchiveSetMemoryLimit(uint64_t limit);
bool FGArchiveMemoryLimitWasReached(void);

// True when the decoder may allocate `bytes`; otherwise the refusal is
// remembered until the next FGArchiveSetMemoryLimit.
bool FGArchiveMayAllocate(uint64_t bytes);

#endif
