#ifndef RPGMR_SESSION_SIGNAL_DISPATCH_H
#define RPGMR_SESSION_SIGNAL_DISPATCH_H
#include <signal.h>
#ifdef __cplusplus
extern "C" {
#endif

/* Callback for the permanent host broker. Only its reserved native signals
 * are accepted. context is unused. Registering and retiring this callback on
 * every image worker, and joining them before unload, is the loader's duty.
 * No builder or loader currently selects this candidate. */
int rpgmr_session_signal_dispatch(void *context, int signal,
                                  siginfo_t *info, void *ucontext);

/* Fail closed before publishing an action incompatible with the broker's
 * fixed kernel flags. Storage itself is a separate primitive and deliberately
 * does not imply emulation of SA_RESTART or a switch of signal stack. */
int rpgmr_session_signal_native_action_supported(int signal,
                                                 const struct sigaction *action);

/* Nonzero means a dispatch/mask error occurred. Reset only at quiet setup;
 * an error must prevent session reuse, rather than silently allowing unload. */
int rpgmr_session_signal_dispatch_error(void);
void rpgmr_session_signal_dispatch_reset(void);
#ifdef __cplusplus
}
#endif
#endif
