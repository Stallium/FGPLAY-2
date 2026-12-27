#include "session-signal-broker.h"
#include <errno.h>
#include <limits.h>
#include <stdlib.h>
#include <stdatomic.h>
#include <string.h>
#include <sys/time.h>
#include <unistd.h>

#if !defined(__APPLE__)
#error This experimental signal router requires the reviewed Darwin TSD implementation.
#endif

typedef struct WorkerLease {
    uint64_t token;
    pthread_t thread;
    RPGMRSignalDispatch dispatch;
    void *context;
    struct WorkerLease *next;
} WorkerLease;

static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_key_t workerKey;
static WorkerLease *workers;
static unsigned leaseCount;
static uint64_t activeToken, lastToken;
static int installed;
static const int ownedSignals[] = {SIGVTALRM, SIGBUS, SIGSEGV, SIGILL, SIGFPE, SIGPIPE, SIGSYS};

static int fail(int error) { errno = error; return -1; }

static void ownedSet(sigset_t *set) {
    sigemptyset(set);
    for (unsigned i = 0; i < sizeof(ownedSignals) / sizeof(*ownedSignals); ++i)
        sigaddset(set, ownedSignals[i]);
}

/* A callback may longjmp, including a self-wakeup delivered synchronously by
 * pthread_kill. Mask every owned signal before waiting for/holding lock and
 * restore only after unlocking, on every return path. Ordinary C cleanup by
 * itself would not survive longjmp; the mask is what prevents that jump while
 * the lock or a partially published record is live. */
typedef struct BrokerGuard {
    sigset_t previous;
    int masked, locked;
} BrokerGuard;
static _Atomic int maskRestoreError;
_Static_assert(ATOMIC_INT_LOCK_FREE == 2, "Signal broker requires lock-free status storage");

static int acquireBroker(BrokerGuard *guard) {
    sigset_t owned;
    ownedSet(&owned);
    int error = pthread_sigmask(SIG_BLOCK, &owned, &guard->previous);
    if (error) return fail(error);
    guard->masked = 1;
    error = pthread_mutex_lock(&lock);
    if (error) return fail(error);
    guard->locked = 1;
    return 0;
}
static void releaseBroker(BrokerGuard *guard) {
    int saved = errno;
    if (guard->locked) {
        int error = pthread_mutex_unlock(&lock);
        guard->locked = 0;
        if (error) atomic_store_explicit(&maskRestoreError, error, memory_order_relaxed);
    }
    if (guard->masked) {
        guard->masked = 0;
        int error = pthread_sigmask(SIG_SETMASK, &guard->previous, NULL);
        if (error) atomic_store_explicit(&maskRestoreError, error, memory_order_relaxed);
    }
    errno = saved;
}
#define BROKER_GUARD(failureValue) \
    BrokerGuard guard __attribute__((cleanup(releaseBroker))) = {0}; \
    if (acquireBroker(&guard)) return failureValue

/* No mutex, allocation, logging, dyld lookup or image-owned TLS destructor is
 * used by this handler. Darwin pthread_getspecific is a direct TSD lookup;
 * this platform-specific prerequisite is documented in SIGNALS_DESIGN.md. */
static void brokerHandler(int signal, siginfo_t *info, void *ucontext) {
    int saved = errno;
    /* Darwin write(EPIPE) can send SIGPIPE to the PROCESS, not the writer.
     * Its recipient therefore does not identify the owning VM. The permanent
     * app policy consumes native SIGPIPE everywhere and reports the original
     * I/O error (EPIPE) to the caller. Never attribute it to another thread's
     * VM, nor kill the host because that thread has no lease. Script-generated
     * Process.kill(:PIPE, self) remains a separate, private VM operation.
     * This startup ownership rule also covers libc/dependency-internal writes
     * without changing fileglob flags shared with the host through dup. */
    if (signal == SIGPIPE) {
        errno = saved;
        return;
    }
    WorkerLease *lease = pthread_getspecific(workerKey);
    if (lease && lease->dispatch(lease->context, signal, info, ucontext)) {
        errno = saved;
        return;
    }
    if (signal == SIGVTALRM) {
        errno = saved;
        return;
    }
    /* A fatal native fault without a recovering owner remains fatal. This is
     * the only path that releases a kernel slot: the process is terminating,
     * not moving on to another game with potentially corrupted memory. */
    struct sigaction action;
    memset(&action, 0, sizeof(action));
    action.sa_handler = SIG_DFL;
    sigemptyset(&action.sa_mask);
    sigaction(signal, &action, NULL);
    sigset_t one;
    sigemptyset(&one);
    sigaddset(&one, signal);
    sigprocmask(SIG_UNBLOCK, &one, NULL);
    raise(signal);
    _exit(128 + signal);
}

static void desiredAction(int signal, struct sigaction *action) {
    memset(action, 0, sizeof(*action));
    action->sa_sigaction = brokerHandler;
    action->sa_flags = SA_SIGINFO | (signal == SIGVTALRM ? 0 : SA_ONSTACK);
    sigemptyset(&action->sa_mask);
}

static int actionOwned(int signal, const struct sigaction *action) {
    struct sigaction expected;
    desiredAction(signal, &expected);
    const int relevant = SA_SIGINFO | SA_ONSTACK | SA_RESTART | SA_RESETHAND | SA_NODEFER;
    if (!(action->sa_flags & SA_SIGINFO) || action->sa_sigaction != brokerHandler ||
        (action->sa_flags & relevant) != expected.sa_flags) return 0;
    for (int sig = 1; sig < NSIG; ++sig)
        if (sigismember(&action->sa_mask, sig) != sigismember(&expected.sa_mask, sig)) return 0;
    return 1;
}

static int timerIdle(void) {
    struct itimerval timer;
    if (getitimer(ITIMER_VIRTUAL, &timer)) return -1;
    if (timer.it_value.tv_sec || timer.it_value.tv_usec ||
        timer.it_interval.tv_sec || timer.it_interval.tv_usec) return fail(EBUSY);
    return 0;
}

/* Called under lock. Startup/other host code must honour reserved ownership;
 * checking dispositions cannot make uncoordinated sigaction writes atomic. */
static int validateLocked(void) {
    if (installed != 1) return fail(ENXIO);
    if (atomic_load_explicit(&maskRestoreError, memory_order_relaxed)) return fail(EBUSY);
    for (unsigned i = 0; i < sizeof(ownedSignals) / sizeof(*ownedSignals); ++i) {
        struct sigaction current;
        if (sigaction(ownedSignals[i], NULL, &current)) return -1;
        if (!actionOwned(ownedSignals[i], &current)) return fail(EBUSY);
    }
    return timerIdle();
}

static void unlinkLeaseLocked(WorkerLease *lease) {
    WorkerLease **link = &workers;
    while (*link && *link != lease) link = &(*link)->next;
    if (*link) { *link = lease->next; --leaseCount; }
    free(lease);
}

static void workerExited(void *value) {
    /* libpthread clears this key before the destructor. Do so explicitly too;
     * never dispatch through a freed record while later TLS destructors run. */
    pthread_setspecific(workerKey, NULL);
    BROKER_GUARD();
    unlinkLeaseLocked(value);
}

int rpgmr_signal_broker_install(void) {
    BROKER_GUARD(-1);
    if (installed) {
        int result = validateLocked();
        return result;
    }
    struct sigaction previous[sizeof(ownedSignals) / sizeof(*ownedSignals)];
    for (unsigned i = 0; i < sizeof(ownedSignals) / sizeof(*ownedSignals); ++i) {
        if (sigaction(ownedSignals[i], NULL, &previous[i])) {
            return -1;
        }
        if (previous[i].sa_handler != SIG_DFL &&
            !(ownedSignals[i] == SIGPIPE && previous[i].sa_handler == SIG_IGN)) {
            return fail(EBUSY);
        }
    }
    if (timerIdle()) { return -1; }
    int error = pthread_key_create(&workerKey, workerExited);
    if (error) { return fail(error); }
    unsigned count = 0;
    for (; count < sizeof(ownedSignals) / sizeof(*ownedSignals); ++count) {
        struct sigaction action;
        desiredAction(ownedSignals[count], &action);
        if (sigaction(ownedSignals[count], &action, NULL)) break;
    }
    if (count != sizeof(ownedSignals) / sizeof(*ownedSignals)) {
        int saved = errno;
        unsigned installedBeforeFailure = count;
        /* Only controlled-startup rollback, never a session cleanup. A slot
         * no longer matching ours is left to its new owner. */
        while (count) {
            --count;
            struct sigaction current;
            if (sigaction(ownedSignals[count], NULL, &current) == 0 && actionOwned(ownedSignals[count], &current))
                sigaction(ownedSignals[count], &previous[count], NULL);
        }
        /* A failed rollback or a later host writer could leave our code in a
         * kernel slot. Keep its key alive permanently in that uncertain case
         * and reject admission; a deleted/reused TSD key is not safe there. */
        if (installedBeforeFailure) installed = -1;
        else pthread_key_delete(workerKey);
        return fail(saved);
    }
    installed = 1;
    return 0;
}

int rpgmr_signal_broker_validate(void) {
    BROKER_GUARD(-1);
    int result = validateLocked();
    return result;
}

uint64_t rpgmr_signal_broker_begin(void) {
    BROKER_GUARD(0);
    if (validateLocked()) { return 0; }
    if (activeToken || leaseCount) { errno = EBUSY; return 0; }
    if (lastToken == UINT64_MAX) { errno = EOVERFLOW; return 0; }
    activeToken = ++lastToken;
    uint64_t token = activeToken;
    return token;
}

int rpgmr_signal_broker_finish(uint64_t token) {
    BROKER_GUARD(-1);
    if (!token || token != activeToken) { return fail(EINVAL); }
    if (leaseCount) { return fail(EBUSY); }
    if (validateLocked()) { return -1; }
    activeToken = 0;
    return 0;
}

int rpgmr_signal_broker_bind(uint64_t token, RPGMRSignalDispatch dispatch, void *context) {
    if (!dispatch) return fail(EINVAL);
    BROKER_GUARD(-1);
    if (installed != 1 || !token || token != activeToken) { return fail(EINVAL); }
    if (pthread_getspecific(workerKey)) { return fail(EALREADY); }
    if (leaseCount == UINT_MAX) { return fail(EOVERFLOW); }
    WorkerLease *lease = calloc(1, sizeof(*lease));
    if (!lease) { return fail(ENOMEM); }
    lease->token = token; lease->thread = pthread_self();
    lease->dispatch = dispatch; lease->context = context;
    int error = pthread_setspecific(workerKey, lease);
    if (error) { free(lease); return fail(error); }
    lease->next = workers; workers = lease; ++leaseCount;
    return 0;
}

int rpgmr_signal_broker_unbind(uint64_t token) {
    BROKER_GUARD(-1);
    if (installed != 1) return fail(ENXIO);
    WorkerLease *lease = pthread_getspecific(workerKey);
    if (!lease || lease->token != token) return fail(EINVAL);
    int error = pthread_setspecific(workerKey, NULL);
    if (error) return fail(error);
    unlinkLeaseLocked(lease);
    return 0;
}

int rpgmr_signal_broker_wake(uint64_t token, pthread_t worker) {
    BROKER_GUARD(-1);
    if (installed != 1 || !token || token != activeToken) { return fail(EINVAL); }
    for (WorkerLease *lease = workers; lease; lease = lease->next) {
        if (lease->token == token && pthread_equal(lease->thread, worker)) {
            int error = pthread_kill(worker, SIGVTALRM);
            return error ? fail(error) : 0;
        }
    }
    return fail(ESRCH);
}

unsigned rpgmr_signal_broker_lease_count(uint64_t token) {
    BROKER_GUARD(UINT_MAX);
    unsigned result = token && token == activeToken ? leaseCount : 0;
    return result;
}

int rpgmr_signal_broker_current(uint64_t token) {
    WorkerLease *lease = pthread_getspecific(workerKey);
    return token && lease && lease->token == token;
}
