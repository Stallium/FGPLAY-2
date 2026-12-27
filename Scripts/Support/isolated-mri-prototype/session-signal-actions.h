#ifndef RPGMR_SESSION_SIGNAL_ACTIONS_H
#define RPGMR_SESSION_SIGNAL_ACTIONS_H
#include <signal.h>
#ifdef __cplusplus
extern "C" {
#endif

/* Experimental image-owned action storage, not libc interposition. No kernel
 * disposition, thread mask, alternate stack or callback is changed here.
 * All calls, including exchange/take, are lock-free on the supported ARM64
 * Darwin target. Initialize/reset only while this image is externally quiet;
 * that lifecycle requirement is not inferred from an empty action table. */
void rpgmr_session_signal_actions_reset(void);
int rpgmr_session_signal_action(int signal, const struct sigaction *action,
                                struct sigaction *previous);

/* Obtain the action to dispatch, atomically consuming SA_RESETHAND when set.
 * The dispatcher still owns mask/flag semantics, DFL/IGN policy and lifetime
 * gates. This function neither calls the handler nor makes it safe to unload.
 * Returning an action with SA_RESTART does not emulate syscall restarting. */
int rpgmr_session_signal_take(int signal, struct sigaction *action);
#ifdef __cplusplus
}
#endif
#endif
