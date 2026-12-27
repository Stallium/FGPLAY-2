/* Ordinary libc declarations in a separate translation unit, linked to the
 * private image's hidden replacements. No runtime body is copied or mocked. */
#include "common.h"
#include "session-signal-domain.h"
#include <errno.h>
#include <setjmp.h>
#include <unistd.h>
#define EXPORT __attribute__((visibility("default")))
static int notificationFD = -1;
static sigjmp_buf jumpTarget;
static volatile sig_atomic_t shouldJump;
static _Atomic unsigned callbackHits;
_Static_assert(ATOMIC_INT_LOCK_FREE == 2, "Fixture callback counter lock-free");
static void callback(int sig) {
    atomic_fetch_add_explicit(&callbackHits, 1, memory_order_relaxed);
    if (shouldJump) siglongjmp(jumpTarget, 1);
    if (notificationFD >= 0) { char byte = sig == SIGVTALRM ? 'v' : (char)sig; (void)write(notificationFD, &byte, 1); }
}
EXPORT int probe_action(int sig, const struct sigaction *a, struct sigaction *old) { return sigaction(sig, a, old); }
EXPORT int probe_config(int fd) {
    notificationFD = fd; struct sigaction action = {0}; action.sa_handler = callback;
    return sigaction(SIGVTALRM, &action, NULL);
}
EXPORT int probe_signal_config(int sig, int fd) {
    notificationFD = fd; struct sigaction action = {0}; action.sa_handler = callback;
    return sigaction(sig, &action, NULL);
}
EXPORT unsigned probe_hits(void) { return atomic_load_explicit(&callbackHits, memory_order_relaxed); }
EXPORT ssize_t probe_write(int fd) { return write(fd, "x", 1); }
EXPORT int probe_create(pthread_t *t, const pthread_attr_t *a, void *(*start)(void *), void *context) { return pthread_create(t, a, start, context); }
EXPORT int probe_pthread_kill(pthread_t t, int sig) { return pthread_kill(t, sig); }
EXPORT int probe_detach(pthread_t t) { return pthread_detach(t); }
EXPORT int probe_cancel(pthread_t t) { return pthread_cancel(t); }
EXPORT int probe_kill(pid_t pid, int sig) { return kill(pid, sig); }
EXPORT int probe_raise(int sig) { return raise(sig); }
EXPORT void *probe_worker(void *context) {
    FixtureWorker *w = context; struct sigaction old;
    atomic_store(&w->owned, sigaction(SIGVTALRM, NULL, &old) == 0);
    pthread_sigmask(SIG_SETMASK, NULL, &w->beforeMask);
    pthread_mutex_lock(&w->mutex); w->started = 1; pthread_cond_broadcast(&w->condition);
    while (!w->release && !w->fast) pthread_cond_wait(&w->condition, &w->mutex);
    pthread_mutex_unlock(&w->mutex);
    pthread_sigmask(SIG_SETMASK, NULL, &w->afterMask);
    return (void *)0x1234;
}
EXPORT int probe_jump_self(void) {
    shouldJump = 1;
    if (sigsetjmp(jumpTarget, 1)) { shouldJump = 0; return 1; }
    int result = pthread_kill(pthread_self(), SIGVTALRM); shouldJump = 0;
    return result ? -1 : 0;
}
EXPORT int probe_jump_create(pthread_t *thread, FixtureWorker *worker) {
    shouldJump = 1;
    if (sigsetjmp(jumpTarget, 1)) { shouldJump = 0; return 1; }
    int result = pthread_create(thread, NULL, probe_worker, worker); shouldJump = 0;
    return result ? -1 : 0;
}
