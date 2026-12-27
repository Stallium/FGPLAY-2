#ifndef MKXP_MEMORY_BUDGET_H
#define MKXP_MEMORY_BUDGET_H

#include <cstdint>

// How much decoded data the engine keeps only to avoid loading it again. An
// app may use roughly half of a device's memory before iOS closes it, so the
// devices with 2 and 3 GB keep less.
struct MemoryBudget {
    uint32_t soundEffectBytes;
    uint32_t releasedTextureBytes;
    // Ruby 3.1: how far its heap may grow between full collections.
    bool frugalRuby;
};

inline MemoryBudget memoryBudgetFor(uint64_t physicalBytes)
{
    // Devices report a little less than their nominal memory. Unknown (0)
    // keeps the full budget.
    const uint64_t megabyte = 1024 * 1024;
    if (physicalBytes != 0 && physicalBytes < 2560 * megabyte)
        return {8u * 1024 * 1024, 8u * 1000 * 1000, true};
    if (physicalBytes != 0 && physicalBytes < 3584 * megabyte)
        return {16u * 1024 * 1024, 12u * 1000 * 1000, true};
    return {32u * 1024 * 1024, 20u * 1000 * 1000, false};
}

#if defined(__APPLE__)
#include <TargetConditionals.h>
#include <cstdlib>
#include <sys/types.h>
#include <sys/sysctl.h>

inline MemoryBudget deviceMemoryBudget()
{
    uint64_t physicalBytes = 0;
    size_t size = sizeof(physicalBytes);
    if (sysctlbyname("hw.memsize", &physicalBytes, &size, nullptr, 0) != 0)
        physicalBytes = 0;
#if TARGET_OS_SIMULATOR
    // The simulator reports the Mac's memory; this plays as a smaller device.
    if (const char *megabytes = std::getenv("RPGMR_DEVICE_MEMORY_MB"))
        physicalBytes = std::strtoull(megabytes, nullptr, 10) * 1024 * 1024;
#endif
    return memoryBudgetFor(physicalBytes);
}
#else
inline MemoryBudget deviceMemoryBudget() { return memoryBudgetFor(0); }
#endif

#endif
