/* Pure MRI scheduler fixture. No SDL, app, game, device or user data. */
#define main unused_fixture_main
#include "../mri-fixture-host.c"
#undef main
#include <sys/time.h>

static volatile sig_atomic_t hostTicks;
static int failed, cycle;
static int (*actualCleanup)(int);
static void hostTimerHandler(int signal) { (void)signal; ++hostTicks; }

static int timerGate(const char *stage) {
    struct itimerval timer;
    struct sigaction action;
    int clean = !getitimer(ITIMER_VIRTUAL, &timer) &&
        !sigaction(SIGVTALRM, NULL, &action) &&
        timer.it_interval.tv_sec == 3600 && timer.it_interval.tv_usec == 123456 &&
        timer.it_value.tv_sec > 3500 && action.sa_handler == hostTimerHandler && hostTicks == 0;
    printf("SCHEDULER18_HOST_TIMER cycle=%d stage=%s clean=%d\n", cycle, stage, clean);
    if (!clean) failed = 1;
    return clean;
}
static int checkedCleanup(int status) {
    int result = actualCleanup(status);
    // Before the historical helper restores signal actions: restoring a global
    // action must never conceal this ownership test's actual result.
    timerGate("after-ruby-cleanup-before-host-restore");
    return result;
}
int main(int argc, char **argv) {
    if (argc != 3) return 2;
    setbuf(stdout, NULL); threadDumpEnabled = 0;
    char *fixture = source(argv[2], 0); if (!fixture) return 2;
    dlopen("/usr/lib/libz.1.dylib", RTLD_NOW | RTLD_GLOBAL);
    struct sigaction action; memset(&action, 0, sizeof action);
    action.sa_handler = hostTimerHandler; sigemptyset(&action.sa_mask);
    if (sigaction(SIGVTALRM, &action, NULL)) return 125;
    HostScope scope; if (!snapshot(&scope)) return 125;
    baselineResource = metrics("host-baseline", 0);
    for (cycle = 0; cycle < 2; ++cycle) {
        struct itimerval timer = {{3600,123456},{3600,123456}};
        if (sigaction(SIGVTALRM, &action, NULL) || setitimer(ITIMER_VIRTUAL, &timer, NULL)) return 125;
        if (!timerGate("before-vm")) return 125;
        void *handle = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL); if (!handle) return 125;
        int (*envInit)(const char *const *, size_t) = dlsym(handle, "rpgmr_session_environment_initialize");
        const char *entries[] = {"RPGMR_SCHEDULER_FIXTURE=1"};
        API api; volatile uintptr_t stack = 0;
        if (!envInit || envInit(entries, 1) || !bindAPI(handle, &api) || !initialize(&api, &stack)) return 125;
        timerGate("after-init");
        int state = 0; api.eval(fixture, &state);
        printf("SCHEDULER18_FIXTURE cycle=%d state=%d\n", cycle, state);
        if (state) failed = 1;
        timerGate("after-thread-fixture");
        actualCleanup = api.cleanup; api.cleanup = checkedCleanup;
        int status = cleanupSession(&api, &scope, state, 0);
        actualCleanup = NULL;
        if (status) failed = 1;
        if (fchdir(scope.cwd) || !restoreStdio(&scope)) return 126;
        int result = unload(handle, argv[1], 0, cycle); if (result) return result;
    }
    struct itimerval stopped = {{0,0},{0,0}}; setitimer(ITIMER_VIRTUAL, &stopped, NULL);
    for (int fd = 0; fd < 3; ++fd) close(scope.stdio[fd]); close(scope.cwd);
    for (size_t i = 0; i < scope.envCount; ++i) free(scope.environment[i]); free(scope.environment);
    free(fixture);
    printf("SCHEDULER18_RESULT %s\n", failed ? "FAIL" : "PASS");
    return failed ? 1 : 0;
}
