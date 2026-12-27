#define _DARWIN_C_SOURCE 1
#include <sys/select.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <signal.h>
#include <time.h>
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>
#include <unistd.h>
#include <fcntl.h>
#include <errno.h>
#include <dlfcn.h>
#include <pthread.h>
#include <stdatomic.h>
#include <limits.h>

#define CHECK(x) do { if (!(x)) { dprintf(reporter,"FAIL line=%d %s errno=%d\n",__LINE__,#x,errno); exit(1); } } while (0)
static int reporter, notifyPipe[2], hostReadWriter;
static int (*initialize)(const int *), (*destroy)(void), (*closeLogical)(int);
typedef int (*Select)(int,fd_set *,fd_set *,fd_set *,struct timeval *);
typedef int (*Pselect)(int,fd_set *,fd_set *,fd_set *,const struct timespec *,const sigset_t *);
static Select baseSelect, sdkSelect;
static Pselect basePselect, sdkPselect;
static int high, independent, inputWriter, independentWriter, privateOut;
static struct stat hostInfo[3];
static off_t hostOffsets[3];
static int hostFlags[3], hostFDFlags[3];
static int sameMask(const sigset_t *a,const sigset_t *b) {
    for (int s=1;s<NSIG;++s) if (sigismember(a,s)!=sigismember(b,s)) return 0;
    return 1;
}
static int countFDs(void) {
    int count=0; for (int i=0;i<FD_SETSIZE+256;++i) if (fcntl(i,F_GETFD)>=0) ++count;
    return count;
}
typedef struct { unsigned char *allocation,*bits; size_t bytes; } Bits;
static Bits makeBits(int n,int fixed) {
    Bits b; b.bytes=fixed?sizeof(fd_set):((size_t)n+31)/32*4;
    b.allocation=malloc(b.bytes+32); CHECK(b.allocation);
    memset(b.allocation,0xa5,b.bytes+32); b.bits=b.allocation+16; memset(b.bits,0,b.bytes); return b;
}
static void setBit(Bits b,int fd) {
    uint32_t word; size_t offset=(size_t)fd/32*4;
    CHECK(offset+4<=b.bytes); memcpy(&word,b.bits+offset,4); word|=UINT32_C(1)<<(fd%32); memcpy(b.bits+offset,&word,4);
}
static int bit(Bits b,int fd) {
    uint32_t word; CHECK((size_t)fd/32*4+4<=b.bytes); memcpy(&word,b.bits+(size_t)fd/32*4,4); return (word>>(fd%32))&1;
}
static void freeBits(Bits b) {
    for (int i=0;i<16;++i) CHECK(b.allocation[i]==0xa5 && b.bits[b.bytes+i]==0xa5);
    free(b.allocation);
}
static void onlyBits(Bits b,const int *expected,size_t count) {
    for (size_t i=0;i<b.bytes*8;++i) {
        int want=0; for (size_t j=0;j<count;++j) if ((int)i==expected[j]) want=1;
        CHECK(bit(b,(int)i)==want);
    }
}
static void captureHost(void) {
    for (int i=0;i<3;++i) {
        CHECK(fstat(i,&hostInfo[i])==0); hostOffsets[i]=lseek(i,0,SEEK_CUR);
        hostFlags[i]=fcntl(i,F_GETFL); hostFDFlags[i]=fcntl(i,F_GETFD);
    }
}
static void hostIntact(void) {
    for (int i=0;i<3;++i) {
        struct stat info; CHECK(fstat(i,&info)==0);
        CHECK(info.st_dev==hostInfo[i].st_dev && info.st_ino==hostInfo[i].st_ino);
        CHECK(fcntl(i,F_GETFL)==hostFlags[i] && fcntl(i,F_GETFD)==hostFDFlags[i]);
        CHECK(lseek(i,0,SEEK_CUR)==hostOffsets[i]);
        if (i) { char bytes[4]; CHECK(pread(i,bytes,4,0)==4 && !memcmp(bytes,"HOST",4)); }
    }
    char value; CHECK(read(0,&value,1)==-1 && errno==EAGAIN);
}
static int ownFile(const char *root,const char *name) {
    char path[PATH_MAX]; CHECK(snprintf(path,sizeof(path),"%s/%s",root,name)<(int)sizeof(path));
    int fd=open(path,O_CREAT|O_TRUNC|O_RDWR|O_CLOEXEC,0600); CHECK(fd>=3); return fd;
}
static void setupHost(const char *root) {
    reporter=fcntl(1,F_DUPFD_CLOEXEC,3); if (reporter<3) exit(125);
    int p[2]; CHECK(pipe(p)==0); CHECK(dup2(p[0],0)==0); CHECK(close(p[0])==0); hostReadWriter=p[1];
    CHECK(fcntl(0,F_SETFL,fcntl(0,F_GETFL)|O_NONBLOCK)==0);
    for (int i=1;i<3;++i) {
        int fd=ownFile(root,i==1?"host-out":"host-err"); CHECK(write(fd,"HOST",4)==4);
        CHECK(dup2(fd,i)==i); CHECK(close(fd)==0); CHECK(lseek(i,i,SEEK_SET)==i);
    }
    struct rlimit lim; CHECK(getrlimit(RLIMIT_NOFILE,&lim)==0);
    if (lim.rlim_cur<FD_SETSIZE+256) { CHECK(lim.rlim_max>=FD_SETSIZE+256); lim.rlim_cur=FD_SETSIZE+256; CHECK(setrlimit(RLIMIT_NOFILE,&lim)==0); }
    captureHost();
}
static void setupPrivate(const char *root) {
    int p[2]; CHECK(pipe(p)==0); high=fcntl(p[0],F_DUPFD_CLOEXEC,FD_SETSIZE+17); CHECK(high>=FD_SETSIZE+17); CHECK(close(p[0])==0); inputWriter=p[1];
    int q[2]; CHECK(pipe(q)==0); independent=fcntl(q[0],F_DUPFD_CLOEXEC,high+10); CHECK(independent>high); CHECK(close(q[0])==0); independentWriter=q[1];
    int fds[3]={high,ownFile(root,"session-out"),ownFile(root,"session-err")}; privateOut=fds[1];
    CHECK(initialize(fds)==0);
}
static void ready(void) { CHECK(write(inputWriter,"P",1)==1); CHECK(write(independentWriter,"Q",1)==1); }
static void smallHigh(void) {
    ready(); Bits r=makeBits(1,1); setBit(r,0); setBit(r,31);
    struct timeval timeout={0,0}; errno=0; int result=baseSelect(1,(fd_set *)r.bits,NULL,NULL,&timeout);
    dprintf(reporter,"BASE_HIGH result=%d errno=%d backing=%d\n",result,errno,high);
    CHECK(result==1); int expected[]={0}; onlyBits(r,expected,1); freeBits(r);
}
static void dynamicAlias(void) {
    ready(); int n=independent+1; Bits r=makeBits(n,0),w=makeBits(n,0),e=makeBits(n,0);
    setBit(r,0);setBit(r,high);setBit(r,independent);setBit(w,1);
    /* Native oracle before either wait consumes anything. */
    Bits nr=makeBits(n,0),nw=makeBits(n,0);setBit(nr,high);setBit(nr,independent);setBit(nw,privateOut);
    struct timeval timeout={0,0}; int oracle=select(n,(fd_set *)nr.bits,(fd_set *)nw.bits,NULL,&timeout); CHECK(oracle==3);
    timeout=(struct timeval){0,0}; errno=0; int result=sdkSelect(n,(fd_set *)r.bits,(fd_set *)w.bits,(fd_set *)e.bits,&timeout);
    dprintf(reporter,"DYNAMIC_ALIAS result=%d native=%d errno=%d n=%d backing=%d\n",result,oracle,errno,n,high);
    CHECK(result==4); int re[]={0,high,independent},we[]={1};onlyBits(r,re,3);onlyBits(w,we,1);onlyBits(e,NULL,0);
    freeBits(nr);freeBits(nw);freeBits(r);freeBits(w);freeBits(e);
}
static void timeoutClosed(void) {
    int n=independent+1; Bits r=makeBits(n,0);setBit(r,0);struct timeval timeout={0,0};
    CHECK(sdkSelect(n,(fd_set *)r.bits,NULL,NULL,&timeout)==0);onlyBits(r,NULL,0);
    setBit(r,0);unsigned char *saved=malloc(r.bytes);CHECK(saved);memcpy(saved,r.bits,r.bytes);
    CHECK(closeLogical(0)==0);errno=0;timeout=(struct timeval){0,0};
    CHECK(sdkSelect(n,(fd_set *)r.bits,NULL,NULL,&timeout)==-1 && errno==EBADF);CHECK(!memcmp(saved,r.bits,r.bytes));
    struct timespec precise={0,0};CHECK(sdkPselect(n,(fd_set *)r.bits,NULL,NULL,&precise,NULL)==-1 && errno==EBADF);CHECK(!memcmp(saved,r.bits,r.bytes));
    CHECK(baseSelect(-1,(fd_set *)r.bits,NULL,NULL,&timeout)==-1 && errno==EINVAL);CHECK(!memcmp(saved,r.bits,r.bytes));
    CHECK(baseSelect(n,(fd_set *)r.bits,NULL,NULL,&timeout)==-1 && errno==EINVAL);CHECK(!memcmp(saved,r.bits,r.bytes));
    free(saved);freeBits(r);
}
static void preciseReady(void) {
    ready(); struct timespec timeout={0,0},savedTime=timeout;sigset_t mask,savedMask;CHECK(pthread_sigmask(SIG_SETMASK,NULL,&mask)==0);savedMask=mask;
    Bits r=makeBits(1,1);setBit(r,0);CHECK(basePselect(1,(fd_set *)r.bits,NULL,NULL,&timeout,&mask)==1);int re[]={0};onlyBits(r,re,1);freeBits(r);
    int n=independent+1;r=makeBits(n,0);setBit(r,0);setBit(r,high);CHECK(sdkPselect(n,(fd_set *)r.bits,NULL,NULL,&timeout,&mask)==2);int ra[]={0,high};onlyBits(r,ra,2);freeBits(r);
    CHECK(!memcmp(&timeout,&savedTime,sizeof(timeout)) && !memcmp(&mask,&savedMask,sizeof(mask)));
}
static _Atomic int releaseHandler,handlerCount;
_Static_assert(ATOMIC_INT_LOCK_FREE==2,"async callback needs lock-free int atomics");
static sigset_t handlerMask,mainMask,peerMask,workerBefore,workerAfter;
static pthread_mutex_t stateLock=PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t stateCondition=PTHREAD_COND_INITIALIZER;
static int peerReady,peerCheck,peerChecked;
static int preciseSDK;
static void onSignal(int signalNumber) {
    int saved=errno;(void)signalNumber;
    sigprocmask(SIG_SETMASK,NULL,&handlerMask);
    atomic_fetch_add_explicit(&handlerCount,1,memory_order_relaxed);
    char byte='H'; (void)write(notifyPipe[1],&byte,1);
    while (!atomic_load_explicit(&releaseHandler,memory_order_acquire)) { }
    errno=saved;
}
static void *peer(void *unused) {
    (void)unused;sigset_t mask;sigemptyset(&mask);sigaddset(&mask,SIGUSR1);CHECK(pthread_sigmask(SIG_SETMASK,&mask,NULL)==0);CHECK(pthread_sigmask(SIG_SETMASK,NULL,&peerMask)==0);
    CHECK(pthread_mutex_lock(&stateLock)==0);peerReady=1;CHECK(pthread_cond_broadcast(&stateCondition)==0);
    while (!peerCheck) CHECK(pthread_cond_wait(&stateCondition,&stateLock)==0);
    sigset_t now;CHECK(pthread_sigmask(SIG_SETMASK,NULL,&now)==0);CHECK(sameMask(&now,&peerMask));peerChecked=1;CHECK(pthread_cond_broadcast(&stateCondition)==0);CHECK(pthread_mutex_unlock(&stateLock)==0);return NULL;
}
static void *waiting(void *unused) {
    (void)unused;sigset_t initial;sigemptyset(&initial);sigaddset(&initial,SIGUSR1);sigaddset(&initial,SIGUSR2);CHECK(pthread_sigmask(SIG_SETMASK,&initial,NULL)==0);CHECK(pthread_sigmask(SIG_SETMASK,NULL,&workerBefore)==0);
    sigset_t temporary=workerBefore;sigdelset(&temporary,SIGUSR1);sigset_t savedMask=temporary;
    CHECK(pthread_kill(pthread_self(),SIGUSR1)==0); /* Pending until native pselect changes mask. */
    int n=preciseSDK?independent+1:1;Bits r=makeBits(n,!preciseSDK);setBit(r,0);unsigned char *saved=malloc(r.bytes);CHECK(saved);memcpy(saved,r.bits,r.bytes);
    struct timespec timeout={2,0},savedTime=timeout;errno=0;
    int result=(preciseSDK?sdkPselect:basePselect)(n,(fd_set *)r.bits,NULL,NULL,&timeout,&temporary);int error=errno;
    CHECK(pthread_sigmask(SIG_SETMASK,NULL,&workerAfter)==0);
    CHECK(result==-1 && error==EINTR);CHECK(sameMask(&workerBefore,&workerAfter));CHECK(!memcmp(saved,r.bits,r.bytes));CHECK(!memcmp(&temporary,&savedMask,sizeof(temporary)));CHECK(!memcmp(&timeout,&savedTime,sizeof(timeout)));
    free(saved);freeBits(r);return NULL;
}
static void preciseMasks(int extended) {
    preciseSDK=extended;CHECK(pipe(notifyPipe)==0);atomic_init(&releaseHandler,0);atomic_init(&handlerCount,0);
    sigset_t initial;sigemptyset(&initial);sigaddset(&initial,SIGUSR2);CHECK(pthread_sigmask(SIG_SETMASK,&initial,NULL)==0);CHECK(pthread_sigmask(SIG_SETMASK,NULL,&mainMask)==0);
    struct sigaction action;memset(&action,0,sizeof(action));action.sa_handler=onSignal;action.sa_flags=SA_NODEFER;sigemptyset(&action.sa_mask);CHECK(sigaction(SIGUSR1,&action,NULL)==0);
    pthread_t other,worker;CHECK(pthread_create(&other,NULL,peer,NULL)==0);
    CHECK(pthread_mutex_lock(&stateLock)==0);while (!peerReady) CHECK(pthread_cond_wait(&stateCondition,&stateLock)==0);CHECK(pthread_mutex_unlock(&stateLock)==0);
    CHECK(pthread_create(&worker,NULL,waiting,NULL)==0);
    char byte;CHECK(read(notifyPipe[0],&byte,1)==1 && byte=='H'); /* Worker is held inside handler/native pselect. */
    sigset_t now;CHECK(pthread_sigmask(SIG_SETMASK,NULL,&now)==0);CHECK(sameMask(&now,&mainMask));
    CHECK(pthread_mutex_lock(&stateLock)==0);peerCheck=1;CHECK(pthread_cond_broadcast(&stateCondition)==0);while (!peerChecked) CHECK(pthread_cond_wait(&stateCondition,&stateLock)==0);CHECK(pthread_mutex_unlock(&stateLock)==0);
    CHECK(!sigismember(&handlerMask,SIGUSR1) && sigismember(&handlerMask,SIGUSR2));
    atomic_store_explicit(&releaseHandler,1,memory_order_release);
    CHECK(pthread_join(worker,NULL)==0 && pthread_join(other,NULL)==0);CHECK(atomic_load(&handlerCount)==1);
    CHECK(pthread_sigmask(SIG_SETMASK,NULL,&now)==0 && sameMask(&now,&mainMask));
    CHECK(close(notifyPipe[0])==0 && close(notifyPipe[1])==0);
    dprintf(reporter,"MASKS nativeAtomic=1 MAIN=preserved peer=preserved worker=preserved withoutManualRestore=1\n");
}
int main(int argc,char **argv) {
    if (argc!=4) return 125;setupHost(argv[3]);int before=countFDs();
    void *image=dlopen(argv[1],RTLD_NOW|RTLD_LOCAL);CHECK(image);
#define LOAD(variable,name) do { *(void **)(&variable)=dlsym(image,name);CHECK(variable); } while (0)
    LOAD(initialize,"rpgmr_session_stdio_initialize");LOAD(destroy,"rpgmr_session_stdio_destroy");LOAD(closeLogical,"close_probe");
    LOAD(baseSelect,"select_probe_base");LOAD(sdkSelect,"select_probe_sdk");LOAD(basePselect,"pselect_probe_base");LOAD(sdkPselect,"pselect_probe_sdk");
    setupPrivate(argv[3]);
    if (!strcmp(argv[2],"small-high")) smallHigh();
    else if (!strcmp(argv[2],"dynamic-alias")) dynamicAlias();
    else if (!strcmp(argv[2],"timeout-closed")) timeoutClosed();
    else if (!strcmp(argv[2],"pselect-ready")) preciseReady();
    else if (!strcmp(argv[2],"pselect-base-mask")) preciseMasks(0);
    else if (!strcmp(argv[2],"pselect-extended-mask")) preciseMasks(1);
    else CHECK(0);
    hostIntact();CHECK(destroy()==0);CHECK(close(inputWriter)==0 && close(independentWriter)==0 && close(independent)==0);CHECK(dlclose(image)==0);
    void *probe=dlopen(argv[1],RTLD_NOW|RTLD_NOLOAD);CHECK(!probe);
    hostIntact();CHECK(countFDs()==before);
    dprintf(reporter,"SELECT_CASE %s PASS FD=%d noLoad=0 host=unchanged\n",argv[2],before);CHECK(close(hostReadWriter)==0 && close(reporter)==0);return 0;
}
