/* Recoverable USR1 only; compare real Darwin state queried inside the handler. */
#include "../../session-signal-actions.c"
#include <stdio.h>
#include <unistd.h>
static _Atomic uintptr_t observedHandler;
static _Atomic uint32_t observedMask, observedFlags;
static _Atomic int queryState;
static void oracleHandler(int sig, siginfo_t *info, void *context) {
    (void)info; (void)context; struct sigaction a;
    int result = sigaction(sig, NULL, &a);
    if (!result) {
        ActionBits bits = pack(&a);
        atomic_store_explicit(&observedHandler, bits.handler, memory_order_relaxed);
        atomic_store_explicit(&observedMask, bits.mask, memory_order_relaxed);
        atomic_store_explicit(&observedFlags, bits.flags, memory_order_relaxed);
    }
    atomic_store_explicit(&queryState, result, memory_order_relaxed);
}
int main(void) {
    setbuf(stdout, NULL); rpgmr_session_signal_actions_reset();
    struct sigaction before, action, taken, current;
    if (sigaction(SIGUSR1, NULL, &before)) return 2;
    memset(&action, 0, sizeof(action)); action.sa_sigaction = oracleHandler;
    action.sa_flags = SA_RESETHAND | SA_SIGINFO | SA_RESTART;
    sigemptyset(&action.sa_mask); sigaddset(&action.sa_mask, SIGUSR2); sigaddset(&action.sa_mask, SIGALRM);
    if (rpgmr_session_signal_action(SIGUSR1, &action, NULL) || rpgmr_session_signal_take(SIGUSR1, &taken) || rpgmr_session_signal_action(SIGUSR1, NULL, &current)) return 2;
    if (sigaction(SIGUSR1, &action, NULL) || raise(SIGUSR1) || sigaction(SIGUSR1, &before, NULL)) return 2;
    ActionBits private = pack(&current);
    uintptr_t handler = atomic_load_explicit(&observedHandler, memory_order_relaxed);
    uint32_t mask = atomic_load_explicit(&observedMask, memory_order_relaxed), flags = atomic_load_explicit(&observedFlags, memory_order_relaxed);
    int match = private.handler == handler && private.mask == mask && private.flags == flags && atomic_load_explicit(&queryState, memory_order_relaxed) == 0;
    printf("RESET_ORACLE kernelDefault=%d kernelMask=%u kernelFlags=%u privateDefault=%d privateMask=%u privateFlags=%u match=%d\n", handler == 0, mask, flags, private.handler == 0, private.mask, private.flags, match);
    return match ? 0 : 1;
}
