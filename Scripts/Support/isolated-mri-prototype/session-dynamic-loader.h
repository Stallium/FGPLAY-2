#ifndef RPGMR_SESSION_DYNAMIC_LOADER_H
#define RPGMR_SESSION_DYNAMIC_LOADER_H
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif

typedef struct RPGMRDynamicLoaderHostV1 {
    uint32_t abi;
    size_t size;
    /* Permanent host's real libc entrypoints, never this image's wrappers. */
    void *(*open)(const char *, int);
    char *(*error)(void);
} RPGMRDynamicLoaderHostV1;

/* Before ENV/STDIO/signals/TIME setup. During bootstrap, only the owner may
 * open libSystem with RTLD_NOW|RTLD_LOCAL, for those components' native APIs.
 * Seal after setup, before any Ruby/extension execution: all subsequent
 * image-local dlopen calls then fail, including NULL and RTLD_NOLOAD.
 * Static built-in extensions and Ruby source require remain independent.
 * This boundary does not interpose calls made in other, host-owned images. */
__attribute__((visibility("default")))
int rpgmr_session_dynamic_loader_initialize(const RPGMRDynamicLoaderHostV1 *);
__attribute__((visibility("default")))
int rpgmr_session_dynamic_loader_seal(void);
/* Owner only, after all callers/threads have quiesced and native disposal has
 * finished. Retires a destructor-free TSD key; never uses Darwin TLV storage. */
__attribute__((visibility("default")))
int rpgmr_session_dynamic_loader_destroy(void);
/* 0 fresh, 1 bootstrap, 2 sealed, 3 retired. Diagnostic, not a join gate. */
__attribute__((visibility("default")))
unsigned rpgmr_session_dynamic_loader_state(void);

#ifdef __cplusplus
}
#endif
#endif
