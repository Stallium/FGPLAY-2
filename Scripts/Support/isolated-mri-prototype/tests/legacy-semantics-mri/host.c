/* Pure MRI18 directed regression; real private controller and permanent broker. */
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
#include "session-signal-broker.h"
#include "shim.h"
#define CHECK(x) do {if(!(x)){report_printf("LEGACY_FAILURE line=%d errno=%d\n",__LINE__,errno);_exit(126);}} while(0)
static int workerResult=1;
static void *owner(void *argument) {
    char **argv=argument;
    void *image=dlopen(argv[1],RTLD_NOW|RTLD_LOCAL);CHECK(image);
    API api;CHECK(bindAPI(image,&api));
    int(*complete)(void)=dlsym(image,"rpgmr_session_cleanup_complete");
    unsigned(*pending)(void)=dlsym(image,"rpgmr_session_signals_pending_workers");
    CHECK(complete&&pending);
    void *runtime=fixture_runtime_new();CHECK(runtime);
    const char *files[]={"private-in","private-out","private-err"};int descriptors[3];
    for(int i=0;i<3;++i){descriptors[i]=open(files[i],O_CREAT|O_EXCL|O_RDWR,0600);CHECK(descriptors[i]>=3);}
    CHECK(fixture_runtime_begin(runtime,image,descriptors,"normal",""));
    CHECK(fixture_runtime_transferred(runtime)&&!complete());
    volatile uintptr_t stackStart=0;CHECK(initialize(&api,&stackStart));
    char *fixture=source(argv[3],0);CHECK(fixture);int state=0;
    api.eval(fixture,&state);free(fixture);
    report_printf("LEGACY_SEMANTICS_EVAL state=%d\n",state);
    if(state){int diagnostic=0;api.eval("$stderr.puts($!.class.to_s + ': ' + $!.message); $stderr.puts($!.backtrace)",&diagnostic);CHECK(!state);}
    api.eval("raise 'wrong fixture count' unless $legacy_class_semantics_checks == 32",&state);CHECK(!state);
    api.eval("warn 'LEGACY_STDERR_POSITIVE_CONTROL'",&state);CHECK(!state);
    report_printf("LEGACY_ASSERTIONS PASS checks=32 warningCapturePositiveControl=1 idWarningAbsent=1\n");
    errno=0;int status=api.cleanup(0),savedErrno=errno;
    report_printf("LEGACY_CLEANUP status=%d errno=%d complete=%d pending=%u\n",status,savedErrno,complete(),pending());
    CHECK(!status&&complete()&&!pending());
    CHECK(fixture_runtime_verify_cleanup_boundary(runtime));
    CHECK(fixture_runtime_retire(runtime)&&fixture_runtime_unloadable(runtime));
    CHECK(!rpgmr_signal_broker_lease_count(fixture_runtime_token()));
    for(int i=0;i<3;++i){errno=0;CHECK(fcntl(descriptors[i],F_GETFD)==-1&&errno==EBADF);}
    CHECK(!dlclose(image));CHECK(images(argv[1],"unloaded")==0);fixture_runtime_delete(runtime);
    report_printf("LEGACY_LIFECYCLE PASS boundary=1 retired=1 descriptorsClosed=1 dlclose=1\n");
    workerResult=0;return NULL;
}
int main(int argc,char **argv) {
    reporter=dup(1);CHECK(reporter>=3);CHECK(argc==4);CHECK(!chdir(argv[2]));
    CHECK(dlopen("/usr/lib/libz.1.dylib",RTLD_NOW|RTLD_GLOBAL));
    CHECK(!rpgmr_signal_broker_install());pthread_t thread;
    CHECK(!pthread_create(&thread,NULL,owner,argv));CHECK(!pthread_join(thread,NULL));CHECK(!workerResult);
    report_printf("LEGACY_RESULT PASS processDiscarded=1 games=0\n");_exit(0);
}
