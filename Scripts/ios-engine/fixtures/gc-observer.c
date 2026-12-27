/* Exercise the actual observer header; only its clock dependency is wrapped. */
#include <assert.h>
#include <errno.h>
#include <math.h>
#include <stdio.h>
#include <string.h>
#include <time.h>
static int synthetic, wallCalls, cpuCalls, failWallAt, failCPUAt;
static int fixture_clock_gettime(clockid_t clock, struct timespec *value) {
    int call;
    if (clock == CLOCK_MONOTONIC) {
        call = ++wallCalls;
        if (call == failWallAt) { errno = EIO; return -1; }
        if (synthetic) { value->tv_sec = call == 1 ? 100 : 101; value->tv_nsec = call == 1 ? 990000000 : 10000000; return 0; }
    } else if (clock == CLOCK_THREAD_CPUTIME_ID) {
        call = ++cpuCalls;
        if (call == failCPUAt) { errno = EIO; return -1; }
        if (synthetic) { value->tv_sec = 5; value->tv_nsec = call == 1 ? 1000000 : 6000000; return 0; }
    } else { assert(!"Unexpected observer clock"); }
    return clock_gettime(clock, value);
}
#define clock_gettime fixture_clock_gettime
#include "session-gc-observer.h"
#undef clock_gettime
static int callbacks1, callbacks2, cases;
static double observedWall, observedCPU;
static void callback1(double wall) { ++callbacks1; observedWall = wall; }
static void callback2(double wall, double cpu) { ++callbacks2; observedWall = wall; observedCPU = cpu; }
static void reset(int fake) {
    rpgmr_session_set_gc_observer(NULL);
    synthetic = fake; wallCalls = cpuCalls = failWallAt = failCPUAt = 0;
    callbacks1 = callbacks2 = 0; observedWall = observedCPU = -999;
}
static void report(const char *name) {
    ++cases;
    printf("{\"case\":\"%s\",\"v1Callbacks\":%d,\"v2Callbacks\":%d,\"wallClockCalls\":%d,\"cpuClockCalls\":%d,\"wallMS\":%.6f,\"threadCPUMS\":%.6f}\n", name, callbacks1, callbacks2, wallCalls, cpuCalls, observedWall, observedCPU);
}
static void scope_return(void) { RPGMR_OBSERVE_GC(); assert(!callbacks1 && !callbacks2); return; }
static double cpuNow(void) {
    struct timespec value; assert(clock_gettime(CLOCK_THREAD_CPUTIME_ID, &value) == 0);
    return value.tv_sec + value.tv_nsec / 1e9;
}
int main(void) {
    reset(1); { RPGMR_OBSERVE_GC(); assert(!rpgmr_gc_observation_scope.enabled); }
    assert(!wallCalls && !cpuCalls && !callbacks1 && !callbacks2); report("disabled-no-clocks");

    reset(1); rpgmr_session_set_gc_observer(callback1);
    { RPGMR_OBSERVE_GC(); assert(rpgmr_gc_observation_scope.enabled); assert(!callbacks1); }
    assert(callbacks1 == 1 && !callbacks2 && wallCalls == 2 && !cpuCalls && observedWall == 20); report("v1-exit-no-cpu");

    reset(1); rpgmr_session_set_gc_observer_v2(callback2);
    { RPGMR_OBSERVE_GC(); assert(rpgmr_gc_observation_scope.cpuValid); assert(!callbacks2); }
    assert(callbacks2 == 1 && !callbacks1 && wallCalls == 2 && cpuCalls == 2 && observedWall == 20 && observedCPU == 5); report("v2-exit-wall-cpu");

    reset(1); rpgmr_session_set_gc_observer(callback1); rpgmr_session_set_gc_observer_v2(callback2); scope_return();
    assert(!callbacks1 && callbacks2 == 1 && cpuCalls == 2); report("v2-replaces-v1-early-return");
    reset(1); rpgmr_session_set_gc_observer_v2(callback2); rpgmr_session_set_gc_observer(callback1); scope_return();
    assert(callbacks1 == 1 && !callbacks2 && !cpuCalls); report("v1-replaces-v2-no-cpu");

    reset(1); rpgmr_session_set_gc_observer_v2(callback2); rpgmr_session_set_gc_observer_v2(NULL); scope_return();
    assert(!callbacks1 && !callbacks2 && !wallCalls && !cpuCalls); report("null-v2-disables");
    reset(1); rpgmr_session_set_gc_observer_v2(callback2); rpgmr_session_set_gc_observer(NULL); scope_return();
    assert(!callbacks1 && !callbacks2 && !wallCalls && !cpuCalls); report("null-v1-disables-v2");

    reset(1); rpgmr_session_set_gc_observer_v2(callback2);
    { RPGMR_OBSERVE_GC(); rpgmr_session_set_gc_observer_v2(NULL); }
    assert(wallCalls == 1 && cpuCalls == 1 && !callbacks2); report("disable-before-exit");

    reset(1); failCPUAt = 1; rpgmr_session_set_gc_observer_v2(callback2); scope_return();
    assert(callbacks2 == 1 && observedWall == 20 && observedCPU == -1 && wallCalls == 2 && cpuCalls == 1); report("cpu-begin-error-wall-valid");
    reset(1); failCPUAt = 2; rpgmr_session_set_gc_observer_v2(callback2); scope_return();
    assert(callbacks2 == 1 && observedWall == 20 && observedCPU == -1 && wallCalls == 2 && cpuCalls == 2); report("cpu-end-error-wall-valid");

    reset(1); failWallAt = 1; rpgmr_session_set_gc_observer_v2(callback2); scope_return();
    assert(!callbacks2 && wallCalls == 1 && !cpuCalls); report("wall-begin-error-disabled");
    reset(1); failWallAt = 2; rpgmr_session_set_gc_observer_v2(callback2); scope_return();
    assert(!callbacks2 && wallCalls == 2 && cpuCalls == 2); report("wall-end-error-no-callback");
    reset(1); failWallAt = 2; rpgmr_session_set_gc_observer(callback1); scope_return();
    assert(!callbacks1 && wallCalls == 2 && !cpuCalls); report("v1-wall-end-error-no-cpu");

    reset(0); rpgmr_session_set_gc_observer_v2(callback2);
    { RPGMR_OBSERVE_GC(); struct timespec rest = {0, 80000000}; while (nanosleep(&rest, &rest) != 0) assert(errno == EINTR); assert(!callbacks2); }
    assert(callbacks2 == 1 && observedWall >= 70 && observedWall < 2000);
    assert(observedCPU >= 0 && observedCPU < 15 && observedCPU < observedWall * 0.25); report("real-sleep80-wall-not-cpu");

    reset(0); rpgmr_session_set_gc_observer_v2(callback2);
    { RPGMR_OBSERVE_GC(); const double until = cpuNow() + 0.010; volatile unsigned long work = 1; while (cpuNow() < until) work = work * 1664525UL + 1013904223UL; (void)work; assert(!callbacks2); }
    assert(callbacks2 == 1 && observedCPU >= 8 && observedCPU <= observedWall + 3 && observedWall >= 8); report("real-busy10-positive-thread-cpu");
    printf("{\"status\":\"PASS\",\"cases\":%d,\"actualHeader\":true}\n", cases);
    return 0;
}
