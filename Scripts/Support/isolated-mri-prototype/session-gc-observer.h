#ifndef RPGMR_SESSION_GC_OBSERVER_H
#define RPGMR_SESSION_GC_OBSERVER_H
#include <time.h>

// Image-local observer, installed before Ruby starts and retired with that
// image. Measures wall time in garbage_collect, including its waits; it does
// not claim to cover every incremental sweep performed outside that entry.
static void (*rpgmr_gc_observer)(double) = 0;
static void (*rpgmr_gc_observer_v2)(double, double) = 0;
__attribute__((visibility("default")))
void rpgmr_session_set_gc_observer(void (*observer)(double)) {
    rpgmr_gc_observer = observer;
    rpgmr_gc_observer_v2 = 0;
}
// CPU time belongs to the collecting thread, not to the whole process. Keep
// the original setter for old fixture hosts; exactly one callback is active.
__attribute__((visibility("default")))
void rpgmr_session_set_gc_observer_v2(void (*observer)(double, double)) {
    rpgmr_gc_observer_v2 = observer;
    rpgmr_gc_observer = 0;
}
typedef struct {
    struct timespec began, cpuBegan;
    int enabled, cpuValid;
} rpgmr_gc_observation;
static rpgmr_gc_observation rpgmr_gc_begin(void) {
    rpgmr_gc_observation result = {0};
    result.enabled = rpgmr_gc_observer != 0 || rpgmr_gc_observer_v2 != 0;
    if (result.enabled)
        result.enabled = clock_gettime(CLOCK_MONOTONIC, &result.began) == 0;
    if (result.enabled && rpgmr_gc_observer_v2)
        result.cpuValid = clock_gettime(CLOCK_THREAD_CPUTIME_ID, &result.cpuBegan) == 0;
    return result;
}
static double rpgmr_gc_elapsed_ms(const struct timespec *start, const struct timespec *end) {
    return (end->tv_sec - start->tv_sec) * 1000.0 +
        (end->tv_nsec - start->tv_nsec) / 1000000.0;
}
static void rpgmr_gc_end(rpgmr_gc_observation *observation) {
    if (observation->enabled && (rpgmr_gc_observer || rpgmr_gc_observer_v2)) {
        struct timespec end, cpuEnd;
        double cpuMS = -1;
        if (rpgmr_gc_observer_v2 && observation->cpuValid &&
            clock_gettime(CLOCK_THREAD_CPUTIME_ID, &cpuEnd) == 0)
            cpuMS = rpgmr_gc_elapsed_ms(&observation->cpuBegan, &cpuEnd);
        if (clock_gettime(CLOCK_MONOTONIC, &end) != 0) return;
        if (rpgmr_gc_observer_v2)
            rpgmr_gc_observer_v2(rpgmr_gc_elapsed_ms(&observation->began, &end), cpuMS);
        else
            rpgmr_gc_observer(rpgmr_gc_elapsed_ms(&observation->began, &end));
    }
}
#define RPGMR_OBSERVE_GC() \
    rpgmr_gc_observation rpgmr_gc_observation_scope \
        __attribute__((cleanup(rpgmr_gc_end))) = rpgmr_gc_begin()
#endif
