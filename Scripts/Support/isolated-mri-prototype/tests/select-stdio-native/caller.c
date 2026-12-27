/* Ordinary Darwin declarations in a separate translation
 * unit. No copied remapping logic and no runtime implementation. Link this
 * into the private test image, never into the permanent CLI host.
 * This caller delegates to the actual image-local implementation. */
#ifndef _DARWIN_C_SOURCE
#define _DARWIN_C_SOURCE 1
#endif
#include <stdio.h>
#include <sys/select.h>
#include <signal.h>
#include <time.h>
#include <unistd.h>

#define PUBLIC __attribute__((visibility("default")))

/* Explicit base spellings supplement the SDK-selected $DARWIN_EXTSN names.
 * These are test caller declarations, not definitions/interposition. */
extern int probe_base_select(int, fd_set *, fd_set *, fd_set *, struct timeval *)
    __asm__("_select");
extern int probe_base_pselect(int, fd_set *, fd_set *, fd_set *,
                              const struct timespec *, const sigset_t *)
    __asm__("_pselect");

PUBLIC int select_probe_base(int n, fd_set *r, fd_set *w, fd_set *e,
                             struct timeval *timeout) {
    return probe_base_select(n, r, w, e, timeout);
}
PUBLIC int select_probe_sdk(int n, fd_set *r, fd_set *w, fd_set *e,
                            struct timeval *timeout) {
    return select(n, r, w, e, timeout);
}
PUBLIC int pselect_probe_base(int n, fd_set *r, fd_set *w, fd_set *e,
                              const struct timespec *timeout,
                              const sigset_t *mask) {
    return probe_base_pselect(n, r, w, e, timeout, mask);
}
PUBLIC int pselect_probe_sdk(int n, fd_set *r, fd_set *w, fd_set *e,
                             const struct timespec *timeout,
                             const sigset_t *mask) {
    return pselect(n, r, w, e, timeout, mask);
}
PUBLIC int fileno_probe_locked(FILE *stream) { return fileno(stream); }
PUBLIC int fileno_probe_unlocked(FILE *stream) { return fileno_unlocked(stream); }
PUBLIC int close_probe(int fd) { return close(fd); }
