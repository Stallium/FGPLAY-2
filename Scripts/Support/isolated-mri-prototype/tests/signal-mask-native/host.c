#include <dlfcn.h>
#include <errno.h>
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <limits.h>

typedef int (*mask_call)(int, const sigset_t *, sigset_t *);
static mask_call candidate;
static sigset_t main_initial, worker_initial;
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t ready = PTHREAD_COND_INITIALIZER;
static int other_ready, release_other;
static int api_failures, checks, worker_differences, other_differences;
static void fatal(const char *what) { fprintf(stderr,"INFRA %s\n",what); exit(2); }
static void native(int how,const sigset_t *set,sigset_t *old) {
    if (pthread_sigmask(how,set,old)) fatal("pthread_sigmask");
}
static int different(const sigset_t *a,const sigset_t *b) {
    int n=0;
    for(int s=1;s<NSIG;++s) if(sigismember(a,s)!=sigismember(b,s)) ++n;
    return n;
}
static void check(int good,const char *label) {
    ++checks;
    if(!good) { ++api_failures; printf("API_MISMATCH %s\n",label); }
}
static void *other(void *unused) {
    (void)unused;
    sigset_t original,expected,after;
    native(SIG_SETMASK,NULL,&original);
    expected=main_initial;sigaddset(&expected,SIGUSR2);
    native(SIG_SETMASK,&expected,NULL);
    if(pthread_mutex_lock(&lock))fatal("lock");
    other_ready=1;if(pthread_cond_broadcast(&ready))fatal("broadcast");
    while(!release_other)if(pthread_cond_wait(&ready,&lock))fatal("wait");
    if(pthread_mutex_unlock(&lock))fatal("unlock");
    native(SIG_SETMASK,NULL,&after);other_differences=different(&expected,&after);
    native(SIG_SETMASK,&original,NULL);return NULL;
}
static void operation(int how,sigset_t requested,int has_previous,const char *label) {
    /* Native oracle for normalization/state on THIS worker, then restore. */
    sigset_t expected,actual,previous;
    native(SIG_SETMASK,&worker_initial,NULL);
    native(how,&requested,NULL);native(SIG_SETMASK,NULL,&expected);
    native(SIG_SETMASK,&worker_initial,NULL);
    errno=EDOM;
    int rc=candidate(how,&requested,has_previous?&previous:NULL);
    int observed_errno=errno;
    native(SIG_SETMASK,NULL,&actual);
    check(rc==0,label);check(observed_errno==EDOM,"success preserves errno");
    if(has_previous)check(different(&previous,&worker_initial)==0,"old mask is caller worker");
    check(different(&expected,&actual)==0,"worker operation matches native mask");
    worker_differences += different(&expected,&actual);
}
static void *worker(void *unused) {
    (void)unused;
    sigset_t original,queried,before,after,request;
    native(SIG_SETMASK,NULL,&original);
    worker_initial=main_initial;sigaddset(&worker_initial,SIGUSR1);
    native(SIG_SETMASK,&worker_initial,NULL);
    errno=ERANGE;
    int rc=candidate(SIG_SETMASK,NULL,&queried), observed_errno=errno;
    check(rc==0,"GET set NULL");check(observed_errno==ERANGE,"GET errno unchanged");
    check(different(&queried,&worker_initial)==0,"GET reads worker not MAIN");
    native(SIG_SETMASK,NULL,&before);
    errno=E2BIG;rc=candidate(SIG_BLOCK,NULL,NULL);observed_errno=errno;
    native(SIG_SETMASK,NULL,&after);
    check(rc==0,"query both pointers NULL");check(observed_errno==E2BIG,"no-op errno unchanged");
    check(different(&before,&after)==0,"no-op retains worker mask");
    /* POSIX set==NULL ignores how; compare native outcome, not a fixed errno. */
    sigset_t native_old;
    int native_rc=pthread_sigmask(INT_MAX,NULL,&native_old);
    errno=EACCES;rc=candidate(INT_MAX,NULL,&queried);observed_errno=errno;
    check(rc==(native_rc?-1:0),"NULL set ignores/validates how like native");
    check(observed_errno==(native_rc?native_rc:EACCES),"NULL set errno contract");
    if(!native_rc)check(different(&queried,&native_old)==0,"NULL invalid-how previous mask");
    sigemptyset(&request);sigaddset(&request,SIGUSR2);
    operation(SIG_BLOCK,request,1,"BLOCK");
    sigemptyset(&request);sigaddset(&request,SIGUSR1);
    operation(SIG_UNBLOCK,request,1,"UNBLOCK");
    request=main_initial;sigaddset(&request,SIGUSR2);
    operation(SIG_SETMASK,request,1,"SETMASK");
    request=worker_initial;sigaddset(&request,SIGUSR2);
    operation(SIG_SETMASK,request,0,"SETMASK previous NULL");
    request=worker_initial;sigaddset(&request,SIGKILL);sigaddset(&request,SIGSTOP);
    operation(SIG_SETMASK,request,1,"KILL STOP normalize like native");
    native(SIG_SETMASK,&worker_initial,NULL);
    errno=EDOM;rc=candidate(INT_MAX,&request,&queried);observed_errno=errno;
    native(SIG_SETMASK,NULL,&after);
    check(rc==-1,"invalid how returns -1");check(observed_errno==EINVAL,"native error maps errno EINVAL");
    check(different(&after,&worker_initial)==0,"invalid how leaves caller mask");
    /* A final valid set gives the negative libc control a durable witness. */
    (void)candidate(SIG_SETMASK,&worker_initial,NULL);
    native(SIG_SETMASK,&original,NULL);return NULL;
}
int main(int argc,char **argv) {
    if(argc!=3)return 2;
    int expect_negative=!strcmp(argv[2],"libc-negative");
    void *image=dlopen(argv[1],RTLD_NOW|RTLD_LOCAL);
    if(!image){fprintf(stderr,"dlopen %s\n",dlerror());return 2;}
    candidate=(mask_call)dlsym(image,"fixture_mask_call");if(!candidate)fatal("dlsym");
    sigset_t original,after;
    native(SIG_SETMASK,NULL,&original);main_initial=original;
    sigdelset(&main_initial,SIGUSR1);sigdelset(&main_initial,SIGUSR2);
    native(SIG_SETMASK,&main_initial,NULL);
    pthread_t peer,subject;
    if(pthread_create(&peer,NULL,other,NULL))fatal("peer create");
    if(pthread_mutex_lock(&lock))fatal("lock");
    while(!other_ready)if(pthread_cond_wait(&ready,&lock))fatal("wait");
    if(pthread_mutex_unlock(&lock))fatal("unlock");
    if(pthread_create(&subject,NULL,worker,NULL)||pthread_join(subject,NULL))fatal("worker join");
    native(SIG_SETMASK,NULL,&after);int main_differences=different(&main_initial,&after);
    if(pthread_mutex_lock(&lock))fatal("lock");
    release_other=1;if(pthread_cond_broadcast(&ready))fatal("broadcast");
    if(pthread_mutex_unlock(&lock)||pthread_join(peer,NULL))fatal("peer join");
    /* Only this child process was changed. Restore its complete original mask. */
    native(SIG_SETMASK,&original,NULL);
    int pass=expect_negative?(main_differences>0&&other_differences>0&&api_failures==0&&worker_differences==0):
        (api_failures==0&&main_differences==0&&worker_differences==0&&other_differences==0);
    printf("MASK_CASE %s %s checks=%d apiFailures=%d mainDifferences=%d workerDifferences=%d otherHostDifferences=%d\n",
        argv[2],pass?"PASS":"FAIL",checks,api_failures,main_differences,worker_differences,other_differences);
    if(dlclose(image))fatal("dlclose");return pass?0:1;
}
