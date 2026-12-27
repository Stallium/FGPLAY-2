#include "session-signal-domain.h"
#include "app/session-signal-broker.h"
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#define CHECK(x) do { if (!(x)) { fprintf(stderr,"FAIL line=%d expression=%s errno=%d\n",__LINE__,#x,errno); exit(1); } } while (0)
typedef struct API {
    int (*initialize)(const RPGMRSignalHostV1 *), (*enter)(void), (*leave)(void), (*disarm)(void), (*finish)(void);
    unsigned (*pending)(void);
    int (*create)(pthread_t *,const pthread_attr_t *,void *(*)(void *),void *), (*join)(pthread_t,void **);
} API;
static API api;
static uint64_t token;
static pthread_key_t retirementKey, seamLeaseKey;
static int seam, failedBind, failedCreate;
static _Atomic unsigned seamLeases, clients, realCreates, destructorCompletions;
static pthread_t owner;
static sigset_t expectedMask;

typedef struct Block {
    pthread_mutex_t mutex;
    pthread_cond_t condition;
    int entered, release, done;
} Block;
static Block *nextBlock;
static void initBlock(Block *b,int released) {
    memset(b,0,sizeof(*b));b->release=released;
    CHECK(!pthread_mutex_init(&b->mutex,NULL));CHECK(!pthread_cond_init(&b->condition,NULL));
}
static void waitFlag(Block *b,int *flag) {
    struct timespec until;CHECK(!clock_gettime(CLOCK_REALTIME,&until));until.tv_sec+=3;
    CHECK(!pthread_mutex_lock(&b->mutex));
    while (!*flag) CHECK(!pthread_cond_timedwait(&b->condition,&b->mutex,&until));
    CHECK(!pthread_mutex_unlock(&b->mutex));
}
static void releaseBlock(Block *b) {
    CHECK(!pthread_mutex_lock(&b->mutex));b->release=1;
    CHECK(!pthread_cond_broadcast(&b->condition));CHECK(!pthread_mutex_unlock(&b->mutex));
}
static void destroyBlock(Block *b) { CHECK(!pthread_cond_destroy(&b->condition));CHECK(!pthread_mutex_destroy(&b->mutex)); }
static int hostCurrent(uint64_t t) { return seam ? (t==token && pthread_getspecific(seamLeaseKey)!=NULL) : rpgmr_signal_broker_current(t); }
static int hostUnbind(uint64_t t) {
    if (!seam) return rpgmr_signal_broker_unbind(t);
    if (!hostCurrent(t)) { errno=EINVAL;return -1; }
    CHECK(!pthread_setspecific(seamLeaseKey,NULL));atomic_fetch_sub(&seamLeases,1);return 0;
}
static unsigned hostLeases(uint64_t t) { return seam ? (t==token ? atomic_load(&seamLeases) : 0) : rpgmr_signal_broker_lease_count(t); }
static void seamRetire(void *value) { if (value) atomic_fetch_sub(&seamLeases,1); }
static int hostBind(uint64_t t,int (*dispatch)(void *,int,siginfo_t *,void *),void *context) {
    if (failedBind && !pthread_equal(owner,pthread_self())) { errno=EPERM;return -1; }
    if (!seam) return rpgmr_signal_broker_bind(t,dispatch,context);
    if (t!=token) { errno=EINVAL;return -1; }
    if (hostCurrent(t)) { errno=EALREADY;return -1; }
    CHECK(!pthread_setspecific(seamLeaseKey,(void *)1));atomic_fetch_add(&seamLeases,1);return 0;
}
static int hostWake(uint64_t t,pthread_t thread) {
    if (!seam) return rpgmr_signal_broker_wake(t,thread);
    (void)t;(void)thread;errno=ENOTSUP;return -1;
}
/* HOST code/key/context remain mapped regardless of the test image. Force a
 * lease-free TLS interval deterministically, independent of TSD key order. */
static void retireBlocked(void *value) {
    Block *b=value;if (!b) return;
    if (hostCurrent(token)) CHECK(!hostUnbind(token));
    CHECK(!pthread_mutex_lock(&b->mutex));b->entered=1;CHECK(!pthread_cond_broadcast(&b->condition));
    while (!b->release) CHECK(!pthread_cond_wait(&b->condition,&b->mutex));
    b->done=1;atomic_fetch_add(&destructorCompletions,1);CHECK(!pthread_cond_broadcast(&b->condition));CHECK(!pthread_mutex_unlock(&b->mutex));
}
typedef struct Start { void *(*body)(void *);void *argument;Block *block; } Start;
static void *hostStart(void *argument) {
    Start copy=*(Start *)argument;free(argument);
    CHECK(!pthread_setspecific(retirementKey,copy.block));return copy.body(copy.argument);
}
static int hostCreate(pthread_t *thread,const pthread_attr_t *attributes,void *(*body)(void *),void *argument) {
    if (failedCreate) { errno=EIO;return EAGAIN; }
    Start *start=malloc(sizeof(*start));CHECK(start);*start=(Start){body,argument,nextBlock};
    int error=pthread_create(thread,attributes,hostStart,start);
    if (error) free(start);else atomic_fetch_add(&realCreates,1);return error;
}
static int cancellationState(void) { int old;CHECK(!pthread_setcancelstate(PTHREAD_CANCEL_DISABLE,&old));CHECK(!pthread_setcancelstate(old,NULL));return old; }
static void callerContext(const char *stage) {
    sigset_t now;CHECK(!pthread_sigmask(SIG_SETMASK,NULL,&now));CHECK(now==expectedMask);
    CHECK(cancellationState()==PTHREAD_CANCEL_DISABLE);
    printf("CALLER_CONTEXT stage=%s maskClean=1 cancelState=DISABLE\n",stage);
}
static void *clientReturn(void *argument) { (void)argument;atomic_fetch_add(&clients,1);return (void *)0x1234; }
static int fdCount(void) { int n=0;for(int i=0;i<4096;i++)if(fcntl(i,F_GETFD)>=0)n++;return n; }
static void load(void *image) {
#define LOAD(field,symbol) do { api.field=dlsym(image,symbol);CHECK(api.field); } while (0)
    LOAD(initialize,"rpgmr_session_signals_initialize");LOAD(enter,"rpgmr_session_signals_enter");LOAD(leave,"rpgmr_session_signals_leave");LOAD(disarm,"rpgmr_session_signals_disarm");LOAD(finish,"rpgmr_session_signals_finish");LOAD(pending,"rpgmr_session_signals_pending_workers");LOAD(create,"fixture_image_create");LOAD(join,"fixture_image_join");
}
static pthread_t createReturn(Block *block) {
    pthread_t thread;nextBlock=block;errno=ENOENT;CHECK(!api.create(&thread,NULL,clientReturn,NULL));CHECK(errno==ENOENT);callerContext("after-create");CHECK(api.pending()==1);return thread;
}
static void joinReturn(pthread_t thread) {
    void *value=NULL;errno=ENOENT;CHECK(!api.join(thread,&value));CHECK(errno==ENOENT && value==(void *)0x1234);callerContext("after-join");CHECK(api.pending()==0);
}
static void returnedCase(int finishCheck) {
    Block block;initBlock(&block,1);pthread_t thread=createReturn(&block);waitFlag(&block,&block.done);
    CHECK(hostLeases(token)==1 && api.pending()==1);CHECK(api.disarm()==-1 && errno==EBUSY);
    callerContext("after-disarm-rejected");
    if (finishCheck) { CHECK(!api.leave());CHECK(!hostLeases(token));CHECK(api.finish()==-1 && errno==EBUSY);CHECK(!api.enter()); }
    printf("UNJOINED clientReturned=1 hostDestructorDone=1 childLease=0 pending=1 disarmEBUSY=1 finishActiveCheck=%d\n",finishCheck);
    joinReturn(thread);destroyBlock(&block);
}
typedef struct JoinJob { pthread_t target;Block progress;int result;void *value; } JoinJob;
static void *leasedJoiner(void *argument) {
    JoinJob *job=argument;CHECK(!api.enter());
    CHECK(!pthread_mutex_lock(&job->progress.mutex));job->progress.entered=1;CHECK(!pthread_cond_broadcast(&job->progress.condition));CHECK(!pthread_mutex_unlock(&job->progress.mutex));
    errno=ENOENT;job->result=api.join(job->target,&job->value);CHECK(errno==ENOENT);CHECK(!api.leave());
    CHECK(!pthread_mutex_lock(&job->progress.mutex));job->progress.done=1;CHECK(!pthread_cond_broadcast(&job->progress.condition));CHECK(!pthread_mutex_unlock(&job->progress.mutex));return NULL;
}
static void tlsCase(void) {
    Block block;initBlock(&block,0);pthread_t target=createReturn(&block);waitFlag(&block,&block.entered);
    CHECK(hostLeases(token)==1 && api.pending()==1);CHECK(api.disarm()==-1 && errno==EBUSY);
    JoinJob job={.target=target};initBlock(&job.progress,0);pthread_t joiner;CHECK(!pthread_create(&joiner,NULL,leasedJoiner,&job));waitFlag(&job.progress,&job.progress.entered);
    CHECK(!pthread_mutex_lock(&job.progress.mutex));CHECK(!job.progress.done);CHECK(api.pending()==1);CHECK(!pthread_mutex_unlock(&job.progress.mutex));
    printf("TLS_BLOCK entered=1 childLease=0 pending=1 returnedBeforeRelease=0\n");releaseBlock(&block);
    CHECK(!pthread_join(joiner,NULL));CHECK(job.result==0 && job.value==(void *)0x1234 && api.pending()==0);CHECK(block.done);
    destroyBlock(&job.progress);destroyBlock(&block);callerContext("after-joined-TLS");
}
static void *foreignWorker(void *argument) {
    Block *b=argument;CHECK(!pthread_mutex_lock(&b->mutex));b->entered=1;CHECK(!pthread_cond_broadcast(&b->condition));while(!b->release)CHECK(!pthread_cond_wait(&b->condition,&b->mutex));CHECK(!pthread_mutex_unlock(&b->mutex));return (void *)0x9876;
}
static void foreignCase(void) {
    Block block;initBlock(&block,0);pthread_t foreign;CHECK(!pthread_create(&foreign,NULL,foreignWorker,&block));waitFlag(&block,&block.entered);
    errno=ENOENT;CHECK(api.join(foreign,NULL)==ENOTSUP && errno==ENOENT);CHECK(!api.pending());callerContext("after-foreign-rejected");
    releaseBlock(&block);void *value=NULL;CHECK(!pthread_join(foreign,&value) && value==(void *)0x9876);destroyBlock(&block);
    printf("FOREIGN rejectedENOTSUP=1 hostJoinedOwnThread=1\n");
}
static void *selfWorker(void *argument) {
    Block *b=argument;CHECK(!pthread_mutex_lock(&b->mutex));while(!b->release)CHECK(!pthread_cond_wait(&b->condition,&b->mutex));CHECK(!pthread_mutex_unlock(&b->mutex));
    atomic_fetch_add(&clients,1);errno=ENOENT;CHECK(api.join(pthread_self(),NULL)==EDEADLK && errno==ENOENT);return (void *)0x1234;
}
static void contextCase(void) {
    Block block;initBlock(&block,0);nextBlock=&block;pthread_t thread;errno=ENOENT;CHECK(!api.create(&thread,NULL,selfWorker,&block) && errno==ENOENT);CHECK(api.pending()==1);releaseBlock(&block);waitFlag(&block,&block.entered);joinReturn(thread);CHECK(block.done);destroyBlock(&block);
    printf("SUCCESS sentinel=1 selfRegisteredEDEADLK=1 errnoPreserved=1\n");
}
/* Supervisor is never leased: it only releases HOST test synchronization.
 * The owner create call stays in the real module until native join completes. */
static void *releaseFailed(void *argument) {
    Block *block=argument;waitFlag(block,&block->entered);CHECK(api.pending()==1);CHECK(hostLeases(token)==1);CHECK(!atomic_load(&clients));
    printf("FAILED_BIND blockedTLS=1 pending=1 clientCalls=0\n");releaseBlock(block);return NULL;
}
static void failedCase(void) {
    Block block;initBlock(&block,0);nextBlock=&block;failedBind=1;pthread_t supervisor,thread;CHECK(!pthread_create(&supervisor,NULL,releaseFailed,&block));
    errno=ENOENT;CHECK(api.create(&thread,NULL,clientReturn,NULL)==EPERM && errno==ENOENT);CHECK(!pthread_join(supervisor,NULL));CHECK(block.done && !api.pending() && !atomic_load(&clients));CHECK(atomic_load(&realCreates)==1 && atomic_load(&destructorCompletions)==1);callerContext("after-failed-bind-joined");failedBind=0;
    failedCreate=1;errno=ENOENT;CHECK(api.create(&thread,NULL,clientReturn,NULL)==EAGAIN && errno==ENOENT);CHECK(!api.pending() && atomic_load(&realCreates)==1);failedCreate=0;destroyBlock(&block);
    printf("FAILED_BIND createEPERM=1 joinedTLSComplete=1 noClient=1 createEAGAINWithoutChild=1\n");
}
int main(int argc,char **argv) {
    CHECK(argc==4);setbuf(stdout,NULL);const char *name=argv[2];seam=!strcmp(argv[3],"fixture-tls");owner=pthread_self();int beforeFD=fdCount();
    if (seam) { token=1;CHECK(!pthread_key_create(&seamLeaseKey,seamRetire)); }
    else { CHECK(!rpgmr_signal_broker_install());token=rpgmr_signal_broker_begin();CHECK(token); }
    struct sigaction slots[NSIG];for(int s=1;s<NSIG;s++)if(s!=SIGKILL && s!=SIGSTOP)CHECK(!sigaction(s,NULL,&slots[s]));
    stack_t originalStack;CHECK(!sigaltstack(NULL,&originalStack));sigset_t originalMask;CHECK(!pthread_sigmask(SIG_SETMASK,NULL,&originalMask));expectedMask=originalMask;sigaddset(&expectedMask,SIGUSR2);CHECK(!pthread_sigmask(SIG_SETMASK,&expectedMask,NULL));
    int originalCancel;CHECK(!pthread_setcancelstate(PTHREAD_CANCEL_DISABLE,&originalCancel));CHECK(!pthread_key_create(&retirementKey,retireBlocked));
    void *image=dlopen(argv[1],RTLD_NOW|RTLD_LOCAL);CHECK(image);load(image);
    RPGMRSignalHostV1 host={1,sizeof(host),token,hostBind,hostUnbind,hostWake,hostCurrent,hostLeases,hostCreate};CHECK(!api.initialize(&host));CHECK(!api.enter());
    if (!strcmp(name,"returned-unjoined")) returnedCase(0);
    else if (!strcmp(name,"tls-destructor-blocked")) tlsCase();
    else if (!strcmp(name,"successful-join-context")) contextCase();
    else if (!strcmp(name,"foreign-join")) foreignCase();
    else if (!strcmp(name,"failed-bind-joined")) failedCase();
    else if (!strcmp(name,"returned-pending-finish")) returnedCase(1);
    else CHECK(0);
    CHECK(!api.pending());CHECK(hostLeases(token)==1);CHECK(!api.disarm());CHECK(!api.leave());CHECK(!hostLeases(token));CHECK(!api.finish());
    if (!seam) CHECK(!rpgmr_signal_broker_finish(token));
    CHECK(!dlclose(image));void *stale=dlopen(argv[1],RTLD_NOW|RTLD_NOLOAD);CHECK(!stale);
    CHECK(!pthread_key_delete(retirementKey));if(seam)CHECK(!pthread_key_delete(seamLeaseKey));
    for(int s=1;s<NSIG;s++)if(s!=SIGKILL && s!=SIGSTOP){struct sigaction now;CHECK(!sigaction(s,NULL,&now));CHECK(now.sa_handler==slots[s].sa_handler && now.sa_mask==slots[s].sa_mask && now.sa_flags==slots[s].sa_flags);}
    stack_t nowStack;CHECK(!sigaltstack(NULL,&nowStack));CHECK(nowStack.ss_sp==originalStack.ss_sp && nowStack.ss_size==originalStack.ss_size && nowStack.ss_flags==originalStack.ss_flags);callerContext("after-finish-unload");
    CHECK(fdCount()==beforeFD);CHECK(!pthread_sigmask(SIG_SETMASK,&originalMask,NULL));CHECK(!pthread_setcancelstate(originalCancel,NULL));
    printf("JOIN_CASE %s PASS seam=%s pending=0 leases=0 noLoad=1 kernelSlots=29 maskClean=1 altstackClean=1 fdClean=1\n",name,seam?"fixture-tls-no-signals":"real-broker");return 0;
}
