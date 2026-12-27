#include "session-dynamic-loader.h"
#include <dlfcn.h>
#include <errno.h>
#include <pthread.h>
#include <stdatomic.h>
#include <string.h>

#define PRIVATE __attribute__((visibility("hidden")))
static RPGMRDynamicLoaderHostV1 host;
static pthread_t owner;
static pthread_key_t errorKey;
static _Atomic unsigned state;
static _Atomic int tlsError;
static char unavailable[] = "Private native loader is not initialized";
static char denied[] = "External native libraries are disabled for reusable Ruby sessions";

static int fail(int error) { errno = error; return -1; }
unsigned rpgmr_session_dynamic_loader_state(void) {
    return atomic_load_explicit(&state, memory_order_acquire);
}
int rpgmr_session_dynamic_loader_initialize(const RPGMRDynamicLoaderHostV1 *value) {
    if (rpgmr_session_dynamic_loader_state()) return fail(EALREADY);
    if (!value || value->abi != 1 || value->size != sizeof(*value) ||
        !value->open || !value->error || value->open == dlopen || value->error == dlerror)
        return fail(EINVAL);
    int error = pthread_key_create(&errorKey, NULL);
    if (error) return fail(error);
    host = *value;
    owner = pthread_self();
    atomic_store_explicit(&state, 1, memory_order_release);
    return 0;
}
int rpgmr_session_dynamic_loader_seal(void) {
    unsigned current = rpgmr_session_dynamic_loader_state();
    if (current != 1) return fail(current == 2 ? EALREADY : ENXIO);
    if (!pthread_equal(owner, pthread_self())) return fail(EPERM);
    atomic_store_explicit(&state, 2, memory_order_release);
    return 0;
}
int rpgmr_session_dynamic_loader_destroy(void) {
    unsigned current = rpgmr_session_dynamic_loader_state();
    if (current != 1 && current != 2) return fail(ENXIO);
    if (!pthread_equal(owner, pthread_self())) return fail(EPERM);
    int error = atomic_load_explicit(&tlsError, memory_order_relaxed);
    if (error) return fail(error);
    error = pthread_key_delete(errorKey);
    if (error) return fail(error);
    atomic_store_explicit(&state, 3, memory_order_release);
    memset(&host, 0, sizeof(host));
    return 0;
}
static int setError(int pending) {
    int error = pthread_setspecific(errorKey, pending ? (void *)(uintptr_t)1 : NULL);
    if (error) atomic_store_explicit(&tlsError, error, memory_order_relaxed);
    return error;
}

PRIVATE void *dlopen(const char *path, int mode) {
    unsigned current = rpgmr_session_dynamic_loader_state();
    if (current != 1 && current != 2) { errno = ENXIO; return NULL; }
    if (current == 1 && pthread_equal(owner, pthread_self()) && path &&
        !strcmp(path, "/usr/lib/libSystem.B.dylib") && mode == (RTLD_NOW | RTLD_LOCAL)) {
        if (setError(0)) { errno = EIO; return NULL; }
        return host.open(path, mode);
    }
    // Clear this leased thread's previous native dlerror, then publish a
    // private error consumed exactly once. No process-global error buffer.
    (void)host.error();
    if (setError(1)) { errno = EIO; return NULL; }
    errno = ENOTSUP;
    return NULL;
}
PRIVATE char *dlerror(void) {
    int saved = errno;
    unsigned current = rpgmr_session_dynamic_loader_state();
    if (current != 1 && current != 2) { errno = ENXIO; return unavailable; }
    char *result;
    if (pthread_getspecific(errorKey)) {
        if (setError(0)) { errno = EIO; return unavailable; }
        result = denied;
    } else result = host.error();
    errno = saved;
    return result;
}
