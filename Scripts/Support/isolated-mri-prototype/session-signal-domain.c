#include "session-signal-domain.h"
#include "session-signal-actions.h"
#include "session-signal-dispatch.h"
#include <dlfcn.h>
#include <errno.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define PRIVATE __attribute__((visibility("hidden")))
static RPGMRSignalHostV1 host;
/* 0 fresh, 1 active, 2 finished, 3 disarmed. One VM per image mapping. */
static _Atomic int state;
static _Atomic int lifecycleError;
/* A broker lease may disappear before another TLS destructor has completed.
 * Only a successful native join retires an image's worker record. Records use
 * libc allocation, not the VM arena which cleanup is about to destroy. */
typedef struct WorkerRecord {
    pthread_t thread;
    int joining;
    struct WorkerRecord *next;
} WorkerRecord;
static pthread_mutex_t workersLock = PTHREAD_MUTEX_INITIALIZER;
static WorkerRecord *workers;
static _Atomic unsigned pendingWorkers;
static void *systemImage;
static int (*nativeJoin)(pthread_t, void **);
_Static_assert(ATOMIC_INT_LOCK_FREE == 2, "Signal-domain status must be lock-free");
static int fail(int error) { errno = error; return -1; }
static int active(void) {
    if (atomic_load_explicit(&state, memory_order_acquire) != 1)
        return fail(ENXIO);
    return 0;
}
static int owned(void) {
    if (active()) return -1;
    return host.current(host.token) ? 0 : fail(EPERM);
}
static int nativeSignal(int sig) {
    return sig == SIGVTALRM || sig == SIGBUS || sig == SIGSEGV ||
        sig == SIGILL || sig == SIGFPE || sig == SIGPIPE || sig == SIGSYS;
}
static int dispatch(void *context, int sig, siginfo_t *info, void *ucontext) {
    if (atomic_load_explicit(&state, memory_order_acquire) != 1)
        return sig == SIGVTALRM || sig == SIGPIPE || sig == SIGSYS;
    return rpgmr_session_signal_dispatch(context, sig, info, ucontext);
}

/* Never hold registry locks across an asynchronous Ruby callback/longjmp or
 * cancellation. Host cancellation of exclusively leased workers is outside
 * this ABI; image-originated cancellation is rejected below. */
typedef struct WorkerGuard { sigset_t mask; int cancellation; } WorkerGuard;
static int guardWorkers(WorkerGuard *guard) {
    int error = pthread_setcancelstate(PTHREAD_CANCEL_DISABLE, &guard->cancellation);
    if (error) return error;
    sigset_t reserved;
    sigemptyset(&reserved);
    sigaddset(&reserved, SIGVTALRM); sigaddset(&reserved, SIGBUS);
    sigaddset(&reserved, SIGSEGV); sigaddset(&reserved, SIGILL);
    sigaddset(&reserved, SIGFPE); sigaddset(&reserved, SIGPIPE); sigaddset(&reserved, SIGSYS);
    error = pthread_sigmask(SIG_BLOCK, &reserved, &guard->mask);
    if (error) pthread_setcancelstate(guard->cancellation, NULL);
    return error;
}
static void unguardWorkers(const WorkerGuard *guard) {
    /* A pending callback may longjmp as soon as the mask is restored. */
    int error = pthread_setcancelstate(guard->cancellation, NULL);
    if (error) atomic_store_explicit(&lifecycleError, error, memory_order_relaxed);
    error = pthread_sigmask(SIG_SETMASK, &guard->mask, NULL);
    if (error) atomic_store_explicit(&lifecycleError, error, memory_order_relaxed);
}

/* Called only with cancellation and reserved delivery disabled. No lock is
 * held while waiting for the worker and all of its TLS destructors. */
static int joinWorker(pthread_t thread, void **result) {
    pthread_mutex_lock(&workersLock);
    WorkerRecord *record = workers;
    while (record && !pthread_equal(record->thread, thread)) record = record->next;
    int error = !record ? ENOTSUP : record->joining ? EINVAL :
        pthread_equal(thread, pthread_self()) ? EDEADLK : 0;
    if (!error) record->joining = 1;
    pthread_mutex_unlock(&workersLock);
    if (error) return error;
    error = nativeJoin(thread, result);
    pthread_mutex_lock(&workersLock);
    if (error) record->joining = 0;
    else {
        WorkerRecord **cursor = &workers;
        while (*cursor != record) cursor = &(*cursor)->next;
        *cursor = record->next;
        atomic_fetch_sub_explicit(&pendingWorkers, 1, memory_order_release);
    }
    pthread_mutex_unlock(&workersLock);
    if (!error) free(record);
    return error;
}

int rpgmr_session_signals_initialize(const RPGMRSignalHostV1 *value) {
    if (atomic_load_explicit(&state, memory_order_relaxed)) return fail(EALREADY);
    if (!value || value->abi != 1 || value->size != sizeof(*value) ||
        !value->token || !value->bind || !value->unbind || !value->wake ||
        !value->current || !value->leases || !value->create) return fail(EINVAL);
    void *image = dlopen("/usr/lib/libSystem.B.dylib", RTLD_NOW | RTLD_LOCAL);
    if (!image) return fail(ENOENT);
    int (*join)(pthread_t, void **) = dlsym(image, "pthread_join");
    if (!join) { dlclose(image); return fail(ENOENT); }
    systemImage = image;
    nativeJoin = join;
    host = *value;
    rpgmr_session_signal_actions_reset();
    rpgmr_session_signal_dispatch_reset();
    atomic_store_explicit(&state, 1, memory_order_release);
    return 0;
}
int rpgmr_session_signals_enter(void) {
    if (active()) return -1;
    return host.bind(host.token, dispatch, NULL);
}
int rpgmr_session_signals_leave(void) {
    int current = atomic_load_explicit(&state, memory_order_acquire);
    if (current != 1 && current != 3) return fail(ENXIO);
    return host.unbind(host.token);
}
int rpgmr_session_signals_disarm(void) {
    if (owned()) return -1;
    if (host.leases(host.token) != 1 ||
        atomic_load_explicit(&pendingWorkers, memory_order_acquire)) return fail(EBUSY);
    atomic_store_explicit(&state, 3, memory_order_release);
    return 0;
}
int rpgmr_session_signals_finish(void) {
    if (atomic_load_explicit(&state, memory_order_acquire) != 3) return fail(EBUSY);
    if (host.leases(host.token) ||
        atomic_load_explicit(&pendingWorkers, memory_order_acquire)) return fail(EBUSY);
    int error = rpgmr_session_signal_dispatch_error();
    if (!error) error = atomic_load_explicit(&lifecycleError, memory_order_relaxed);
    if (error) return fail(error);
    if (dlclose(systemImage)) return fail(EBUSY);
    systemImage = NULL;
    nativeJoin = NULL;
    atomic_store_explicit(&state, 2, memory_order_release);
    return 0;
}
unsigned rpgmr_session_signals_pending_workers(void) {
    return atomic_load_explicit(&pendingWorkers, memory_order_acquire);
}

PRIVATE int sigaction(int sig, const struct sigaction *action, struct sigaction *previous) {
    if (owned()) return -1;
    if (action && nativeSignal(sig) &&
        rpgmr_session_signal_native_action_supported(sig, action)) return -1;
    return rpgmr_session_signal_action(sig, action, previous);
}
PRIVATE void (*signal(int sig, void (*handler)(int)))(int) {
    struct sigaction action, previous;
    memset(&action, 0, sizeof(action));
    action.sa_handler = handler;
    action.sa_flags = SA_RESTART;
    return sigaction(sig, &action, &previous) ? SIG_ERR : previous.sa_handler;
}

/* Publication handshake: the parent may immediately send VTALRM as soon as
 * pthread_create returns. Do not return success before the child is bound.
 * The child's last access to this stack record is mutex_unlock; the parent
 * reacquires that mutex before destroying the record. No image-owned TLS key
 * is created by this trampoline. The host lease outlives this return and is
 * retired by the permanent broker's TSD destructor. */
typedef struct StartGate {
    pthread_mutex_t mutex;
    pthread_cond_t condition;
    int ready, error;
    void *(*start)(void *);
    void *argument;
    sigset_t initialMask;
} StartGate;
static void *startWorker(void *context) {
    StartGate *gate = context;
    void *(*start)(void *) = gate->start;
    void *argument = gate->argument;
    sigset_t initialMask = gate->initialMask;
    int error = rpgmr_session_signals_enter() ? errno : 0;
    pthread_mutex_lock(&gate->mutex);
    gate->error = error;
    gate->ready = 1;
    pthread_cond_signal(&gate->condition);
    pthread_mutex_unlock(&gate->mutex);
    int maskError = pthread_sigmask(SIG_SETMASK, &initialMask, NULL);
    if (maskError) atomic_store_explicit(&lifecycleError, maskError, memory_order_relaxed);
    /* A failure is quarantined at finish. It cannot permit client code to run
     * with an unknown mask, even though the parent has received its handle. */
    if (maskError) return NULL;
    return error ? NULL : start(argument);
}
PRIVATE int pthread_create(pthread_t *thread, const pthread_attr_t *attributes,
                           void *(*start)(void *), void *argument) {
    int saved = errno;
    if (owned()) { int error = errno; errno = saved; return error; }
    if (!thread || !start) return EINVAL;
    int detachState = PTHREAD_CREATE_JOINABLE, error;
    if (attributes && (error = pthread_attr_getdetachstate(attributes, &detachState)))
        return error;
    if (detachState != PTHREAD_CREATE_JOINABLE) return ENOTSUP;
    /* Protect allocation too: a callback jump must not strand an unpublished
     * record or synchronization primitive before host.create is reached. */
    WorkerGuard guard;
    error = guardWorkers(&guard);
    if (error) { errno = saved; return error; }
    WorkerRecord *record = calloc(1, sizeof(*record));
    if (!record) { unguardWorkers(&guard); errno = saved; return ENOMEM; }
    StartGate gate = { .start = start, .argument = argument };
    if ((error = pthread_mutex_init(&gate.mutex, NULL))) {
        free(record); unguardWorkers(&guard); errno = saved; return error;
    }
    if ((error = pthread_cond_init(&gate.condition, NULL))) {
        pthread_mutex_destroy(&gate.mutex); free(record);
        unguardWorkers(&guard); errno = saved; return error;
    }
    gate.initialMask = guard.mask;
    error = host.create(thread, attributes, startWorker, &gate);
    if (!error) {
        record->thread = *thread;
        pthread_mutex_lock(&workersLock);
        record->next = workers;
        workers = record;
        atomic_fetch_add_explicit(&pendingWorkers, 1, memory_order_release);
        pthread_mutex_unlock(&workersLock);
        pthread_mutex_lock(&gate.mutex);
        while (!gate.ready) pthread_cond_wait(&gate.condition, &gate.mutex);
        error = gate.error;
        pthread_mutex_unlock(&gate.mutex);
        /* A failed bind never invokes image client code and is joined before
         * exposing the failure. The caller therefore owns no failed child. */
        if (error) {
            int joined = joinWorker(*thread, NULL);
            if (joined) {
                atomic_store_explicit(&lifecycleError, joined, memory_order_relaxed);
                error = joined;
            }
        }
    }
    else free(record);
    pthread_cond_destroy(&gate.condition);
    pthread_mutex_destroy(&gate.mutex);
    /* A pending broker callback may longjmp as soon as the mask is restored.
     * Restore cancellation state first so that jump cannot strand it disabled.
     * Host cancellation of exclusively leased workers is outside this ABI;
     * image-originated pthread_cancel is rejected below. */
    unguardWorkers(&guard);
    errno = saved;
    return error;
}
PRIVATE int pthread_join(pthread_t thread, void **result) {
    int saved = errno;
    if (owned()) { int error = errno; errno = saved; return error; }
    WorkerGuard guard;
    int error = guardWorkers(&guard);
    if (!error) { error = joinWorker(thread, result); unguardWorkers(&guard); }
    errno = saved;
    return error;
}
PRIVATE int pthread_detach(pthread_t thread) { (void)thread; return ENOTSUP; }
PRIVATE int pthread_cancel(pthread_t thread) { (void)thread; return ENOTSUP; }
PRIVATE int pthread_kill(pthread_t thread, int sig) {
    int saved = errno;
    if (owned()) { int error = errno; errno = saved; return error; }
    if (sig != SIGVTALRM) return ENOTSUP;
    int error = host.wake(host.token, thread) ? errno : 0;
    errno = saved;
    return error;
}
PRIVATE int kill(pid_t pid, int sig) {
    if (owned()) return -1;
    if (pid == getpid() && sig == 0) return 0;
    return fail(ENOTSUP);
}
PRIVATE int killpg(pid_t group, int sig) {
    (void)group; (void)sig; return fail(ENOTSUP);
}
PRIVATE int raise(int sig) { (void)sig; return fail(ENOTSUP); }
