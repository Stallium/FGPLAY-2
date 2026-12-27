#ifndef FIXTURE_SIGNAL_DOMAIN_COMMON_H
#define FIXTURE_SIGNAL_DOMAIN_COMMON_H
#include <pthread.h>
#include <signal.h>
#include <stdatomic.h>
typedef struct FixtureWorker {
    pthread_mutex_t mutex;
    pthread_cond_t condition;
    int started, release, fast;
    sigset_t expectedMask, beforeMask, afterMask;
    _Atomic int owned;
} FixtureWorker;
#endif
