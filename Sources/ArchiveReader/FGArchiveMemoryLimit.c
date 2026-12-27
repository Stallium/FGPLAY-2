#include "FGArchiveMemoryLimit.h"

static _Thread_local uint64_t currentLimit;
static _Thread_local bool limitWasReached;

void FGArchiveSetMemoryLimit(uint64_t limit) {
    currentLimit = limit;
    limitWasReached = false;
}

bool FGArchiveMemoryLimitWasReached(void) {
    return limitWasReached;
}

bool FGArchiveMayAllocate(uint64_t bytes) {
    if (currentLimit == 0 || bytes <= currentLimit) return true;
    limitWasReached = true;
    return false;
}
