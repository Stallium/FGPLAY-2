/* Disposable pure MRI cleanup gate; permanent broker, no global restoration. */
#include <stdarg.h>
#include <stdio.h>
#include <unistd.h>
static int reporter;
static int report_printf(const char *format,...) {
    va_list ap;va_start(ap,format);int n=vdprintf(reporter,format,ap);va_end(ap);return n;
}
#define printf report_printf
#define main unused_legacy_fixture_main
#include "mri-fixture-host.c"
#undef main
#undef printf
#include "session-signal-domain.h"
#include "session-signal-broker.h"
#define CHECK(x) do {if(!(x)){report_printf("CLEANUP_FAILURE line=%d errno=%d\n",__LINE__,errno);_exit(126);}} while(0)
static uint64_t token;
static pthread_mutex_t gate=PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t condition=PTHREAD_COND_INITIALIZER;
static int leased,releaseLease,workerResult;
static int hostDispatch(void *context,int sig,siginfo_t *info,void *ucontext) {
    (void)context;(void)sig;(void)info;(void)ucontext;return 0;
}
static void *extraLease(void *ignored) {
    (void)ignored;
    CHECK(!rpgmr_signal_broker_bind(token,hostDispatch,NULL));
    CHECK(!pthread_mutex_lock(&gate));leased=1;CHECK(!pthread_cond_signal(&condition));
    while(!releaseLease)CHECK(!pthread_cond_wait(&condition,&gate));
    CHECK(!pthread_mutex_unlock(&gate));CHECK(!rpgmr_signal_broker_unbind(token));return NULL;
}
static void restoreOwner(const sigset_t *mask,const stack_t *saved) {
    stack_t stack=*saved;
    if((stack.ss_flags&SS_DISABLE)&&stack.ss_size<MINSIGSTKSZ)stack.ss_size=MINSIGSTKSZ;
    CHECK(!sigaltstack(&stack,NULL));CHECK(!pthread_sigmask(SIG_SETMASK,mask,NULL));
}
static void *owner(void *argument) {
    char **argv=argument;const char *scenario=argv[3];int blocked=!strcmp(scenario,"extra-lease");
    sigset_t ownerMask;stack_t ownerStack;
    CHECK(!pthread_sigmask(SIG_SETMASK,NULL,&ownerMask));CHECK(!sigaltstack(NULL,&ownerStack));
    void *image=dlopen(argv[1],RTLD_NOW|RTLD_LOCAL);CHECK(image);
    API api;CHECK(bindAPI(image,&api));
    int(*domainInit)(const RPGMRSignalHostV1 *)=dlsym(image,"rpgmr_session_signals_initialize");
    int(*enter)(void)=dlsym(image,"rpgmr_session_signals_enter");
    int(*leave)(void)=dlsym(image,"rpgmr_session_signals_leave");
    int(*finish)(void)=dlsym(image,"rpgmr_session_signals_finish");
    unsigned(*pending)(void)=dlsym(image,"rpgmr_session_signals_pending_workers");
    int(*complete)(void)=dlsym(image,"rpgmr_session_cleanup_complete");
    int(*envInit)(const char *const *,size_t)=dlsym(image,"rpgmr_session_environment_initialize");
    int(*stdioInit)(const int *)=dlsym(image,"rpgmr_session_stdio_initialize");
    int(*stdioDestroy)(void)=dlsym(image,"rpgmr_session_stdio_destroy");
    int(*timeInit)(const char *,const char *)=dlsym(image,"rpgmr_session_time_initialize");
    int(*timeDestroy)(void)=dlsym(image,"rpgmr_session_time_destroy");
    CHECK(domainInit&&enter&&leave&&finish&&pending&&complete&&envInit&&stdioInit&&stdioDestroy&&timeInit&&timeDestroy&&api.dispose_tls);
    token=rpgmr_signal_broker_begin();CHECK(token);
    RPGMRSignalHostV1 callbacks={.abi=1,.size=sizeof(callbacks),.token=token,
      .bind=rpgmr_signal_broker_bind,.unbind=rpgmr_signal_broker_unbind,.wake=rpgmr_signal_broker_wake,
      .current=rpgmr_signal_broker_current,.leases=rpgmr_signal_broker_lease_count,.create=pthread_create};
    CHECK(!domainInit(&callbacks));CHECK(!enter());CHECK(complete()==0);
    const char *env[]={blocked?"RPGMR_CLEANUP_SCENARIO=extra-lease":"RPGMR_CLEANUP_SCENARIO=at-exit-error","TZ=UTC0","LANG=C"};
    CHECK(!envInit(env,sizeof env/sizeof env[0]));
    int descriptors[3];const char *files[]={"private-in","private-out","private-err"};
    for(int i=0;i<3;++i){descriptors[i]=open(files[i],O_CREAT|O_EXCL|O_RDWR,0600);CHECK(descriptors[i]>=3);}
    CHECK(!stdioInit(descriptors));CHECK(!timeInit("UTC0","C"));
    volatile uintptr_t stackStart=0;CHECK(initialize(&api,&stackStart));CHECK(complete()==0);
    char *fixture=source(argv[4],0);CHECK(fixture);int state=0;api.eval(fixture,&state);free(fixture);CHECK(!state);
    pthread_t extra;
    if(blocked) {
        CHECK(!pthread_create(&extra,NULL,extraLease,NULL));CHECK(!pthread_mutex_lock(&gate));
        while(!leased)CHECK(!pthread_cond_wait(&condition,&gate));CHECK(!pthread_mutex_unlock(&gate));
        CHECK(rpgmr_signal_broker_lease_count(token)>=2);
    }
    errno=0;int status=api.cleanup(0),cleanupErrno=errno;
    int completion=complete();unsigned left=pending(),leases=rpgmr_signal_broker_lease_count(token);
    report_printf("CORE_CLEANUP scenario=%s status=%d errno=%d complete=%d pending=%u leases=%u\n",scenario,status,cleanupErrno,completion,left,leases);
    char marker[32]={0};int fd=open("at-exit-marker",O_RDONLY);CHECK(fd>=3);
    CHECK(read(fd,marker,sizeof marker)==13&&!memcmp(marker,"FINALIZER-RAN",13));CHECK(!close(fd));
    CHECK(!rpgmr_signal_broker_validate());CHECK(rpgmr_signal_broker_current(token));CHECK(left==0);
    if(blocked) {
        CHECK(status==EXIT_FAILURE&&cleanupErrno==EBUSY&&completion==0&&leases==2);
        CHECK(!pthread_mutex_lock(&gate));releaseLease=1;CHECK(!pthread_cond_signal(&condition));CHECK(!pthread_mutex_unlock(&gate));
        CHECK(!pthread_join(extra,NULL));CHECK(rpgmr_signal_broker_lease_count(token)==1&&complete()==0);
        /* Deliberately no second cleanup, domain leave/finish, TIME/STDIO/TLS
         * disposal, zone free or dlclose. Do not authorize a partial VM. */
        CHECK(images(argv[1],"quarantine")>=1);
        report_printf("CORE_QUARANTINE PASS cleanupCalls=1 extraHostJoined=1 complete=0 disposeTLS=0 zoneFree=0 timeDestroy=0 stdioDestroy=0 dlclose=0 retry=0\n");
    } else {
        CHECK(status!=0&&completion==1&&leases==1);
        CHECK(!timeDestroy());api.dispose_tls();CHECK(!stdioDestroy());
        CHECK(!leave());restoreOwner(&ownerMask,&ownerStack);
        CHECK(!rpgmr_signal_broker_lease_count(token));CHECK(!finish());CHECK(!rpgmr_signal_broker_finish(token));
        CHECK(!dlclose(image));CHECK(images(argv[1],"unloaded")==0);
        report_printf("CORE_COMPLETED PASS statusNonzero=1 complete=1 pending=0 disposeTLS=1 dlclose=1\n");
    }
    workerResult=0;return NULL;
}
int main(int argc,char **argv) {
    reporter=dup(1);CHECK(reporter>=3);CHECK(argc==5);
    CHECK(!strcmp(argv[3],"extra-lease")||!strcmp(argv[3],"at-exit-error"));CHECK(!chdir(argv[2]));
    CHECK(dlopen("/usr/lib/libz.1.dylib",RTLD_NOW|RTLD_GLOBAL));
    CHECK(!rpgmr_signal_broker_install());workerResult=1;pthread_t thread;
    CHECK(!pthread_create(&thread,NULL,owner,argv));CHECK(!pthread_join(thread,NULL));CHECK(!workerResult);
    /* libc process exit/finalizers cannot attempt recovery of the quarantined
     * Ruby image; host-owned worker TSD has already retired its lease. */
    report_printf("CORE_CLEANUP_RESULT PASS processDiscarded=1 restoreGlobalCalls=0\n");_exit(0);
}
