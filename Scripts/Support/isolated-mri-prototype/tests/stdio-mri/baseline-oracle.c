/* Old MRI19 mode-conversion oracle, disposable child-owned STDIO only.
 * Not a STDIO-isolation or unload acceptance test. */
#include <stdio.h>
#include <stdarg.h>
#include <unistd.h>
static int report;
static int oracle_printf(const char *fmt,...) {va_list ap;va_start(ap,fmt);int n=vdprintf(report,fmt,ap);va_end(ap);return n;}
#define printf oracle_printf
#define main unused_legacy_oracle_main
#include "mri-fixture-host.c"
#undef printf
#undef main
int main(int argc,char **argv) {
    if(argc!=3)return 2;report=dup(1);if(report<3||chdir(argv[2]))return 126;
    const char *paths[]={"oracle-host-in","oracle-host-out","oracle-host-err"};
    for(int i=0;i<3;++i){int fd=open(paths[i],O_CREAT|O_TRUNC|O_RDWR,0600);if(fd<3||dup2(fd,i)!=i||close(fd))return 126;}
    if(setenv("RPGMR_ORACLE_ROOT",argv[2],1))return 126;
    HostScope scope;if(!snapshot(&scope))return 126;threadDumpEnabled=0;
    void *image=dlopen(argv[1],RTLD_NOW|RTLD_LOCAL);if(!image)return 126;
    API api;if(!bindAPI(image,&api))return 125;
    int(*envInit)(const char *const *,size_t)=dlsym(image,"rpgmr_session_environment_initialize");if(!envInit)return 125;
    size_t count=0;while(environ[count])++count;char **copy=calloc(count+1,sizeof(char *));if(!copy)return 126;
    for(size_t i=0;i<count;++i)if(!(copy[i]=strdup(environ[i])))return 126;
    int result=envInit((const char *const *)copy,count);for(size_t i=0;i<count;++i)free(copy[i]);free(copy);if(result)return 125;
    volatile uintptr_t stackStart=0;if(!initialize(&api,&stackStart))return 125;
    const char *code="begin; STDOUT.reopen(ENV.fetch('RPGMR_ORACLE_ROOT') + '/newpath', 'w+'); rescue Exception => e; STDERR.puts('BASELINE_EXCEPTION ' + e.class.to_s + ': ' + e.message.to_s); STDERR.flush; raise; end";
    int state=0;api.eval(code,&state);oracle_printf("BASELINE_REOPEN_STATE=%d\n",state);
    int cleanupResult=cleanupSession(&api,&scope,0,0);
    oracle_printf("BASELINE_CLEANUP=%d host_isolation_claim=0 unload_claim=0\n",cleanupResult);
    /* A failed libc freopen can close old host stdout in this OLD baseline.
     * All descriptors/files are ours. Exit the whole child, no unload claim. */
    _exit(state==6?0:1);
}
