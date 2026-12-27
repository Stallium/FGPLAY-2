/* Synthetic ENV-only runner. Reuses the existing MRI lifecycle/resource
 * instrumentation; deliberately NEVER calls its process-ENV restoration. */
#define main legacy_isolation_fixture_main
#include "mri-fixture-host.c"
#undef main

typedef int (*EnvironmentInitialize)(const char *const *,size_t);
static int envInterleaved;
static char hostReplacement[5121];
static int environmentGate(const char *stage) {
    const char *value=getenv("RPGMR_ENV_REPLACED");
    int clean=value && !strcmp(value,envInterleaved?hostReplacement:"HOST0");
    value=getenv("RPGMR_ENV_HOST_DELETED");
    clean=clean && (envInterleaved?value==NULL:(value && !strcmp(value,"KEEP0")));
    value=getenv("RPGMR_ENV_HOST_NEW");
    clean=clean && (envInterleaved?(value && !strcmp(value,"CREATED1")):value==NULL);
    const char *absent[]={"GUEST_NEW","INPUT_COPY","MERGE","BLOCK_NEW","FINAL"};
    for(size_t i=0;i<sizeof(absent)/sizeof(absent[0]);++i) {
        char key[80];snprintf(key,sizeof(key),"RPGMR_ENV_%s",absent[i]);
        clean=clean && getenv(key)==NULL;
    }
    printf("HOST_ENV_GATE stage=%s clean=%d\n",stage,clean);
    return clean;
}
static void *hostEnvironmentWriter(void *unused) {
    (void)unused;
    for(int i=0;i<1024;++i)memcpy(hostReplacement+5*i,"HOST1",5);
    hostReplacement[5120]='\0';
    int failed=setenv("RPGMR_ENV_REPLACED",hostReplacement,1) ||
        setenv("RPGMR_ENV_HOST_NEW","CREATED1",1) || unsetenv("RPGMR_ENV_HOST_DELETED");
    return (void *)(uintptr_t)failed;
}
static int initializeEnvironment(void *image) {
    EnvironmentInitialize init=(EnvironmentInitialize)dlsym(image,"rpgmr_session_environment_initialize");
    if(!init) {fprintf(stderr,"Missing required image ENV initializer\n");return 0;}
    // This disposable test host has no unjoined ENV writers at capture. This
    // is not an implementation of production snapshot synchronization.
    size_t count=0;while(environ[count])++count;
    char **copy=calloc(count+1,sizeof(char *));if(!copy)return 0;
    for(size_t i=0;i<count;++i)if(!(copy[i]=strdup(environ[i])))exit(126);
    int result=init((const char *const *)copy,count);
    for(size_t i=0;i<count;++i){memset(copy[i],'!',strlen(copy[i]));free(copy[i]);}
    free(copy);
    printf("PRIVATE_ENV_INIT result=%d callerCopyReleased=1\n",result);
    return result==0;
}
static int checkedEval(API *api,const char *code,const char *stage) {
    int state=0;api->eval(code,&state);
    printf("ENV_EVAL stage=%s state=%d\n",stage,state);
    return !state && environmentGate(stage);
}

/* Test-only result metadata: copy the Ruby-generated, validated literal while
 * A is alive. No VALUE or pointer into A is carried through cleanup/unload. */
typedef uintptr_t (*EncodingProtect)(uintptr_t (*)(uintptr_t),uintptr_t,int *);
static char *(*encodingStringCStr)(uintptr_t *);
static char *encodingDefaultsLiteral;
static uintptr_t copyEncodingDefaults(uintptr_t value) {
    const char *literal=encodingStringCStr(&value);
    encodingDefaultsLiteral=strdup(literal);
    return 0;
}
static int encodingRun(API *api,void *image,int cycle) {
    int state=0;
    if(cycle==0) {
        EncodingProtect protect=(EncodingProtect)dlsym(image,"rb_protect");
        encodingStringCStr=(char *(*)(uintptr_t *))dlsym(image,"rb_string_value_cstr");
        if(!protect || !encodingStringCStr)return 0;
        uintptr_t value=api->eval("RPGMREncCapabilities.run('A','session').inspect",&state);
        if(!state)protect(copyEncodingDefaults,value,&state);
        if(!state && encodingDefaultsLiteral) {
            size_t length=strlen(encodingDefaultsLiteral);
            const char *allowed="[]\" ,-._ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789";
            if(length>255)return 0;
            for(size_t i=0;i<length;++i)if(!strchr(allowed,encodingDefaultsLiteral[i]))return 0;
            printf("ENC_HOST_DEFAULTS_COPIED=1 bytes=%zu\n",length);
        } else return 0;
    } else {
        if(!encodingDefaultsLiteral)return 0;
        char code[512];
        snprintf(code,sizeof(code),"RPGMREncCapabilities.run('B','session',%s)",encodingDefaultsLiteral);
        api->eval(code,&state);
    }
    printf("ENV_EVAL stage=encoding-%s state=%d\n",cycle?"B":"A",state);
    return !state && environmentGate(cycle?"encoding-B":"encoding-A");
}

int main(int argc,char **argv) {
    // LIB ROOT ENV_FIXTURE [REENTRY_FIXTURE SELECTOR] — never a game path.
    if(argc!=4 && argc!=6)return 2;
    const char *library=argv[1],*root=argv[2];
    setbuf(stdout,NULL);threadDumpEnabled=0;
    if(setenv("RPGMR_ENV_REPLACED","HOST0",1) || setenv("RPGMR_ENV_HOST_DELETED","KEEP0",1) ||
       unsetenv("RPGMR_ENV_HOST_NEW"))return 126;
    char *fixture=source(argv[3],0),*reentry=argc==6?source(argv[4],0):NULL;
    if(!fixture || (argc==6&&!reentry))return 126;
    HostScope scope; if(!snapshot(&scope))return 126;
    dlopen("/usr/lib/libz.1.dylib",RTLD_NOW|RTLD_GLOBAL);
    baselineResource=metrics("host-baseline",0);
    volatile uintptr_t stackStart=0;
    int failed=0;
    for(int cycle=0;cycle<2;++cycle) {
        void *image=dlopen(library,RTLD_NOW|RTLD_LOCAL);
        if(!image){fprintf(stderr,"%s\n",dlerror());return 126;}
        API api;
        if(!bindAPI(image,&api) || !initializeEnvironment(image) || !initialize(&api,&stackStart))return 125;
        if(!checkedEval(&api,fixture,"fixture-loaded"))failed=1;
        if(!failed && cycle==0) {
            if(!checkedEval(&api,"RPGMREnvFuture.capture_a","capture-A"))failed=1;
            if(!failed) {
                pthread_t writer;void *result=NULL;
                if(pthread_create(&writer,NULL,hostEnvironmentWriter,NULL) || pthread_join(writer,&result) || result)return 126;
                envInterleaved=1;
                if(!checkedEval(&api,"RPGMREnvFuture.check_a_interleave","interleave-A"))failed=1;
            }
            const char *steps[]={"assign","delete","fetch","enumeration","update","clear","replace","validation","retention"};
            for(size_t step=0;!failed && step<sizeof(steps)/sizeof(steps[0]);++step) {
                char code[128];snprintf(code,sizeof(code),"RPGMREnvFuture.step('%s')",steps[step]);
                if(!checkedEval(&api,code,steps[step]))failed=1;
            }
            if(!failed && reentry) {
                if(!checkedEval(&api,reentry,"encoding-loaded-A"))failed=1;
                if(!failed && !encodingRun(&api,image,0))failed=1;
            }
        } else if(!failed) {
            if(!checkedEval(&api,"RPGMREnvFuture.check_b","check-B"))failed=1;
            if(!failed && reentry) {
                if(!checkedEval(&api,reentry,"encoding-loaded-B"))failed=1;
                if(!failed && !encodingRun(&api,image,1))failed=1;
            }
        }
        if(!checkedEval(&api,"GC.start; GC.start","pre-cleanup-GC"))failed=1;
        if(!environmentGate("before-cleanup"))failed=1;
        // Existing helper restores ONLY signals when restoreHost=0, then
        // disposes TLS/zone. ENV host state must survive without restoration.
        int result=cleanupSession(&api,&scope,0,0);
        if(result || !environmentGate("after-dispose"))failed=1;
        if(fchdir(scope.cwd) || !restoreStdio(&scope))return 126;
        int unloaded=unload(image,library,0,cycle);
        if(unloaded)return unloaded;
        if(!environmentGate("after-unload"))failed=1;
        if(failed)break;
    }
    for(int fd=0;fd<3;++fd)close(scope.stdio[fd]);close(scope.cwd);
    for(size_t i=0;i<scope.envCount;++i)free(scope.environment[i]);free(scope.environment);
    free(fixture);free(reentry);free(encodingDefaultsLiteral);
    printf("ENV_RESULT %s pid=%d root=%s\n",failed?"FAIL":"PASS",getpid(),root);
    return failed?1:0;
}
