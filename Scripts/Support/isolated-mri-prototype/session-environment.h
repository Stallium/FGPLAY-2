#ifndef RPGMR_SESSION_ENVIRONMENT_H
#define RPGMR_SESSION_ENVIRONMENT_H
#include <stddef.h>
#ifdef __cplusplus
extern "C" {
#endif

// The permanent host supplies an immutable snapshot before ruby_sysinit/init.
// Returns 0, or -1 with errno. A second initialization is rejected. Bytes are
// copied, never installed into the host's libc environment. No Ruby API here.
int rpgmr_session_environment_initialize(const char *const *entries, size_t count);
// Only after all VM users have quiesced. Called before image/allocator disposal.
void rpgmr_session_environment_destroy(void);

// Native C semantics: values returned by get may be overwritten by the next get
// on that thread. Enumeration and mutation by MRI obey its interpreter lock.
char *rpgmr_session_environment_get(const char *name);
int rpgmr_session_environment_set(const char *name, const char *value, int overwrite);
int rpgmr_session_environment_unset(const char *name);
int rpgmr_session_environment_put(char *entry);

// Immutable reads for MRI code that can allocate/yield/reenter while traversing
// ENV. The Ruby GC owner holds a chain; release on normal exit or GC after an
// exception. Native storage is also reclaimed at final session disposal.
typedef struct RPGMREnvironmentRead RPGMREnvironmentRead;
RPGMREnvironmentRead *rpgmr_session_environment_read(RPGMREnvironmentRead *previous,
                                                   const char *name);
char **rpgmr_session_environment_read_entries(RPGMREnvironmentRead *read);
void rpgmr_session_environment_read_release(void *read);
// Lifecycle diagnostics, no Ruby API and no host/environment bytes exposed.
size_t rpgmr_session_environment_read_count(void);

#ifdef __cplusplus
}
#endif
#endif
