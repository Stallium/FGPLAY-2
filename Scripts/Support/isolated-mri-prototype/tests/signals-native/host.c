#include "../../app/session-signal-broker.h"
#include <errno.h>
#include <fcntl.h>
#include <sched.h>
#include <setjmp.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/time.h>
#include <unistd.h>

_Static_assert(ATOMIC_INT_LOCK_FREE == 2, "Signal callback counters must be lock-free");
#define CHECK(x) do { if (!(x)) { fprintf(stdout, "FAIL line=%d expression=%s errno=%d\n", __LINE__, #x, errno); exit(1); } } while (0)
static const int signals[] = {SIGVTALRM, SIGBUS, SIGSEGV, SIGILL};
typedef struct { struct sigaction actions[4]; } Actions;
typedef struct { _Atomic unsigned hits[NSIG]; } Context;
static volatile sig_atomic_t foreignHits;
static void foreignHandler(int sig) { (void)sig; ++foreignHits; }
static void actions(Actions *out) {
    for (int i = 0; i < 4; ++i) CHECK(sigaction(signals[i], NULL, &out->actions[i]) == 0);
}
static void sameActions(const Actions *a, const Actions *b) {
    for (int i = 0; i < 4; ++i) {
        CHECK(a->actions[i].sa_handler == b->actions[i].sa_handler);
        CHECK(a->actions[i].sa_flags == b->actions[i].sa_flags);
        for (int sig = 1; sig < NSIG; ++sig) CHECK(sigismember(&a->actions[i].sa_mask, sig) == sigismember(&b->actions[i].sa_mask, sig));
    }
}
static unsigned nonDefault(const Actions *a) {
    unsigned n = 0; for (int i = 0; i < 4; ++i) n += a->actions[i].sa_handler != SIG_DFL; return n;
}
static int fdCount(void) {
    int n = 0; for (int fd = 0; fd < 4096; ++fd) if (fcntl(fd, F_GETFD) >= 0) ++n; return n;
}
static unsigned tlsAvailable(void) {
    pthread_key_t keys[2048]; unsigned count = 0;
    while (count < 2048 && pthread_key_create(&keys[count], NULL) == 0) ++count;
    for (unsigned i = 0; i < count; ++i) CHECK(pthread_key_delete(keys[i]) == 0);
    CHECK(count < 2048); return count;
}
static void contextInit(Context *c) {
    for (int i = 0; i < NSIG; ++i) atomic_init(&c->hits[i], 0);
    CHECK(atomic_is_lock_free(&c->hits[SIGVTALRM]));
}
static unsigned hits(Context *c, int sig) { return atomic_load_explicit(&c->hits[sig], memory_order_relaxed); }
static int dispatch(void *value, int sig, siginfo_t *info, void *ucontext) {
    (void)info; (void)ucontext;
    Context *c = value;
    atomic_fetch_add_explicit(&c->hits[sig], 1, memory_order_relaxed);
    return 1;
}
static void awaitHit(Context *c, int sig, unsigned expected) {
    while (hits(c, sig) < expected) sched_yield();
    CHECK(hits(c, sig) == expected);
}
static void install(void) {
    Actions before; actions(&before); CHECK(nonDefault(&before) == 0);
    CHECK(rpgmr_signal_broker_install() == 0); CHECK(rpgmr_signal_broker_validate() == 0);
}
static void preinstallCase(void) {
    Actions before, after; actions(&before);
    errno = 0; CHECK(rpgmr_signal_broker_validate() == -1 && errno == ENXIO);
    errno = 0; CHECK(rpgmr_signal_broker_begin() == 0 && errno == ENXIO);
    CHECK(rpgmr_signal_broker_lease_count(0) == 0);
    actions(&after); sameActions(&before, &after);
}
static void conflictCase(void) {
    Actions initial; actions(&initial);
    if (initial.actions[0].sa_handler == SIG_DFL) {
        struct sigaction custom; memset(&custom, 0, sizeof(custom));
        custom.sa_handler = foreignHandler; sigemptyset(&custom.sa_mask);
        CHECK(sigaction(SIGVTALRM, &custom, NULL) == 0);
    } /* A sanitizer's already-owned slot is never overwritten. */
    Actions before, after; actions(&before); CHECK(nonDefault(&before) > 0);
    int fds = fdCount(); unsigned tls = tlsAvailable();
    errno = 0; CHECK(rpgmr_signal_broker_install() == -1 && errno == EBUSY);
    actions(&after); sameActions(&before, &after);
    CHECK(fdCount() == fds && tlsAvailable() == tls);
}
static void timerCase(void) {
    Actions before, after; actions(&before); CHECK(nonDefault(&before) == 0);
    struct itimerval active = {{3600, 123456}, {3600, 123456}}, current;
    CHECK(setitimer(ITIMER_VIRTUAL, &active, NULL) == 0);
    errno = 0; CHECK(rpgmr_signal_broker_install() == -1 && errno == EBUSY);
    CHECK(getitimer(ITIMER_VIRTUAL, &current) == 0);
    CHECK(current.it_interval.tv_sec == active.it_interval.tv_sec && current.it_interval.tv_usec == active.it_interval.tv_usec && current.it_value.tv_sec > 3500);
    actions(&after); sameActions(&before, &after);
    struct itimerval stopped = {{0, 0}, {0, 0}}; CHECK(setitimer(ITIMER_VIRTUAL, &stopped, NULL) == 0);
}
static void stableCase(void) {
    unsigned beforeTLS = tlsAvailable(); int fds = fdCount(); install();
    unsigned afterTLS = tlsAvailable(); CHECK(afterTLS + 1 == beforeTLS);
    Actions installed, repeated; actions(&installed);
    CHECK(rpgmr_signal_broker_install() == 0); actions(&repeated); sameActions(&installed, &repeated);
    CHECK(tlsAvailable() == afterTLS && fdCount() == fds);
    printf("PERMANENT_RESOURCE tlsBefore=%u tlsAfterInstall=%u fds=%d\n", beforeTLS, afterTLS, fds);
}
static void selfCase(void) {
    install(); Context c; contextInit(&c); uint64_t token = rpgmr_signal_broker_begin(); CHECK(token != 0);
    errno = 0; CHECK(rpgmr_signal_broker_begin() == 0 && errno == EBUSY);
    errno = 0; CHECK(rpgmr_signal_broker_bind(0, dispatch, &c) == -1 && errno == EINVAL);
    errno = 0; CHECK(rpgmr_signal_broker_bind(token + 1, dispatch, &c) == -1 && errno == EINVAL);
    errno = 0; CHECK(rpgmr_signal_broker_bind(token, NULL, &c) == -1 && errno == EINVAL);
    CHECK(rpgmr_signal_broker_lease_count(token) == 0);
    CHECK(rpgmr_signal_broker_bind(token, dispatch, &c) == 0); CHECK(rpgmr_signal_broker_lease_count(token) == 1);
    errno = 0; CHECK(rpgmr_signal_broker_bind(token, dispatch, &c) == -1 && errno == EALREADY);
    errno = 0; CHECK(rpgmr_signal_broker_wake(token + 1, pthread_self()) == -1 && errno == EINVAL); CHECK(hits(&c, SIGVTALRM) == 0);
    CHECK(rpgmr_signal_broker_wake(token, pthread_self()) == 0); awaitHit(&c, SIGVTALRM, 1);
    CHECK(raise(SIGVTALRM) == 0); CHECK(hits(&c, SIGVTALRM) == 2);
    errno = 0; CHECK(rpgmr_signal_broker_finish(token) == -1 && errno == EBUSY);
    errno = 0; CHECK(rpgmr_signal_broker_unbind(token + 1) == -1 && errno == EINVAL);
    CHECK(rpgmr_signal_broker_unbind(token) == 0); CHECK(rpgmr_signal_broker_lease_count(token) == 0);
    CHECK(raise(SIGVTALRM) == 0); CHECK(hits(&c, SIGVTALRM) == 2); /* unbound consumed */
    CHECK(rpgmr_signal_broker_finish(token) == 0);
    errno = 0; CHECK(rpgmr_signal_broker_wake(token, pthread_self()) == -1 && errno == EINVAL);
}
typedef struct {
    uint64_t token; Context context; int ready, release, destructor;
    pthread_mutex_t mutex; pthread_cond_t condition;
} Worker;
static void *workerMain(void *value) {
    Worker *w = value; CHECK(rpgmr_signal_broker_bind(w->token, dispatch, &w->context) == 0);
    CHECK(pthread_mutex_lock(&w->mutex) == 0); w->ready = 1; CHECK(pthread_cond_broadcast(&w->condition) == 0);
    while (!w->release) CHECK(pthread_cond_wait(&w->condition, &w->mutex) == 0);
    CHECK(pthread_mutex_unlock(&w->mutex) == 0);
    if (!w->destructor) CHECK(rpgmr_signal_broker_unbind(w->token) == 0);
    return NULL;
}
static void workerCase(int destructor) {
    install(); Worker w; memset(&w, 0, sizeof(w)); contextInit(&w.context);
    CHECK(pthread_mutex_init(&w.mutex, NULL) == 0); CHECK(pthread_cond_init(&w.condition, NULL) == 0);
    w.destructor = destructor; w.token = rpgmr_signal_broker_begin(); CHECK(w.token != 0);
    pthread_t thread; CHECK(pthread_create(&thread, NULL, workerMain, &w) == 0);
    CHECK(pthread_mutex_lock(&w.mutex) == 0);
    while (!w.ready) CHECK(pthread_cond_wait(&w.condition, &w.mutex) == 0);
    CHECK(pthread_mutex_unlock(&w.mutex) == 0);
    CHECK(rpgmr_signal_broker_lease_count(w.token) == 1);
    errno = 0; CHECK(rpgmr_signal_broker_wake(w.token, pthread_self()) == -1 && errno == ESRCH);
    errno = 0; CHECK(rpgmr_signal_broker_wake(w.token + 1, thread) == -1 && errno == EINVAL);
    CHECK(rpgmr_signal_broker_wake(w.token, thread) == 0); awaitHit(&w.context, SIGVTALRM, 1);
    errno = 0; CHECK(rpgmr_signal_broker_unbind(w.token) == -1 && errno == EINVAL);
    errno = 0; CHECK(rpgmr_signal_broker_finish(w.token) == -1 && errno == EBUSY);
    CHECK(pthread_mutex_lock(&w.mutex) == 0); w.release = 1; CHECK(pthread_cond_broadcast(&w.condition) == 0); CHECK(pthread_mutex_unlock(&w.mutex) == 0);
    CHECK(pthread_join(thread, NULL) == 0); CHECK(rpgmr_signal_broker_lease_count(w.token) == 0);
    CHECK(rpgmr_signal_broker_finish(w.token) == 0);
    CHECK(pthread_cond_destroy(&w.condition) == 0); CHECK(pthread_mutex_destroy(&w.mutex) == 0);
}
static void cyclesCase(void) {
    install(); unsigned tls = tlsAvailable(); int fds = fdCount(); uint64_t previous = 0; Actions baseline, after; actions(&baseline);
    Context c; contextInit(&c);
    for (unsigned cycle = 0; cycle < 100; ++cycle) {
        uint64_t token = rpgmr_signal_broker_begin(); CHECK(token > previous); previous = token;
        CHECK(rpgmr_signal_broker_bind(token, dispatch, &c) == 0);
        CHECK(rpgmr_signal_broker_wake(token, pthread_self()) == 0); awaitHit(&c, SIGVTALRM, cycle + 1);
        CHECK(rpgmr_signal_broker_unbind(token) == 0); CHECK(rpgmr_signal_broker_finish(token) == 0);
        CHECK(rpgmr_signal_broker_lease_count(token) == 0);
    }
    actions(&after); sameActions(&baseline, &after); CHECK(fdCount() == fds && tlsAvailable() == tls);
    printf("CYCLES count=100 tlsBefore=%u tlsAfter=%u fdsBefore=%d fdsAfter=%d\n", tls, tlsAvailable(), fds, fdCount());
}
typedef struct { sigjmp_buf destination; volatile sig_atomic_t armed; Context counts; } JumpContext;
static int jumpingDispatch(void *value, int sig, siginfo_t *info, void *ucontext) {
    (void)info; (void)ucontext; JumpContext *c = value;
    atomic_fetch_add_explicit(&c->counts.hits[sig], 1, memory_order_relaxed);
    if (c->armed) siglongjmp(c->destination, 1);
    return 1;
}
static void longjmpCase(int throughWake) {
    install(); static JumpContext c; contextInit(&c.counts); c.armed = 1;
    uint64_t token = rpgmr_signal_broker_begin(); CHECK(token != 0);
    CHECK(rpgmr_signal_broker_bind(token, jumpingDispatch, &c) == 0);
    if (sigsetjmp(c.destination, 1) == 0) {
        if (throughWake) CHECK(rpgmr_signal_broker_wake(token, pthread_self()) == 0);
        else CHECK(raise(SIGVTALRM) == 0);
        CHECK(0); /* callback must jump */
    }
    c.armed = 0; CHECK(hits(&c.counts, SIGVTALRM) == 1);
    puts("LONGJUMP_RETURNED before-lease-count");
    CHECK(rpgmr_signal_broker_lease_count(token) == 1);
    errno = 0; CHECK(rpgmr_signal_broker_finish(token) == -1 && errno == EBUSY);
    CHECK(rpgmr_signal_broker_unbind(token) == 0); CHECK(rpgmr_signal_broker_finish(token) == 0);
    token = rpgmr_signal_broker_begin(); CHECK(token != 0);
    CHECK(rpgmr_signal_broker_bind(token, dispatch, &c.counts) == 0);
    CHECK(rpgmr_signal_broker_wake(token, pthread_self()) == 0); awaitHit(&c.counts, SIGVTALRM, 2);
    CHECK(rpgmr_signal_broker_unbind(token) == 0); CHECK(rpgmr_signal_broker_finish(token) == 0);
}
static void raisesCase(void) {
    install(); Context c; contextInit(&c); uint64_t token = rpgmr_signal_broker_begin(); CHECK(token != 0);
    CHECK(rpgmr_signal_broker_bind(token, dispatch, &c) == 0);
    for (int i = 1; i < 4; ++i) { CHECK(raise(signals[i]) == 0); CHECK(hits(&c, signals[i]) == 1); }
    CHECK(rpgmr_signal_broker_unbind(token) == 0); CHECK(rpgmr_signal_broker_finish(token) == 0);
}
static void changedCase(void) {
    install(); struct sigaction custom; memset(&custom, 0, sizeof(custom)); custom.sa_handler = foreignHandler; sigemptyset(&custom.sa_mask);
    CHECK(sigaction(SIGVTALRM, &custom, NULL) == 0); Actions before, after; actions(&before);
    errno = 0; CHECK(rpgmr_signal_broker_validate() == -1 && errno == EBUSY);
    errno = 0; CHECK(rpgmr_signal_broker_begin() == 0 && errno == EBUSY);
    errno = 0; CHECK(rpgmr_signal_broker_install() == -1 && errno == EBUSY);
    actions(&after); sameActions(&before, &after);
}
static void sanitizerCase(void) {
    Actions before, after; actions(&before); unsigned n = nonDefault(&before); unsigned tls = tlsAvailable(); int fds = fdCount();
    if (n) {
        errno = 0; CHECK(rpgmr_signal_broker_install() == -1 && errno == EBUSY);
        actions(&after); sameActions(&before, &after); CHECK(tlsAvailable() == tls && fdCount() == fds);
        printf("SANITIZER_POLICY nonDefault=%u rejected=1 preserved=1\n", n);
    } else {
        CHECK(rpgmr_signal_broker_install() == 0); CHECK(rpgmr_signal_broker_validate() == 0);
        printf("SANITIZER_POLICY nonDefault=0 rejected=0 compatible-install=1\n");
    }
}
int main(int argc, char **argv) {
    if (argc != 2) return 2; setbuf(stdout, NULL); const char *test = argv[1]; int before = fdCount();
    if (!strcmp(test, "preinstall")) preinstallCase();
    else if (!strcmp(test, "conflict")) conflictCase();
    else if (!strcmp(test, "active-timer")) timerCase();
    else if (!strcmp(test, "stable-install")) stableCase();
    else if (!strcmp(test, "self-routing")) selfCase();
    else if (!strcmp(test, "worker-routing")) workerCase(0);
    else if (!strcmp(test, "worker-destructor")) workerCase(1);
    else if (!strcmp(test, "cycles")) cyclesCase();
    else if (!strcmp(test, "longjmp-raise")) longjmpCase(0);
    else if (!strcmp(test, "longjmp-wake-self")) longjmpCase(1);
    else if (!strcmp(test, "explicit-fatal-raises")) raisesCase();
    else if (!strcmp(test, "ownership-changed")) changedCase();
    else if (!strcmp(test, "sanitizer-policy")) sanitizerCase();
    else return 2;
    CHECK(fdCount() == before); printf("SIGNAL_CASE %s PASS fdsBefore=%d fdsAfter=%d\n", test, before, fdCount()); return 0;
}
