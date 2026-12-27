#include "session-signal-actions.h"
#include <errno.h>
#include <stdatomic.h>
#include <stdint.h>
#include <string.h>

#if !defined(__APPLE__) || !defined(__aarch64__)
#error This signal-action representation is supported only on Darwin ARM64.
#endif

/* Darwin's public action is exactly a pointer, a 32-bit mask and 32-bit flags.
 * Store the complete tuple in ONE lock-free atomic. Separate atomic fields can
 * expose a handler with another writer's mask/flags; a seqlock or writer lock
 * can deadlock when the interrupted writer is on this same signal stack.
 * No pointer to an allocated action is published, so a longjmp cannot strand
 * a reader pin or prevent reclamation. Code pointers still require VM gates. */
typedef struct ActionBits {
    uintptr_t handler;
    uint32_t mask;
    uint32_t flags;
} ActionBits;
_Static_assert(sizeof(sigset_t) == sizeof(uint32_t), "Darwin mask representation changed");
_Static_assert(sizeof(((struct sigaction *)0)->sa_handler) == sizeof(uintptr_t), "handler width changed");
_Static_assert(sizeof(((struct sigaction *)0)->sa_sigaction) == sizeof(uintptr_t), "siginfo handler width changed");
_Static_assert(sizeof(ActionBits) == 16, "action tuple must have no padding");
_Static_assert(__atomic_always_lock_free(sizeof(ActionBits), 0), "signal actions must not call a lock-based atomic runtime");

static _Atomic(ActionBits) actions[NSIG];

static int fail(int error) { errno = error; return -1; }
static int validSignal(int signal) {
    /* Darwin rejects even read-only queries for these dispositions. */
    return signal > 0 && signal < NSIG && signal != SIGKILL && signal != SIGSTOP;
}

static ActionBits pack(const struct sigaction *action) {
    ActionBits value;
    memcpy(&value.handler, &action->sa_handler, sizeof(value.handler));
    memcpy(&value.mask, &action->sa_mask, sizeof(value.mask));
    value.flags = (uint32_t)action->sa_flags;
    return value;
}

static void unpack(ActionBits value, struct sigaction *action) {
    memset(action, 0, sizeof(*action));
    memcpy(&action->sa_handler, &value.handler, sizeof(value.handler));
    memcpy(&action->sa_mask, &value.mask, sizeof(value.mask));
    action->sa_flags = (int)value.flags;
}

static ActionBits defaultAction(void) {
    struct sigaction action;
    memset(&action, 0, sizeof(action));
    action.sa_handler = SIG_DFL;
    sigemptyset(&action.sa_mask);
    return pack(&action);
}

void rpgmr_session_signal_actions_reset(void) {
    ActionBits value = defaultAction();
    for (int signal = 0; signal < NSIG; ++signal)
        atomic_store_explicit(&actions[signal], value, memory_order_relaxed);
}

int rpgmr_session_signal_action(int signal, const struct sigaction *action,
                                struct sigaction *previous) {
    if (!validSignal(signal)) return fail(EINVAL);
    ActionBits value;
    if (action) {
        const uint32_t supported = SA_ONSTACK | SA_RESTART | SA_RESETHAND |
            SA_NOCLDSTOP | SA_NODEFER | SA_NOCLDWAIT | SA_SIGINFO;
        /* Capture all input before publishing an old action: callers may pass
         * the same struct for both arguments, as with native sigaction. */
        value = pack(action);
        if (action->sa_handler == SIG_ERR || (value.flags & ~supported))
            return fail(EINVAL);
        /* KILL/STOP can never be blocked. Normalize as the kernel does without
         * relying on a process-global mask or modifying the caller's struct. */
        value.mask &= ~((UINT32_C(1) << (SIGKILL - 1)) | (UINT32_C(1) << (SIGSTOP - 1)));
        value = atomic_exchange_explicit(&actions[signal], value, memory_order_acq_rel);
    } else {
        value = atomic_load_explicit(&actions[signal], memory_order_acquire);
    }
    if (previous) unpack(value, previous);
    return 0;
}

int rpgmr_session_signal_take(int signal, struct sigaction *action) {
    if (!validSignal(signal) || !action) return fail(EINVAL);
    ActionBits value = atomic_load_explicit(&actions[signal], memory_order_acquire);
    while (value.flags & SA_RESETHAND) {
        /* Darwin resets the handler and clears RESETHAND/SIGINFO, but keeps
         * sa_mask and the other flags. A DFL/empty replacement loses observable
         * oldaction state (the native one-shot oracle covers mask/RESTART). */
        ActionBits next = value;
        next.handler = defaultAction().handler;
        next.flags &= ~(uint32_t)(SA_RESETHAND | SA_SIGINFO);
        if (atomic_compare_exchange_weak_explicit(&actions[signal], &value, next,
                memory_order_acq_rel, memory_order_acquire)) break;
        /* A concurrent replacement is re-evaluated in its entirety. Never
         * clear a newer handler after merely reading an older one-shot. */
    }
    unpack(value, action);
    return 0;
}
