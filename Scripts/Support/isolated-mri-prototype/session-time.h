#ifndef RPGMR_SESSION_TIME_H
#define RPGMR_SESSION_TIME_H
#include <stddef.h>
#ifdef __cplusplus
extern "C" {
#endif
/* One successful initialization per disposable image, on the VM owner thread.
 * Private ENV must already exist. Both defaults are explicit, owned copies;
 * missing ENV['TZ'] selects defaultZone. No process TZ/locale is changed.
 * Initialization precedes all MRI and extension calls. */
unsigned rpgmr_session_time_abi(void);
int rpgmr_session_time_initialize(const char *defaultZone, const char *localeName);
int rpgmr_session_time_ready(void);
/* After Ruby cleanup and joins, before private ENV/allocator/image disposal.
 * Must run on the initializer thread. EBUSY for known live worker buffers is
 * an additional guard, NOT proof that all reentrant callers have joined. */
int rpgmr_session_time_destroy(void);
size_t rpgmr_session_time_buffer_count(void);
#ifdef __cplusplus
}
#endif
#endif
