#include "common.h"
#include "session-signal-domain.h"
#include "app/session-signal-broker.h"
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/time.h>
#include <unistd.h>
#define CHECK(x) do { if (!(x)) { printf("FAIL line=%d expression=%s errno=%d\n",__LINE__,#x,errno); exit(1); } } while(0)
typedef struct Api {
    int (*initialize)(const RPGMRSignalHostV1 *), (*enter)(void), (*leave)(void), (*disarm)(void), (*finish)(void);
    int (*probe_action)(int,const struct sigaction *,struct sigaction *);
    int (*probe_config)(int),(*probe_create)(pthread_t *,const pthread_attr_t *,void *(*)(void *),void *);
    int (*probe_pthread_kill)(pthread_t,int),(*probe_detach)(pthread_t),(*probe_cancel)(pthread_t);
    int (*probe_kill)(pid_t,int),(*probe_raise)(int),(*probe_jump_self)(void),(*probe_jump_create)(pthread_t *,FixtureWorker *);
    void *(*probe_worker)(void *);
    int (*probe_signal_config)(int,int);
    unsigned (*probe_hits)(void);
    ssize_t (*probe_write)(int);
} Api;
static Api api;
static uint64_t token;
static pthread_t primary;
static int failCreate, failChildBind, queueParentSignal;
static int disarmed;
static _Atomic int clientCreates;
static int bindCallback(uint64_t t,int (*callback)(void *,int,siginfo_t *,void *),void *ctx) {
    if (failChildBind && !pthread_equal(primary,pthread_self())) { errno=EPERM;return -1; }
    return rpgmr_signal_broker_bind(t,callback,ctx);
}
static int createCallback(pthread_t *t,const pthread_attr_t *attr,void *(*start)(void *),void *ctx) {
    if (failCreate) { errno=EIO;return EAGAIN; }
    int error=pthread_create(t,attr,start,ctx);
    if (!error) atomic_fetch_add(&clientCreates,1);
    if (!error && queueParentSignal) CHECK(pthread_kill(primary,SIGVTALRM)==0);
    return error;
}
static int countFD(void) { int n=0;for(int fd=0;fd<4096;fd++) if(fcntl(fd,F_GETFD)>=0)n++;return n; }
static void load(void *image) {
#define SYM(field,name) do { api.field=dlsym(image,name);CHECK(api.field); } while(0)
    SYM(initialize,"rpgmr_session_signals_initialize");SYM(enter,"rpgmr_session_signals_enter");SYM(leave,"rpgmr_session_signals_leave");SYM(disarm,"rpgmr_session_signals_disarm");SYM(finish,"rpgmr_session_signals_finish");
#define PROBE(name) SYM(name,#name)
    PROBE(probe_action);PROBE(probe_config);PROBE(probe_create);PROBE(probe_pthread_kill);PROBE(probe_detach);PROBE(probe_cancel);PROBE(probe_kill);PROBE(probe_raise);PROBE(probe_worker);PROBE(probe_jump_self);PROBE(probe_jump_create);
    PROBE(probe_signal_config);PROBE(probe_hits);PROBE(probe_write);
}
static void workerInit(FixtureWorker *w,int fast,sigset_t expected) {
    memset(w,0,sizeof(*w));w->fast=fast;w->expectedMask=expected;
    CHECK(pthread_mutex_init(&w->mutex,NULL)==0);CHECK(pthread_cond_init(&w->condition,NULL)==0);
}
static void waitStarted(FixtureWorker *w) { CHECK(pthread_mutex_lock(&w->mutex)==0);while(!w->started)CHECK(pthread_cond_wait(&w->condition,&w->mutex)==0);CHECK(pthread_mutex_unlock(&w->mutex)==0); }
static void releaseWorker(FixtureWorker *w) { CHECK(pthread_mutex_lock(&w->mutex)==0);w->release=1;CHECK(pthread_cond_broadcast(&w->condition)==0);CHECK(pthread_mutex_unlock(&w->mutex)==0); }
static void joinWorker(FixtureWorker *w,pthread_t t) {
    void *result;CHECK(pthread_join(t,&result)==0 && result==(void *)0x1234);CHECK(atomic_load(&w->owned)==1);CHECK(w->beforeMask==w->expectedMask && w->afterMask==w->expectedMask);
    CHECK(pthread_cond_destroy(&w->condition)==0);CHECK(pthread_mutex_destroy(&w->mutex)==0);
}
static RPGMRSignalHostV1 hostTable(void) {
    RPGMRSignalHostV1 h={1,sizeof(h),token,bindCallback,rpgmr_signal_broker_unbind,rpgmr_signal_broker_wake,rpgmr_signal_broker_current,rpgmr_signal_broker_lease_count,createCallback};return h;
}
static void setupCase(RPGMRSignalHostV1 h) {
    CHECK(api.initialize(NULL)==-1 && errno==EINVAL);
    RPGMRSignalHostV1 bad=h;bad.abi=2;CHECK(api.initialize(&bad)==-1 && errno==EINVAL);
    bad=h;bad.size--;CHECK(api.initialize(&bad)==-1 && errno==EINVAL);
    bad=h;bad.token=0;CHECK(api.initialize(&bad)==-1 && errno==EINVAL);
    bad=h;bad.create=NULL;CHECK(api.initialize(&bad)==-1 && errno==EINVAL);
    CHECK(api.initialize(&h)==0);CHECK(api.initialize(&h)==-1 && errno==EALREADY);
    CHECK(api.disarm()==-1 && errno==EPERM);CHECK(api.finish()==-1 && errno==EBUSY);
    struct sigaction query;CHECK(api.probe_action(SIGVTALRM,NULL,&query)==-1 && errno==EPERM);
    pthread_t thread;errno=ENOENT;CHECK(api.probe_create(&thread,NULL,api.probe_worker,NULL)==EPERM && errno==ENOENT);
    errno=ENOENT;CHECK(api.probe_pthread_kill(pthread_self(),SIGVTALRM)==EPERM && errno==ENOENT);
    CHECK(api.probe_kill(getpid(),0)==-1 && errno==EPERM);
    CHECK(api.probe_raise(SIGVTALRM)==-1 && errno==ENOTSUP);
    CHECK(api.probe_detach(pthread_self())==ENOTSUP);CHECK(api.probe_cancel(pthread_self())==ENOTSUP);
}
static void errorsOwned(void) {
    pthread_t t;errno=ENOENT;CHECK(api.probe_create(NULL,NULL,api.probe_worker,NULL)==EINVAL && errno==ENOENT);
    pthread_attr_t attr;CHECK(pthread_attr_init(&attr)==0);CHECK(pthread_attr_setdetachstate(&attr,PTHREAD_CREATE_DETACHED)==0);
    errno=ENOENT;CHECK(api.probe_create(&t,&attr,api.probe_worker,NULL)==ENOTSUP && errno==ENOENT);CHECK(pthread_attr_destroy(&attr)==0);
    errno=ENOENT;CHECK(api.probe_pthread_kill(pthread_self(),SIGUSR1)==ENOTSUP && errno==ENOENT);
    CHECK(api.probe_kill(getpid(),0)==0);CHECK(api.probe_kill(getpid(),SIGVTALRM)==-1 && errno==ENOTSUP);
    struct sigaction action={0};action.sa_flags=SA_RESTART;action.sa_handler=SIG_IGN;CHECK(api.probe_action(SIGVTALRM,&action,NULL)==-1 && errno==ENOTSUP);
}
static void *hostWorker(void *value) { FixtureWorker *w=value;pthread_mutex_lock(&w->mutex);w->started=1;pthread_cond_broadcast(&w->condition);while(!w->release)pthread_cond_wait(&w->condition,&w->mutex);pthread_mutex_unlock(&w->mutex);return NULL; }
static void liveCase(sigset_t mask) {
    CHECK(api.enter()==0);CHECK(rpgmr_signal_broker_current(token)==1);CHECK(api.enter()==-1 && errno==EALREADY);errorsOwned();
    int fds[2];CHECK(pipe(fds)==0);CHECK(api.probe_config(fds[1])==0);FixtureWorker child,foreign;workerInit(&child,0,mask);workerInit(&foreign,0,mask);pthread_t childThread,foreignThread;
    errno=ENOENT;CHECK(api.probe_create(&childThread,NULL,api.probe_worker,&child)==0 && errno==ENOENT);
    /* The live child cannot retire before release: observe publication right
       after create returns, BEFORE waiting for its client routine to start. */
    CHECK(rpgmr_signal_broker_lease_count(token)==2);
    waitStarted(&child);CHECK(rpgmr_signal_broker_lease_count(token)==2 && atomic_load(&child.owned)==1);
    CHECK(pthread_create(&foreignThread,NULL,hostWorker,&foreign)==0);waitStarted(&foreign);CHECK(rpgmr_signal_broker_lease_count(token)==2);
    errno=ENOENT;CHECK(api.probe_pthread_kill(foreignThread,SIGVTALRM)==ESRCH && errno==ENOENT);
    CHECK(api.probe_pthread_kill(childThread,SIGVTALRM)==0);char b;CHECK(read(fds[0],&b,1)==1 && b=='v');
    sigset_t actual;CHECK(pthread_sigmask(SIG_SETMASK,NULL,&actual)==0 && actual==mask);
    CHECK(api.finish()==-1 && errno==EBUSY);CHECK(api.leave()==0);CHECK(rpgmr_signal_broker_current(token)==0);CHECK(api.finish()==-1 && errno==EBUSY);
    releaseWorker(&child);joinWorker(&child,childThread);releaseWorker(&foreign);CHECK(pthread_join(foreignThread,NULL)==0);CHECK(pthread_cond_destroy(&foreign.condition)==0);CHECK(pthread_mutex_destroy(&foreign.mutex)==0);
    CHECK(rpgmr_signal_broker_lease_count(token)==0);CHECK(close(fds[0])==0 && close(fds[1])==0);printf("LIVE boundBeforeCreateReturn=1 maskPreserved=1 foreignWakeRejected=1 joinedTSDRetired=1\n");
}
static void fastCase(sigset_t mask) {
    CHECK(api.enter()==0);CHECK(api.probe_config(-1)==0);
    for(int i=0;i<8;i++){FixtureWorker w;workerInit(&w,1,mask);pthread_t t;CHECK(api.probe_create(&t,NULL,api.probe_worker,&w)==0);joinWorker(&w,t);CHECK(rpgmr_signal_broker_lease_count(token)==1);}
    CHECK(api.leave()==0);printf("FAST workers=8 joined=8 retired=8\n");
}
static void failureCase(sigset_t mask) {
    CHECK(api.enter()==0);FixtureWorker w;workerInit(&w,0,mask);pthread_t t;failCreate=1;errno=ENOENT;CHECK(api.probe_create(&t,NULL,api.probe_worker,&w)==EAGAIN && errno==ENOENT);failCreate=0;
    CHECK(rpgmr_signal_broker_lease_count(token)==1 && !w.started);failChildBind=1;errno=ENOENT;CHECK(api.probe_create(&t,NULL,api.probe_worker,&w)==EPERM && errno==ENOENT);failChildBind=0;
    CHECK(rpgmr_signal_broker_lease_count(token)==1 && !w.started);CHECK(pthread_cond_destroy(&w.condition)==0);CHECK(pthread_mutex_destroy(&w.mutex)==0);CHECK(api.leave()==0);printf("FAILURE_SEAMS createEAGAIN=1 bindEPERM=1 noClientInvoked=1 failedChildJoined=1\n");
}
static void jumpCase(sigset_t mask,int create) {
    CHECK(api.enter()==0);CHECK(api.probe_config(-1)==0);
    if(!create){CHECK(api.probe_jump_self()==1);printf("JUMP selfOutsideHandshake=1\n");}
    else {
        FixtureWorker w;workerInit(&w,0,mask);pthread_t t;queueParentSignal=1;CHECK(api.probe_jump_create(&t,&w)==1);queueParentSignal=0;int old;CHECK(pthread_setcancelstate(PTHREAD_CANCEL_DISABLE,&old)==0);CHECK(old==PTHREAD_CANCEL_ENABLE);CHECK(pthread_setcancelstate(old,NULL)==0);
        waitStarted(&w);CHECK(rpgmr_signal_broker_lease_count(token)==2);releaseWorker(&w);joinWorker(&w,t);printf("JUMP afterCreateUnmask=1 cancelStateRestored=1 childHandleJoined=1\n");
    }
    sigset_t actual;CHECK(pthread_sigmask(SIG_SETMASK,NULL,&actual)==0 && actual==mask);CHECK(rpgmr_signal_broker_lease_count(token)==1);CHECK(api.leave()==0);
}
static void pipeOwnerCase(void) {
    CHECK(api.enter()==0);sigset_t delivered;CHECK(pthread_sigmask(SIG_SETMASK,NULL,&delivered)==0 && sigismember(&delivered,SIGPIPE)==0);int fds[2];CHECK(pipe(fds)==0);CHECK(close(fds[0])==0);
    struct sigaction action={0};action.sa_handler=SIG_IGN;CHECK(api.probe_action(SIGPIPE,&action,NULL)==0);
    unsigned hits=api.probe_hits();errno=0;CHECK(api.probe_write(fds[1])==-1 && errno==EPIPE);CHECK(api.probe_hits()==hits);CHECK(close(fds[1])==0);CHECK(api.leave()==0);
    printf("PIPE ownerClosedPipe=1 privateIGN=1 writeEPIPE=1 callbacks=0\n");
}
static void customAndDisarmCase(sigset_t mask) {
    CHECK(api.enter()==0);int fds[2];CHECK(pipe(fds)==0);CHECK(api.probe_config(fds[1])==0);CHECK(api.probe_signal_config(SIGFPE,fds[1])==0);CHECK(api.probe_signal_config(SIGSYS,fds[1])==0);CHECK(api.probe_signal_config(SIGPIPE,fds[1])==0);
    FixtureWorker w;workerInit(&w,0,mask);pthread_t t;CHECK(api.probe_create(&t,NULL,api.probe_worker,&w)==0);CHECK(rpgmr_signal_broker_lease_count(token)==2);waitStarted(&w);
    CHECK(api.disarm()==-1 && errno==EBUSY);
    CHECK(pthread_kill(t,SIGFPE)==0);char byte;CHECK(read(fds[0],&byte,1)==1 && byte==SIGFPE);CHECK(pthread_kill(t,SIGSYS)==0);CHECK(read(fds[0],&byte,1)==1 && byte==SIGSYS);CHECK(api.probe_hits()==2);
    releaseWorker(&w);joinWorker(&w,t);CHECK(rpgmr_signal_broker_lease_count(token)==1);CHECK(api.disarm()==0);disarmed=1;
    CHECK(api.finish()==-1 && errno==EBUSY);sigset_t delivered;CHECK(pthread_sigmask(SIG_SETMASK,NULL,&delivered)==0);CHECK(sigismember(&delivered,SIGVTALRM)==0 && sigismember(&delivered,SIGPIPE)==0 && sigismember(&delivered,SIGSYS)==0);
    unsigned before=api.probe_hits();CHECK(pthread_kill(pthread_self(),SIGVTALRM)==0);CHECK(pthread_kill(pthread_self(),SIGPIPE)==0);CHECK(pthread_kill(pthread_self(),SIGSYS)==0);CHECK(api.probe_hits()==before);
    CHECK(api.probe_action(SIGSYS,NULL,NULL)==-1 && errno==ENXIO);CHECK(api.enter()==-1 && errno==ENXIO);CHECK(api.disarm()==-1 && errno==ENXIO);CHECK(api.leave()==0);CHECK(close(fds[0])==0 && close(fds[1])==0);
    printf("CUSTOM FPE=1 SYS=1 liveDisarmEBUSY=1 joinedBeforeDisarm=1 postDisarmVTALRM_PIPE_SYS_callbacks=0\n");
}
static void hostClosedPipe(void) { int fds[2];CHECK(pipe(fds)==0);CHECK(close(fds[0])==0);errno=0;CHECK(write(fds[1],"x",1)==-1 && errno==EPIPE);CHECK(close(fds[1])==0); }
static void previousPipeHandler(int sig) { (void)sig; }
int main(int argc,char **argv) {
    setbuf(stdout,NULL);CHECK(argc==3);const char *path=argv[1],*name=argv[2];int fdBefore=countFD();primary=pthread_self();
    if(!strcmp(name,"prior-ignored-host") || !strcmp(name,"custom-prior-reject")){struct sigaction previous={0};previous.sa_handler=!strcmp(name,"prior-ignored-host")?SIG_IGN:previousPipeHandler;CHECK(sigaction(SIGPIPE,&previous,NULL)==0);}
    struct sigaction before[NSIG];for(int s=1;s<NSIG;s++){if(s==SIGKILL||s==SIGSTOP)continue;CHECK(sigaction(s,NULL,&before[s])==0);}
    int installed=rpgmr_signal_broker_install();
    if(!strcmp(name,"sanitizer-startup") || !strcmp(name,"custom-prior-reject")){
        CHECK(installed==-1 && errno==EBUSY);
        for(int s=1;s<NSIG;s++){if(s==SIGKILL||s==SIGSTOP)continue;struct sigaction after;CHECK(sigaction(s,NULL,&after)==0);CHECK(after.sa_handler==before[s].sa_handler && after.sa_mask==before[s].sa_mask && after.sa_flags==before[s].sa_flags);}
        CHECK(countFD()==fdBefore);printf("DOMAIN_CASE %s PASS refusedForeignHandlers=1\n",name);return 0;
    }
    CHECK(installed==0);struct sigaction reserved[7];int signals[]={SIGVTALRM,SIGBUS,SIGSEGV,SIGILL,SIGFPE,SIGPIPE,SIGSYS};for(int i=0;i<7;i++)CHECK(sigaction(signals[i],NULL,&reserved[i])==0);
    if(!strcmp(name,"prior-ignored-host"))hostClosedPipe();
    token=rpgmr_signal_broker_begin();CHECK(token!=0);void *image=dlopen(path,RTLD_NOW|RTLD_LOCAL);CHECK(image);load(image);RPGMRSignalHostV1 h=hostTable();
    sigset_t original,mask;CHECK(pthread_sigmask(SIG_SETMASK,NULL,&original)==0);mask=original;sigaddset(&mask,SIGUSR2);sigdelset(&mask,SIGVTALRM);CHECK(pthread_sigmask(SIG_SETMASK,&mask,NULL)==0);
    if(!strcmp(name,"setup-unowned"))setupCase(h);
    else {CHECK(api.initialize(&h)==0);if(!strcmp(name,"live-worker"))liveCase(mask);else if(!strcmp(name,"fast-worker"))fastCase(mask);else if(!strcmp(name,"failure-seams"))failureCase(mask);else if(!strcmp(name,"self-longjmp"))jumpCase(mask,0);else if(!strcmp(name,"create-boundary-longjmp"))jumpCase(mask,1);else if(!strcmp(name,"pipe-owner"))pipeOwnerCase();else if(!strcmp(name,"custom-owned-disarm"))customAndDisarmCase(mask);else if(!strcmp(name,"prior-ignored-host")){CHECK(!rpgmr_signal_broker_current(token));hostClosedPipe();}else CHECK(0);}
    if(!disarmed){CHECK(api.finish()==-1 && errno==EBUSY);if(!rpgmr_signal_broker_current(token))CHECK(api.enter()==0);CHECK(api.disarm()==0);CHECK(api.leave()==0);}
    CHECK(rpgmr_signal_broker_lease_count(token)==0);CHECK(api.finish()==0);CHECK(api.finish()==-1 && errno==EBUSY);CHECK(api.initialize(&h)==-1 && errno==EALREADY);CHECK(rpgmr_signal_broker_finish(token)==0);CHECK(dlclose(image)==0);
    void *stale=dlopen(path,RTLD_NOW|RTLD_NOLOAD);CHECK(!stale);CHECK(pthread_kill(pthread_self(),SIGVTALRM)==0);CHECK(rpgmr_signal_broker_validate()==0);
    for(int i=0;i<7;i++){struct sigaction after;CHECK(sigaction(signals[i],NULL,&after)==0);CHECK(after.sa_handler==reserved[i].sa_handler && after.sa_mask==reserved[i].sa_mask && after.sa_flags==reserved[i].sa_flags);}
    if(!strcmp(name,"prior-ignored-host")){hostClosedPipe();printf("HOST_PIPE priorIGN=1 unboundWritesEPIPE=3 kernelBrokerStillOwned=1\n");}
    sigset_t after;CHECK(pthread_sigmask(SIG_SETMASK,NULL,&after)==0 && after==mask);CHECK(pthread_sigmask(SIG_SETMASK,&original,NULL)==0);CHECK(countFD()==fdBefore);printf("DOMAIN_CASE %s PASS noLoad=1 kernelSlotsUnchanged=1 leases=0 fdBefore=%d fdAfter=%d\n",name,fdBefore,countFD());return 0;
}
