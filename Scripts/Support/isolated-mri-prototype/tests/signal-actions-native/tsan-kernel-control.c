/* libc only: no private action module, table or atomics. Recoverable USR1. */
#include <signal.h>
#include <stdio.h>
#include <string.h>
static volatile sig_atomic_t hits;
static void handler(int sig) { (void)sig; ++hits; }
int main(void) {
    struct sigaction before, action, after;
    if (sigaction(SIGUSR1, NULL, &before)) return 2;
    memset(&action, 0, sizeof(action)); action.sa_handler = handler;
    if (sigaction(SIGUSR1, &action, NULL) || raise(SIGUSR1) || sigaction(SIGUSR1, &before, NULL) || sigaction(SIGUSR1, NULL, &after)) return 2;
    int same = before.sa_handler == after.sa_handler && before.sa_mask == after.sa_mask && before.sa_flags == after.sa_flags;
    printf("LIBC_CONTROL hits=%d same=%d beforeMask=%u afterMask=%u beforeFlags=%d afterFlags=%d\n", (int)hits, same, before.sa_mask, after.sa_mask, before.sa_flags, after.sa_flags);
    return same && hits == 1 ? 0 : 1;
}
