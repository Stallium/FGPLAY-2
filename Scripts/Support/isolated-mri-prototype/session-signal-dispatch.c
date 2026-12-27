#include "session-signal-dispatch.h"
#include "session-signal-actions.h"
#include <errno.h>
#include <pthread.h>
#include <stdatomic.h>

static _Atomic int dispatchError;
_Static_assert(ATOMIC_INT_LOCK_FREE == 2, "Dispatch errors must be signal safe");

static int reserved(int signal) {
    return signal == SIGVTALRM || signal == SIGBUS || signal == SIGSEGV ||
        signal == SIGILL || signal == SIGFPE || signal == SIGPIPE || signal == SIGSYS;
}

int rpgmr_session_signal_native_action_supported(int signal,
                                                 const struct sigaction *action) {
    if (!reserved(signal) || !action) { errno = EINVAL; return -1; }
    if (action->sa_flags & SA_RESTART ||
        (signal == SIGVTALRM && (action->sa_flags & SA_ONSTACK))) {
        errno = ENOTSUP; return -1;
    }
    /* The permanent broker always enters fatal callbacks on the worker's
     * alternate stack when one exists. This is an explicit engine contract,
     * including native actions that omit SA_ONSTACK, not transparent POSIX. */
    return 0;
}

static int failed(int error) {
    int empty = 0;
    atomic_compare_exchange_strong_explicit(&dispatchError, &empty, error,
                                             memory_order_relaxed, memory_order_relaxed);
    return 0;
}

int rpgmr_session_signal_dispatch(void *context, int signal,
                                  siginfo_t *info, void *ucontext) {
    (void)context;
    int saved = errno;
    struct sigaction action;
    if (!reserved(signal)) { failed(EINVAL); errno = saved; return 0; }
    if (rpgmr_session_signal_take(signal, &action) ||
        rpgmr_session_signal_native_action_supported(signal, &action)) {
        failed(errno); errno = saved; return 0;
    }
    if (action.sa_handler == SIG_DFL) { errno = saved; return 0; }
    if (action.sa_handler == SIG_IGN) { errno = saved; return 1; }

    sigset_t previous, desired;
    /* Darwin's legacy sigprocmask can update process/main-thread state.
     * This worker is exclusively leased; use the explicitly per-thread API,
     * whose error code is returned directly instead of through errno. */
    int maskError = pthread_sigmask(SIG_SETMASK, NULL, &previous);
    if (maskError) {
        failed(maskError); errno = saved; return 0;
    }
    desired = previous;
    /* The kernel broker masks this signal on entry. NODEFER removes only
     * that automatic addition; an explicit sa_mask member still wins. */
    if (action.sa_flags & SA_NODEFER) sigdelset(&desired, signal);
    else sigaddset(&desired, signal);
    for (int member = 1; member < NSIG; ++member)
        if (sigismember(&action.sa_mask, member) == 1) sigaddset(&desired, member);
    maskError = pthread_sigmask(SIG_SETMASK, &desired, NULL);
    if (maskError) {
        failed(maskError); errno = saved; return 0;
    }

    /* No lock, allocation, read pin or active-handler count spans this call.
     * A siglongjmp restores its own saved mask as with a native handler; it
     * must never strand an unload counter that required returning here. */
    if (action.sa_flags & SA_SIGINFO) action.sa_sigaction(signal, info, ucontext);
    else action.sa_handler(signal);

    int restored = pthread_sigmask(SIG_SETMASK, &previous, NULL);
    if (restored) failed(restored);
    errno = saved;
    return restored ? 0 : 1;
}

int rpgmr_session_signal_dispatch_error(void) {
    return atomic_load_explicit(&dispatchError, memory_order_relaxed);
}
void rpgmr_session_signal_dispatch_reset(void) {
    atomic_store_explicit(&dispatchError, 0, memory_order_relaxed);
}
