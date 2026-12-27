/* Image-local replacement for legacy sigprocmask. No global interposition.
 * The session owns its worker's mask, never the process/main thread's mask.
 * This does not replace calls hidden inside other dylibs (e.g. siglongjmp). */
#include <errno.h>
#include <pthread.h>
#include <signal.h>

__attribute__((visibility("hidden")))
int sigprocmask(int how, const sigset_t *set, sigset_t *previous) {
    int saved = errno;
    int error = pthread_sigmask(how, set, previous);
    errno = error ? error : saved;
    return error ? -1 : 0;
}
