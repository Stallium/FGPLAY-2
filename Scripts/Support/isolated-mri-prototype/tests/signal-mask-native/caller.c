/* Separate translation unit: direct ordinary call, not a global interposer. */
#include <signal.h>
__attribute__((visibility("default")))
int fixture_mask_call(int how, const sigset_t *set, sigset_t *old) {
    return sigprocmask(how, set, old);
}
