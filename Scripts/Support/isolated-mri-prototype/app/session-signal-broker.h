#ifndef RPGMR_SESSION_SIGNAL_BROKER_H
#define RPGMR_SESSION_SIGNAL_BROKER_H
#include <pthread.h>
#include <signal.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif

/* Permanent-host experimental API, not linked into the app yet. Install once
 * during controlled host startup, before components can claim these signals.
 * Existing nondefault owners and an active ITIMER_VIRTUAL are rejected.
 * Installation reserves VTALRM/BUS/SEGV/ILL/FPE/PIPE/SYS for the host lifetime.
 * Native SIGPIPE is always consumed: Darwin may direct it to the process, so
 * it cannot identify a VM by its recipient. I/O still returns EPIPE. This is a
 * permanent startup policy, including threads without a lease. A preexisting
 * SIGPIPE ignore disposition is accepted; arbitrary handlers are rejected.
 * There is deliberately no uninstall-at-session-end API. */
int rpgmr_signal_broker_install(void);
int rpgmr_signal_broker_validate(void);

/* One admitted session at a time. 0 is never a valid token. These APIs and
 * bind/unbind/wake are NOT signal-handler APIs. Errors use errno. */
uint64_t rpgmr_signal_broker_begin(void);
int rpgmr_signal_broker_finish(uint64_t token);

/* Runs on the interrupted, exclusively leased worker. Return nonzero if
 * handled. The callback must be async-signal-safe and may longjmp: no handler
 * return counter is used. context and code remain mapped until VM quiescence,
 * all leases removed AND all worker joins/other callback gates completed. */
typedef int (*RPGMRSignalDispatch)(void *context, int signal, siginfo_t *info, void *ucontext);
int rpgmr_signal_broker_bind(uint64_t token, RPGMRSignalDispatch dispatch, void *context);
int rpgmr_signal_broker_unbind(uint64_t token);
int rpgmr_signal_broker_wake(uint64_t token, pthread_t worker);

/* Diagnostic count is only a lease count, never a complete unload gate. */
unsigned rpgmr_signal_broker_lease_count(uint64_t token);

/* Read-only Darwin TSD lookup, including from a bound signal callback. The
 * broker must have completed installation before any caller uses this API. */
int rpgmr_signal_broker_current(uint64_t token);

#ifdef __cplusplus
}
#endif
#endif
