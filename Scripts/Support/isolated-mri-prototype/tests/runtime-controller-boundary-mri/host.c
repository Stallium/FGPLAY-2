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
#include "shim.h"
#define CHECK(x) do {if(!(x)){report_printf("CLEANUP_FAILURE line=%d errno=%d\n",__LINE__,errno);_exit(126);}} while(0)
static unsigned nativeMapped(const char *path) {
    char canonical[PATH_MAX];CHECK(realpath(path,canonical));
    char so[PATH_MAX];CHECK(strlen(canonical)+4<sizeof so);strcpy(so,canonical);
    char *extension=strrchr(so,'.');CHECK(extension);strcpy(extension,".so");
    unsigned count=0;
    for(uint32_t i=0;i<_dyld_image_count();++i) {
        const char *name=_dyld_get_image_name(i);char actual[PATH_MAX];
        if(name&&realpath(name,actual)&&(!strcmp(actual,canonical)||!strcmp(actual,so)))++count;
    }
    return count;
}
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
static void *owner(void *argument) {
    char **argv=argument;const char *scenario=argv[3];int blocked=!strcmp(scenario,"extra-lease");
    sigset_t ownerMask;stack_t ownerStack;
    CHECK(!pthread_sigmask(SIG_SETMASK,NULL,&ownerMask));CHECK(!sigaltstack(NULL,&ownerStack));
    void *image=dlopen(argv[1],RTLD_NOW|RTLD_LOCAL);CHECK(image);
    API api;CHECK(bindAPI(image,&api));
    unsigned(*pending)(void)=dlsym(image,"rpgmr_session_signals_pending_workers");
    int(*complete)(void)=dlsym(image,"rpgmr_session_cleanup_complete");
    unsigned(*dynamicState)(void)=dlsym(image,"rpgmr_session_dynamic_loader_state");CHECK(pending&&complete&&dynamicState);CHECK(dynamicState()==0);
    void *runtime=fixture_runtime_new();CHECK(runtime);
    int descriptors[3];const char *files[]={"private-in","private-out","private-err"};
    for(int i=0;i<3;++i){descriptors[i]=open(files[i],O_CREAT|O_EXCL|O_RDWR,0600);CHECK(descriptors[i]>=3);}
    int begun=fixture_runtime_begin(runtime,image,descriptors,scenario,argv[5]);token=fixture_runtime_token();
    CHECK(token);CHECK(fixture_runtime_transferred(runtime));
    if(!strcmp(scenario,"time-invalid")) {
        CHECK(!begun&&fixture_runtime_unloadable(runtime)&&fixture_runtime_state(runtime)==2);
        CHECK(!strcmp(fixture_runtime_stage(runtime),"time-initialize")&&fixture_runtime_error(runtime)!=0);
        CHECK(!complete()&&!pending()&&!rpgmr_signal_broker_current(token)&&!rpgmr_signal_broker_lease_count(token));
        sigset_t now;stack_t stack;CHECK(!pthread_sigmask(SIG_SETMASK,NULL,&now));CHECK(!sigaltstack(NULL,&stack));
        for(int sig=1;sig<NSIG;++sig)CHECK(sigismember(&now,sig)==sigismember(&ownerMask,sig));
        CHECK((stack.ss_flags&SS_DISABLE)==(ownerStack.ss_flags&SS_DISABLE));
        for(int i=0;i<3;++i){errno=0;CHECK(fcntl(descriptors[i],F_GETFD)==-1&&errno==EBADF);}
        CHECK(dynamicState()==3&&!nativeMapped(argv[5])&&access("native-constructor-marker",F_OK)==-1);
        CHECK(!rpgmr_signal_broker_validate());CHECK(!dlclose(image));CHECK(images(argv[1],"rollback-unloaded")==0);
        CHECK(fixture_runtime_transferred(runtime));fixture_runtime_delete(runtime);
        report_printf("RUNTIME_ROLLBACK PASS rubyInitialized=0 complete=0 pending=0 transferred=1 callerCloses=0 ownerRestored=1 dlclose=1\n");
        workerResult=0;return NULL;
    }
    CHECK(begun&&fixture_runtime_state(runtime)==1&&!fixture_runtime_unloadable(runtime));CHECK(complete()==0);CHECK(dynamicState()==2);
    volatile uintptr_t stackStart=0;CHECK(initialize(&api,&stackStart));CHECK(complete()==0);
    char *fixture=source(argv[4],0);CHECK(fixture);int state=0;api.eval(fixture,&state);free(fixture);CHECK(!state);CHECK(dynamicState()==2);CHECK(!nativeMapped(argv[5])&&access("native-constructor-marker",F_OK)==-1);
    report_printf("DYNAMIC_REQUIRE_GATE PASS state=2 realRubyRequire=1 nativeMapped=0 constructorRan=0\n");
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
        CHECK(!fixture_runtime_verify_cleanup_boundary(runtime)&&!fixture_runtime_unloadable(runtime)&&fixture_runtime_state(runtime)==3);
        report_printf("RUNTIME_CLEANUP_BOUNDARY BLOCKED owner=1 lease=2 pending=0 complete=0 retireCalls=0 destructionCalls=0\n");
        CHECK(fixture_runtime_error(runtime)==EBUSY&&!strcmp(fixture_runtime_stage(runtime),"worker-quiescence"));
        CHECK(fixture_runtime_transferred(runtime));CHECK(dynamicState()==2);
        CHECK(status==EXIT_FAILURE&&cleanupErrno==EBUSY&&completion==0&&leases==2);
        CHECK(!pthread_mutex_lock(&gate));releaseLease=1;CHECK(!pthread_cond_signal(&condition));CHECK(!pthread_mutex_unlock(&gate));
        CHECK(!pthread_join(extra,NULL));CHECK(rpgmr_signal_broker_lease_count(token)==1&&complete()==0);
        /* Deliberately no second cleanup, domain leave/finish, TIME/STDIO/TLS
         * disposal, zone free or dlclose. Do not authorize a partial VM. */
        CHECK(images(argv[1],"quarantine")>=1);
        report_printf("CORE_QUARANTINE PASS cleanupCalls=1 extraHostJoined=1 complete=0 disposeTLS=0 zoneFree=0 timeDestroy=0 stdioDestroy=0 dlclose=0 retry=0\n");
    } else {
        CHECK((!strcmp(scenario,"normal")?status==0:status!=0)&&completion==1&&leases==1);
        CHECK(fixture_runtime_verify_cleanup_boundary(runtime));
        CHECK(fixture_runtime_state(runtime)==1&&!fixture_runtime_unloadable(runtime));
        report_printf("RUNTIME_CLEANUP_BOUNDARY PASS owner=1 lease=1 pending=0 complete=1 retireCallsBeforeGate=0\n");
        CHECK(fixture_runtime_retire(runtime));CHECK(fixture_runtime_state(runtime)==2&&fixture_runtime_unloadable(runtime));
        CHECK(fixture_runtime_transferred(runtime));CHECK(!rpgmr_signal_broker_lease_count(token));
        for(int i=0;i<3;++i){errno=0;CHECK(fcntl(descriptors[i],F_GETFD)==-1&&errno==EBADF);}
        CHECK(dynamicState()==3&&!nativeMapped(argv[5])&&access("native-constructor-marker",F_OK)==-1);
        report_printf("DYNAMIC_RETIRE_GATE PASS state=3 nativeMapped=0 constructorRan=0\n");
        CHECK(!dlclose(image));CHECK(images(argv[1],"unloaded")==0);fixture_runtime_delete(runtime);
        report_printf("CORE_COMPLETED PASS statusAccepted=1 complete=1 transferred=1 callerCloses=0 pending=0 disposeTLS=1 dlclose=1\n");
    }
    workerResult=0;return NULL;
}
int main(int argc,char **argv) {
    reporter=dup(1);CHECK(reporter>=3);CHECK(argc==6);
    if(!strcmp(argv[3],"fixture-oracle")) {
        CHECK(!chdir(argv[2]));void *target=dlopen(argv[5],RTLD_NOW|RTLD_LOCAL);CHECK(target);
        CHECK(nativeMapped(argv[5])==1&&access("native-constructor-marker",F_OK)==0);CHECK(!dlclose(target));
        report_printf("NATIVE_FIXTURE_ORACLE PASS loaded=1 constructorRan=1\n");_exit(0);
    }
    CHECK(!strcmp(argv[3],"extra-lease")||!strcmp(argv[3],"at-exit-error")||!strcmp(argv[3],"normal")||!strcmp(argv[3],"time-invalid"));CHECK(!chdir(argv[2]));
    CHECK(dlopen("/usr/lib/libz.1.dylib",RTLD_NOW|RTLD_GLOBAL));
    CHECK(!rpgmr_signal_broker_install());workerResult=1;pthread_t thread;
    CHECK(!pthread_create(&thread,NULL,owner,argv));CHECK(!pthread_join(thread,NULL));CHECK(!workerResult);
    /* libc process exit/finalizers cannot attempt recovery of the quarantined
     * Ruby image; host-owned worker TSD has already retired its lease. */
    report_printf("CORE_CLEANUP_RESULT PASS processDiscarded=1 restoreGlobalCalls=0\n");_exit(0);
}
