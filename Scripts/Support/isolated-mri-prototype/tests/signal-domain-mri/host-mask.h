/* Each observer queries ITS OWN mask; never infer it from another thread. */
#include <stdatomic.h>
#include "session-signal-broker.h"
static void captureKernelSlots(void);
static int kernelSlotsGate(const char *stage);
static atomic_int hostStop, hostReady, peerReady, mainDiffs, peerDiffs;
static atomic_int maskRequest,mainAck,peerAck, workerDone;
static atomic_int mainChecks,peerChecks;
static sigset_t mainBaseline,peerBaseline;
static int workerResult;
static int compareMask(const sigset_t *expected) {
    sigset_t actual;int diff=0;REQUIRE(!pthread_sigmask(SIG_SETMASK,NULL,&actual));
    for(int sig=1;sig<NSIG;++sig)if(sigismember(expected,sig)!=sigismember(&actual,sig))++diff;
    return diff;
}
static void mainObserve(void) {
    atomic_fetch_add(&mainChecks,1);int differences=compareMask(&mainBaseline);
    if(differences)atomic_fetch_add(&mainDiffs,differences);
    atomic_store(&mainAck,atomic_load(&maskRequest));
}
static void *peerObserve(void *unused) {
    (void)unused;sigset_t delta;sigemptyset(&delta);sigaddset(&delta,SIGUSR1);
    REQUIRE(!pthread_sigmask(SIG_BLOCK,&delta,NULL));sigemptyset(&delta);sigaddset(&delta,SIGUSR2);
    REQUIRE(!pthread_sigmask(SIG_UNBLOCK,&delta,NULL));REQUIRE(!pthread_sigmask(SIG_SETMASK,NULL,&peerBaseline));
    atomic_store(&peerReady,1);
    while(!atomic_load(&hostStop)) {
        atomic_fetch_add(&peerChecks,1);int differences=compareMask(&peerBaseline);
        if(differences)atomic_fetch_add(&peerDiffs,differences);
        atomic_store(&peerAck,atomic_load(&maskRequest));usleep(100);
    }
    int difference=compareMask(&peerBaseline);if(difference)atomic_fetch_add(&peerDiffs,difference);
    return NULL;
}
static int maskCheckpoint(const char *stage) {
    int request=atomic_fetch_add(&maskRequest,1)+1;
    double limit=0;struct timespec t;clock_gettime(CLOCK_MONOTONIC,&t);limit=t.tv_sec+t.tv_nsec/1e9+3;
    while(atomic_load(&mainAck)<request || atomic_load(&peerAck)<request) {
        clock_gettime(CLOCK_MONOTONIC,&t);if(t.tv_sec+t.tv_nsec/1e9>limit)return 0;usleep(100);
    }
    int main=atomic_load(&mainDiffs),peer=atomic_load(&peerDiffs);
    report_printf("HOST_MASK_GATE stage=%s mainClean=%d peerClean=%d mainDiffs=%d peerDiffs=%d mainChecks=%d peerChecks=%d restoredMain=0 restoredPeer=0\n",stage,!main,!peer,main,peer,atomic_load(&mainChecks),atomic_load(&peerChecks));
    /* Retain evidence, but allow this disposable negative to finish safely.
     * No observer mask is restored; the final acceptance gate remains strict. */
    return kernelSlotsGate(stage);
}
static int runMRI(int argc,char **argv);
typedef struct WorkerArgs {int argc;char **argv;} WorkerArgs;
static void *nativeMRIWorker(void *context) {
    WorkerArgs *args=context;sigset_t delta;sigemptyset(&delta);sigaddset(&delta,SIGUSR1);
    REQUIRE(!pthread_sigmask(SIG_BLOCK,&delta,NULL));sigemptyset(&delta);sigaddset(&delta,SIGUSR2);
    REQUIRE(!pthread_sigmask(SIG_UNBLOCK,&delta,NULL));
    while(!atomic_load(&hostReady)||!atomic_load(&peerReady))usleep(100);
    workerResult=runMRI(args->argc,args->argv);atomic_store(&workerDone,1);return NULL;
}
int main(int argc,char **argv) {
    reporter=dup(1);REQUIRE(reporter>=3);
    REQUIRE(!rpgmr_signal_broker_install());captureKernelSlots();
    /* MAIN and peer start with deliberately opposite USR1/USR2 ownership. */
    sigset_t delta;sigemptyset(&delta);sigaddset(&delta,SIGUSR1);
    REQUIRE(!pthread_sigmask(SIG_UNBLOCK,&delta,NULL));sigemptyset(&delta);sigaddset(&delta,SIGUSR2);
    REQUIRE(!pthread_sigmask(SIG_BLOCK,&delta,NULL));REQUIRE(!pthread_sigmask(SIG_SETMASK,NULL,&mainBaseline));
    pthread_t peer,worker;WorkerArgs args={argc,argv};
    REQUIRE(!pthread_create(&peer,NULL,peerObserve,NULL));
    while(!atomic_load(&peerReady))usleep(100);
    REQUIRE(!pthread_create(&worker,NULL,nativeMRIWorker,&args));atomic_store(&hostReady,1);
    while(!atomic_load(&workerDone)) {mainObserve();usleep(100);}
    REQUIRE(!pthread_join(worker,NULL));mainObserve();atomic_store(&hostStop,1);REQUIRE(!pthread_join(peer,NULL));
    int clean=!atomic_load(&mainDiffs)&&!atomic_load(&peerDiffs)&&kernelSlotsGate("host-final");
    report_printf("HOST_MASK_RESULT %s mainDiffs=%d peerDiffs=%d workerResult=%d restoredMain=0 restoredPeer=0\n",clean?"PASS":"FAIL",atomic_load(&mainDiffs),atomic_load(&peerDiffs),workerResult);
    /* _exit avoids flushing deliberately pending host FILE buffers. */
    _exit(workerResult?workerResult:(clean?0:9));
}
