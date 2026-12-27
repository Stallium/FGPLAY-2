#ifndef RPGMR_SESSION_SIGNAL_DOMAIN_H
#define RPGMR_SESSION_SIGNAL_DOMAIN_H
#include <pthread.h>
#include <signal.h>
#include <stdint.h>
#include <stddef.h>
#ifdef __cplusplus
extern "C" {
#endif

/* Experimental loader ABI. All callbacks and their state belong to the
 * permanent host. The broker is installed and token admitted before setup.
 * The loader supplies the real pthread_create, never this image's wrapper. */
typedef struct RPGMRSignalHostV1 {
    uint32_t abi;
    size_t size;
    uint64_t token;
    int (*bind)(uint64_t, int (*)(void *, int, siginfo_t *, void *), void *);
    int (*unbind)(uint64_t);
    int (*wake)(uint64_t, pthread_t);
    int (*current)(uint64_t);
    unsigned (*leases)(uint64_t);
    int (*create)(pthread_t *, const pthread_attr_t *, void *(*)(void *), void *);
} RPGMRSignalHostV1;

/* Setup/finish require externally enforced quiescence. One setup per image.
 * Enter/leave run on the exclusively leased primary worker. Created native
 * workers retain host-owned leases until the host TSD destructor runs.
 * Disarm/finish also require every image-created native worker to have been
 * joined through this image's pthread_join, after all TLS destructors finish.
 * Zero broker leases alone cannot retire a worker. The primary worker and
 * asynchronous work created in other images remain host responsibilities. */
__attribute__((visibility("default")))
int rpgmr_session_signals_initialize(const RPGMRSignalHostV1 *host);
__attribute__((visibility("default")))
int rpgmr_session_signals_enter(void);
__attribute__((visibility("default")))
int rpgmr_session_signals_leave(void);
/* After worker/timer joins, BEFORE the VM or its TLS is freed. Requires the
 * primary lease only. Native fatal faults then retain native termination;
 * VTALRM/PIPE/SYS during native cleanup no longer call a Ruby handler.
 * A failed disarm rejects VM disposal and must quarantine the image. */
__attribute__((visibility("default")))
int rpgmr_session_signals_disarm(void);
__attribute__((visibility("default")))
int rpgmr_session_signals_finish(void);
/* Read-only diagnostic, including exited-but-unjoined and joining workers.
 * Does not replace disarm/finish or authorize concurrent teardown. */
__attribute__((visibility("default")))
unsigned rpgmr_session_signals_pending_workers(void);

/* This layer stores private dispositions and transports native VTALRM only.
 * Process kill/raise and detached native workers are deliberately rejected;
 * Ruby self-signal semantics require a separate VM-level adapter before this
 * profile can be admitted for games. Only an opt-in experimental builder
 * selects it; it is not adopted by the app or bindings loader. */
#ifdef __cplusplus
}
#endif
#endif
