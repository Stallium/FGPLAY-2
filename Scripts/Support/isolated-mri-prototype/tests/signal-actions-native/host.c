/* Real storage module in this TU; white-box checks only representation/lockfree. */
#include "../../session-signal-actions.c"
#include <fcntl.h>
#include <pthread.h>
#include <sched.h>
#include <setjmp.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
#define CHECK(x) do { if (!(x)) { printf("FAIL line=%d expression=%s errno=%d\n", __LINE__, #x, errno); exit(1); } } while (0)
static void handlerA(int sig) { (void)sig; }
static void handlerB(int sig) { (void)sig; }
static void handlerInfo(int sig, siginfo_t *info, void *ctx) { (void)sig; (void)info; (void)ctx; }
static struct sigaction variants[4];
static struct sigaction kernelBefore[NSIG];
static int fdCount(void) { int n = 0; for (int fd = 0; fd < 4096; ++fd) if (fcntl(fd, F_GETFD) >= 0) ++n; return n; }
static int equal(const struct sigaction *a, const struct sigaction *b) {
    return a->sa_handler == b->sa_handler && a->sa_mask == b->sa_mask && a->sa_flags == b->sa_flags;
}
static int allowed(const struct sigaction *a) { for (int i = 0; i < 4; ++i) if (equal(a, &variants[i])) return 1; return 0; }
static void seed(void) {
    memset(variants, 0, sizeof(variants));
    variants[0].sa_handler = SIG_DFL;
    variants[1].sa_handler = handlerA; variants[1].sa_flags = SA_RESTART; sigaddset(&variants[1].sa_mask, SIGUSR1);
    variants[2].sa_handler = handlerB; variants[2].sa_flags = SA_NODEFER; sigaddset(&variants[2].sa_mask, SIGALRM); sigaddset(&variants[2].sa_mask, SIGUSR2);
    variants[3].sa_sigaction = handlerInfo; variants[3].sa_flags = SA_SIGINFO | SA_ONSTACK; sigaddset(&variants[3].sa_mask, SIGHUP);
    /* Darwin rejects even a kernel query for the two uncatchable signals. */
    for (int sig = 1; sig < NSIG; ++sig) {
        if (sig == SIGKILL || sig == SIGSTOP) continue;
        CHECK(sigaction(sig, NULL, &kernelBefore[sig]) == 0);
    }
    rpgmr_session_signal_actions_reset();
    CHECK(sizeof(ActionBits) == 16 && _Alignof(_Atomic(ActionBits)) >= 16);
    CHECK(((uintptr_t)&actions[0] & 15) == 0 && atomic_is_lock_free(&actions[0]));
    printf("ACTION_REPRESENTATION bytes=%zu alignment=%zu runtimeLockFree=1\n", sizeof(ActionBits), _Alignof(_Atomic(ActionBits)));
}
static void kernelUnchanged(void) {
    for (int sig = 1; sig < NSIG; ++sig) {
        if (sig == SIGKILL || sig == SIGSTOP) continue;
        struct sigaction current; CHECK(sigaction(sig, NULL, &current) == 0);
        if (!equal(&current, &kernelBefore[sig])) {
            printf("KERNEL_DELTA signal=%d beforeHandler=%p afterHandler=%p beforeMask=%u afterMask=%u beforeFlags=%d afterFlags=%d\n", sig, (void *)kernelBefore[sig].sa_handler, (void *)current.sa_handler, kernelBefore[sig].sa_mask, current.sa_mask, kernelBefore[sig].sa_flags, current.sa_flags);
        }
        CHECK(equal(&current, &kernelBefore[sig]));
    }
}
static void defaultsCase(void) {
    for (int sig = 1; sig < NSIG; ++sig) {
        if (sig == SIGKILL || sig == SIGSTOP) continue;
        struct sigaction a; CHECK(rpgmr_session_signal_action(sig, NULL, &a) == 0); CHECK(equal(&a, &variants[0]));
        CHECK(rpgmr_session_signal_take(sig, &a) == 0); CHECK(equal(&a, &variants[0]));
        CHECK(rpgmr_session_signal_action(sig, NULL, NULL) == 0);
    }
}
static void validationCase(void) {
    int invalid[] = {-1, 0, NSIG, NSIG + 100, SIGKILL, SIGSTOP};
    for (unsigned i = 0; i < sizeof(invalid)/sizeof(*invalid); ++i) {
        struct sigaction old = variants[2]; errno = 0;
        CHECK(rpgmr_session_signal_action(invalid[i], &variants[1], &old) == -1 && errno == EINVAL); CHECK(equal(&old, &variants[2]));
        errno = 0; CHECK(rpgmr_session_signal_action(invalid[i], NULL, &old) == -1 && errno == EINVAL);
        errno = 0; CHECK(rpgmr_session_signal_take(invalid[i], &old) == -1 && errno == EINVAL);
    }
    struct sigaction old, bad = variants[1]; bad.sa_handler = SIG_ERR; errno = 0;
    CHECK(rpgmr_session_signal_action(SIGUSR2, &bad, &old) == -1 && errno == EINVAL);
    bad = variants[1]; bad.sa_flags = (int)0x40000000U; errno = 0;
    CHECK(rpgmr_session_signal_action(SIGUSR2, &bad, &old) == -1 && errno == EINVAL);
    errno = 0; CHECK(rpgmr_session_signal_take(SIGUSR2, NULL) == -1 && errno == EINVAL);
    errno = 0; CHECK(rpgmr_session_signal_action(SIGKILL, &variants[1], NULL) == -1 && errno == EINVAL);
    errno = 0; CHECK(rpgmr_session_signal_action(SIGSTOP, &variants[1], NULL) == -1 && errno == EINVAL);
    bad = variants[3]; bad.sa_flags = SA_ONSTACK | SA_RESTART | SA_RESETHAND | SA_NOCLDSTOP | SA_NODEFER | SA_NOCLDWAIT | SA_SIGINFO;
    CHECK(rpgmr_session_signal_action(SIGUSR2, &bad, NULL) == 0);
    CHECK(rpgmr_session_signal_action(SIGUSR2, NULL, &old) == 0 && equal(&bad, &old));
    bad = variants[0]; bad.sa_handler = SIG_IGN;
    CHECK(rpgmr_session_signal_action(SIGUSR2, &bad, NULL) == 0);
    CHECK(rpgmr_session_signal_action(SIGUSR2, NULL, &old) == 0 && equal(&bad, &old));
}
static void aliasCase(void) {
    struct sigaction old, query;
    CHECK(rpgmr_session_signal_action(SIGUSR2, &variants[1], &old) == 0 && equal(&old, &variants[0]));
    CHECK(rpgmr_session_signal_action(SIGUSR2, &variants[2], &old) == 0 && equal(&old, &variants[1]));
    struct sigaction alias = variants[3];
    CHECK(rpgmr_session_signal_action(SIGUSR2, &alias, &alias) == 0 && equal(&alias, &variants[2]));
    CHECK(rpgmr_session_signal_action(SIGUSR2, NULL, &query) == 0 && equal(&query, &variants[3]));
}
static void maskCase(void) {
    struct sigaction input = variants[1], original, expected, query; sigfillset(&input.sa_mask); original = input; expected = input;
    sigdelset(&expected.sa_mask, SIGKILL); sigdelset(&expected.sa_mask, SIGSTOP);
    CHECK(rpgmr_session_signal_action(SIGUSR2, &input, NULL) == 0 && equal(&input, &original));
    CHECK(rpgmr_session_signal_action(SIGUSR2, NULL, &query) == 0 && equal(&query, &expected));
}
typedef struct { pthread_mutex_t mutex; pthread_cond_t condition; unsigned arrived, needed; int go; } Gate;
static void gateInit(Gate *g, unsigned needed) { memset(g, 0, sizeof(*g)); g->needed = needed; CHECK(pthread_mutex_init(&g->mutex, NULL) == 0); CHECK(pthread_cond_init(&g->condition, NULL) == 0); }
static void gateWait(Gate *g) {
    CHECK(pthread_mutex_lock(&g->mutex) == 0); ++g->arrived; CHECK(pthread_cond_broadcast(&g->condition) == 0);
    while (!g->go) CHECK(pthread_cond_wait(&g->condition, &g->mutex) == 0);
    CHECK(pthread_mutex_unlock(&g->mutex) == 0);
}
static void gateRelease(Gate *g) {
    CHECK(pthread_mutex_lock(&g->mutex) == 0);
    while (g->arrived != g->needed) CHECK(pthread_cond_wait(&g->condition, &g->mutex) == 0);
    g->go = 1; CHECK(pthread_cond_broadcast(&g->condition) == 0); CHECK(pthread_mutex_unlock(&g->mutex) == 0);
}
static void gateDestroy(Gate *g) { CHECK(pthread_cond_destroy(&g->condition) == 0); CHECK(pthread_mutex_destroy(&g->mutex) == 0); }
typedef struct { Gate *gate; int writer, index; unsigned errors, operations; } Coherence;
static void *coherenceWorker(void *value) {
    Coherence *w = value; gateWait(w->gate);
    for (unsigned i = 0; i < 40000; ++i) {
        struct sigaction observed; int result;
        if (w->writer) result = rpgmr_session_signal_action(SIGUSR2, &variants[1 + (i + w->index) % 3], &observed);
        else if (i & 1) result = rpgmr_session_signal_take(SIGUSR2, &observed);
        else result = rpgmr_session_signal_action(SIGUSR2, NULL, &observed);
        if (result || !allowed(&observed)) ++w->errors;
        ++w->operations;
    }
    return NULL;
}
static void coherenceCase(void) {
    Gate gate; gateInit(&gate, 6); Coherence workers[6]; pthread_t threads[6];
    CHECK(rpgmr_session_signal_action(SIGUSR2, &variants[1], NULL) == 0);
    for (int i = 0; i < 6; ++i) { workers[i] = (Coherence){&gate, i < 3, i, 0, 0}; CHECK(pthread_create(&threads[i], NULL, coherenceWorker, &workers[i]) == 0); }
    gateRelease(&gate); unsigned total = 0;
    for (int i = 0; i < 6; ++i) { CHECK(pthread_join(threads[i], NULL) == 0); CHECK(workers[i].errors == 0); total += workers[i].operations; }
    gateDestroy(&gate); printf("COHERENCE writers=3 readers=3 completeTupleOperations=%u errors=0\n", total);
}
typedef struct { Gate *gate; struct sigaction once, reset; unsigned winners, errors; } Receiver;
static void *receiverWorker(void *value) {
    Receiver *r = value; gateWait(r->gate);
    for (int i = 0; i < 10; ++i) {
        struct sigaction a;
        if (rpgmr_session_signal_take(SIGUSR2, &a)) { ++r->errors; continue; }
        if (equal(&a, &r->once)) ++r->winners;
        else if (!equal(&a, &r->reset)) ++r->errors;
    }
    return NULL;
}
static void oneShotCase(void) {
    struct sigaction once = variants[3], expected; once.sa_flags |= SA_RESETHAND | SA_RESTART; expected = once;
    /* Darwin oracle: only handler/RESETHAND/SIGINFO reset; mask and RESTART remain. */
    expected.sa_handler = SIG_DFL; expected.sa_flags &= ~(SA_RESETHAND | SA_SIGINFO);
    CHECK(rpgmr_session_signal_action(SIGUSR2, &once, NULL) == 0);
    Gate gate; gateInit(&gate, 16); Receiver receivers[16]; pthread_t threads[16];
    for (int i = 0; i < 16; ++i) { receivers[i] = (Receiver){&gate, once, expected, 0, 0}; CHECK(pthread_create(&threads[i], NULL, receiverWorker, &receivers[i]) == 0); }
    gateRelease(&gate); unsigned winners = 0;
    for (int i = 0; i < 16; ++i) { CHECK(pthread_join(threads[i], NULL) == 0); CHECK(receivers[i].errors == 0); winners += receivers[i].winners; }
    gateDestroy(&gate); CHECK(winners == 1); struct sigaction current;
    CHECK(rpgmr_session_signal_action(SIGUSR2, NULL, &current) == 0 && equal(&current, &expected));
    printf("ONE_SHOT receivers=16 takes=160 winners=%u retainedMask=%u retainedFlags=%d\n", winners, current.sa_mask, current.sa_flags);
}
static _Atomic unsigned handlerHits, handlerErrors, senderDone;
static pthread_t interruptedThread;
static void syntheticHandler(int sig) {
    (void)sig; struct sigaction query, old;
    int bad = rpgmr_session_signal_action(SIGUSR2, NULL, &query) || !allowed(&query);
    bad |= rpgmr_session_signal_action(SIGUSR2, &variants[3], &old) || !allowed(&old);
    if (bad) atomic_fetch_add_explicit(&handlerErrors, 1, memory_order_relaxed);
    atomic_fetch_add_explicit(&handlerHits, 1, memory_order_release);
}
static void *sender(void *unused) {
    (void)unused;
    for (unsigned i = 0; i < 2000; ++i) {
        CHECK(pthread_kill(interruptedThread, SIGUSR1) == 0);
        while (atomic_load_explicit(&handlerHits, memory_order_acquire) <= i) sched_yield();
    }
    atomic_store_explicit(&senderDone, 1, memory_order_release); return NULL;
}
static void reentryCase(void) {
    struct sigaction action; memset(&action, 0, sizeof(action)); action.sa_handler = syntheticHandler; sigemptyset(&action.sa_mask);
    CHECK(kernelBefore[SIGUSR1].sa_handler == SIG_DFL); CHECK(sigaction(SIGUSR1, &action, NULL) == 0);
    CHECK(rpgmr_session_signal_action(SIGUSR2, &variants[1], NULL) == 0); interruptedThread = pthread_self(); pthread_t thread;
    CHECK(pthread_create(&thread, NULL, sender, NULL) == 0); unsigned exchanges = 0;
    while (!atomic_load_explicit(&senderDone, memory_order_acquire)) {
        struct sigaction old;
        CHECK(rpgmr_session_signal_action(SIGUSR2, &variants[1 + exchanges % 3], &old) == 0 && allowed(&old));
        CHECK(++exchanges < 4000000);
    }
    CHECK(pthread_join(thread, NULL) == 0); CHECK(sigaction(SIGUSR1, &kernelBefore[SIGUSR1], NULL) == 0);
    CHECK(atomic_load(&handlerHits) == 2000 && atomic_load(&handlerErrors) == 0 && exchanges > 0);
    printf("REENTRY explicitUSR1=2000 interruptedWriterExchanges=%u handlerErrors=0\n", exchanges);
}
static sigjmp_buf jumpDestination;
static volatile sig_atomic_t jumped;
static void jumpHandler(int sig) {
    (void)sig; struct sigaction taken;
    int bad = rpgmr_session_signal_take(SIGUSR2, &taken) || rpgmr_session_signal_action(SIGUSR2, &variants[2], NULL);
    jumped = bad ? -1 : 1; siglongjmp(jumpDestination, 1);
}
static void longjmpCase(void) {
    struct sigaction once = variants[1], action; once.sa_flags |= SA_RESETHAND;
    CHECK(rpgmr_session_signal_action(SIGUSR2, &once, NULL) == 0);
    memset(&action, 0, sizeof(action)); action.sa_handler = jumpHandler; sigemptyset(&action.sa_mask);
    CHECK(kernelBefore[SIGUSR1].sa_handler == SIG_DFL); CHECK(sigaction(SIGUSR1, &action, NULL) == 0);
    if (!sigsetjmp(jumpDestination, 1)) { CHECK(raise(SIGUSR1) == 0); CHECK(0); }
    CHECK(jumped == 1); CHECK(sigaction(SIGUSR1, &kernelBefore[SIGUSR1], NULL) == 0);
    struct sigaction query; CHECK(rpgmr_session_signal_action(SIGUSR2, NULL, &query) == 0 && equal(&query, &variants[2]));
    for (int i = 0; i < 1000; ++i) CHECK(rpgmr_session_signal_action(SIGUSR2, &variants[1 + i % 3], &query) == 0 && allowed(&query));
    puts("LONGJUMP subsequentExchanges=1000 tableUsable=1");
}
int main(int argc, char **argv) {
    if (argc != 2) return 2; setbuf(stdout, NULL); int before = fdCount(); seed(); const char *test = argv[1];
    if (!strcmp(test, "defaults")) defaultsCase();
    else if (!strcmp(test, "validation")) validationCase();
    else if (!strcmp(test, "oldaction-selfalias")) aliasCase();
    else if (!strcmp(test, "mask-normalization")) maskCase();
    else if (!strcmp(test, "coherence")) coherenceCase();
    else if (!strcmp(test, "one-shot")) oneShotCase();
    else if (!strcmp(test, "handler-reentry")) reentryCase();
    else if (!strcmp(test, "handler-longjmp")) longjmpCase();
    else return 2;
    kernelUnchanged(); CHECK(fdCount() == before); printf("ACTION_CASE %s PASS kernelUnchanged=1 fdsBefore=%d fdsAfter=%d\n", test, before, fdCount()); return 0;
}
