/* Dedicated technical probe: native snapshot lifetime while one VM remains
 * alive. Games, devices and user paths are never inputs. */
#define main original_env_fixture_main
#include "../mri-fixture-host.c"
#undef main
int main(int argc,char **argv) {
    if(argc!=2)return 2;
    setbuf(stdout,NULL);threadDumpEnabled=0;
    setenv("RPGMR_ENV_REPLACED","HOST0",1);setenv("RPGMR_ENV_HOST_DELETED","KEEP0",1);
    unsetenv("RPGMR_ENV_HOST_NEW");
    HostScope scope;if(!snapshot(&scope))return 126;
    dlopen("/usr/lib/libz.1.dylib",RTLD_NOW|RTLD_GLOBAL);
    baselineResource=metrics("host-baseline",0);
    void *h=dlopen(argv[1],RTLD_NOW|RTLD_LOCAL);if(!h)return 126;
    size_t(*live)(void)=(size_t(*)(void))dlsym(h,"rpgmr_session_environment_read_count");
    int(*envInit)(const char *const *,size_t)=dlsym(h,"rpgmr_session_environment_initialize");
    const char *entries[]={"RPGMR_ENV_REPLACED=HOST0","RPGMR_ENV_HOST_DELETED=KEEP0"};
    if(!envInit || envInit(entries,2))return 125;
    API api;volatile uintptr_t start=0;
    if(!live||!bindAPI(h,&api)||!initialize(&api,&start))return 125;
    // Run all zero-retention normal cases BEFORE any longjmp. Conservative
    // roots from exceptions/break may survive GC; they cannot be attributed to
    // a later normal operation by an aggregate allocation count.
    const char *cases[]={
        "ENV.replace({'K'=>'V'*8192,'B'=>'2'}); 1000.times { ENV['K']; ENV.fetch('K'); ENV.to_hash; ENV.to_a; ENV.keys; ENV.values; ENV.inspect; ENV.select { true }; ENV.has_value?('2') }; nil",
        "ENV.replace({'K'=>'V'}); ENV.shift; ENV.empty?; ENV.clear; GC.start; GC.start; nil",
        "ENV.replace({'K'=>'V'*8192,'B'=>'2'}); 1000.times { begin; ENV.select { raise 'synthetic' }; rescue RuntimeError; end }; GC.start; GC.start; nil",
        "1000.times { ENV.select { break :finished } }; GC.start; GC.start; nil"
    };
    int failed=0;
    for(int i=0;i<4;++i) {
        int state=0;api.eval(cases[i],&state);
        size_t count=live();
        // Normal returns must free immediately. A conservative stack can retain
        // an unreachable owner after Ruby longjmp, but never grow per iteration.
        size_t ceiling=(i>=2)?4:0;
        int clean=!state&&count<=ceiling&&getenv("RPGMR_ENV_REPLACED")&&!strcmp(getenv("RPGMR_ENV_REPLACED"),"HOST0");
        printf("SNAPSHOT_GUARD case=%d live=%zu ceiling=%zu state=%d clean=%d\n",i,count,ceiling,state,clean);
        if(!clean){failed=1;break;}
    }
    int cleanup=cleanupSession(&api,&scope,0,0);
    printf("SNAPSHOT_GUARD_DISPOSE live=%zu cleanup=%d\n",live(),cleanup);
    if(live()!=0||cleanup)failed=1;
    if(fchdir(scope.cwd)||!restoreStdio(&scope))return 126;
    int result=unload(h,argv[1],0,0);if(result)return result;
    for(int fd=0;fd<3;++fd)close(scope.stdio[fd]);close(scope.cwd);
    for(size_t i=0;i<scope.envCount;++i)free(scope.environment[i]);free(scope.environment);
    printf("SNAPSHOT_GUARD_RESULT %s\n",failed?"FAIL":"PASS");return failed?1:0;
}
