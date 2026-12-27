/* Disposable fixture host only. Reload is an experiment, not production code.
 * Host scope restores OS state separately from Ruby VM image destruction. */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <dlfcn.h>
#include <fcntl.h>
#include <unistd.h>
#include <signal.h>
#include <errno.h>
#include <pthread.h>
#include <sys/stat.h>
#include <sys/resource.h>
#include <limits.h>
#include <malloc/malloc.h>
#include <mach/mach.h>
#include <mach/arm/thread_status.h>
#include <mach-o/dyld.h>
extern char **environ;

typedef struct {
    void (*init)(void);
    void (*stack)(volatile uintptr_t *);
    int (*cleanup)(int);
    uintptr_t (*eval)(const char *, int *);
    void (*sysinit)(int *, char ***);
    void *(*options)(int, char **);
    int (*exec_node)(void *);
    void (*legacy_ext)(void);
    void (*dispose_tls)(void);
    int (*syntax_get)(void);
    void (*syntax_set)(int);
} API;
typedef struct {
    char **environment;
    size_t envCount;
    int cwd, stdio[3], descriptorFlags[3], statusFlags[3];
    struct sigaction signals[NSIG];
    int signalValid[NSIG];
    stack_t alternateStack;
    sigset_t signalMask;
} HostScope;
typedef struct { unsigned int threads; int fds, tlsAvailable; unsigned long long rss; } Resource;
static Resource baselineResource;
static int threadDumpEnabled=1;
static void dumpThreads(const char *stage);
static int restore(const HostScope *scope);
static void environmentOwnership(const char *stage);
static int phase(const char *root, const char *name) {
    char path[8192]; snprintf(path, sizeof(path), "%s/phase.txt", root);
    FILE *f = fopen(path, "w"); if (!f) return 0;
    fputs(name, f); return fclose(f) == 0;
}
static char *source(const char *path, int wrapped) {
    FILE *f = fopen(path, "rb"); if (!f) return NULL;
    fseek(f, 0, SEEK_END); long length = ftell(f); rewind(f);
    if (length < 0 || length > 1024 * 1024) { fclose(f); return NULL; }
    const char *prefix = wrapped ? "Module.new.module_eval do\n" : "";
    const char *suffix = wrapped ? "\nend\n" : "\n";
    size_t total = strlen(prefix) + (size_t)length + strlen(suffix) + 1;
    char *text = malloc(total); if (!text) { fclose(f); return NULL; }
    strcpy(text, prefix);
    size_t got = fread(text + strlen(prefix), 1, (size_t)length, f); fclose(f);
    if (got != (size_t)length) { free(text); return NULL; }
    strcpy(text + strlen(prefix) + got, suffix); return text;
}
static int bindAPI(void *h, API *api) {
    api->init=dlsym(h,"ruby_init"); api->stack=dlsym(h,"ruby_init_stack");
    api->cleanup=dlsym(h,"ruby_cleanup"); api->eval=dlsym(h,"rb_eval_string_protect");
    api->sysinit=dlsym(h,"ruby_sysinit"); api->options=dlsym(h,"ruby_options");
    api->exec_node=dlsym(h,"ruby_exec_node");
    api->legacy_ext=dlsym(h,"Init_ext");
    api->dispose_tls=dlsym(h,"rpgmr_dispose_native_tls");
    api->syntax_get=dlsym(h,"rpgmr_syntax_next_eval_get");
    api->syntax_set=dlsym(h,"rpgmr_syntax_next_eval_set");
    return api->init && api->stack && api->cleanup && api->eval;
}
static int initialize(API *api, volatile uintptr_t *stackStart) {
    /* MRI mutates option argv. Fresh writable arrays/strings on EVERY init. */
    int argc = 1; char hostName[] = "rpgmr-isolation-fixture";
    char *hostArgs[] = {hostName, NULL}; char **argv=hostArgs;
    if (api->sysinit) api->sysinit(&argc, &argv);
    api->stack(stackStart); api->init();
    if(!api->exec_node && api->legacy_ext)api->legacy_ext();
    char noGems[]="--disable-gems", evalArg[]="-e", script[]="";
    char *setup[] = {hostName, noGems, evalArg, script, NULL};
    /* options performs Init_ext on modern Ruby. Never call it again ourselves. */
    if (api->exec_node && api->options && api->exec_node(api->options(4, setup))) return 0;
    return 1;
}
static void stdioMetadata(void) {
    for (int fd=1;fd<=2;++fd) {
        struct stat info; if (fstat(fd,&info)) exit(126);
        char key[80], value[80];
        snprintf(key,sizeof(key),"RPGMR_ISOLATION_%s_DEV",fd==1?"STDOUT":"STDERR");
        snprintf(value,sizeof(value),"%llu",(unsigned long long)info.st_dev); setenv(key,value,1);
        snprintf(key,sizeof(key),"RPGMR_ISOLATION_%s_INO",fd==1?"STDOUT":"STDERR");
        snprintf(value,sizeof(value),"%llu",(unsigned long long)info.st_ino); setenv(key,value,1);
    }
}
static int snapshot(HostScope *scope) {
    memset(scope,0,sizeof(*scope));
    scope->cwd = open(".",O_RDONLY); if (scope->cwd<0) return 0;
    while(environ[scope->envCount]) ++scope->envCount;
    scope->environment=calloc(scope->envCount+1,sizeof(char *)); if(!scope->environment)return 0;
    for(size_t i=0;i<scope->envCount;++i) {
        scope->environment[i]=strdup(environ[i]); if(!scope->environment[i])return 0;
    }
    for(int fd=0;fd<3;++fd) {
        scope->stdio[fd]=dup(fd); if(scope->stdio[fd]<0)return 0;
        scope->descriptorFlags[fd]=fcntl(fd,F_GETFD);
        scope->statusFlags[fd]=fcntl(fd,F_GETFL);
    }
    for(int sig=1;sig<NSIG;++sig)
        scope->signalValid[sig]=sigaction(sig,NULL,&scope->signals[sig])==0 && sig!=SIGKILL && sig!=SIGSTOP;
    if(sigaltstack(NULL,&scope->alternateStack) || pthread_sigmask(SIG_SETMASK,NULL,&scope->signalMask))return 0;
    return 1;
}
static int restoreStdio(const HostScope *scope) {
    fflush(NULL);
    for(int fd=0;fd<3;++fd)
        if(dup2(scope->stdio[fd],fd)<0 || fcntl(fd,F_SETFD,scope->descriptorFlags[fd])<0 ||
           fcntl(fd,F_SETFL,scope->statusFlags[fd])<0) {
            fprintf(stderr,"RESTORE_ERROR stage=stdio fd=%d savedFd=%d errno=%d\n",fd,scope->stdio[fd],errno);return 0;
        }
    clearerr(stdout); clearerr(stderr); return 1;
}
static int restoreSignals(const HostScope *scope) {
    for(int sig=1;sig<NSIG;++sig)
        if(scope->signalValid[sig] && sigaction(sig,&scope->signals[sig],NULL))return 0;
    return 1;
}
static int signalContextGate(const HostScope *scope,const char *stage) {
    stack_t current; sigset_t mask;
    if(sigaltstack(NULL,&current) || pthread_sigmask(SIG_SETMASK,NULL,&mask))return 0;
    int stackClean=(current.ss_flags&SS_DISABLE)==(scope->alternateStack.ss_flags&SS_DISABLE);
    if(!(scope->alternateStack.ss_flags&SS_DISABLE))
        stackClean=stackClean && current.ss_sp==scope->alternateStack.ss_sp && current.ss_size==scope->alternateStack.ss_size;
    int maskClean=1;
    for(int sig=1;sig<NSIG;++sig)if(sigismember(&mask,sig)!=sigismember(&scope->signalMask,sig)) {
        maskClean=0;printf("HOST_SIGNAL_MASK_DIFFERENCE stage=%s signal=%d expected=%d actual=%d\n",
            stage,sig,sigismember(&scope->signalMask,sig),sigismember(&mask,sig));
    }
    printf("HOST_SIGNAL_CONTEXT_GATE stage=%s clean=%d altstackClean=%d maskClean=%d currentDisabled=%d baselineDisabled=%d\n",
        stage,stackClean&&maskClean,stackClean,maskClean,!!(current.ss_flags&SS_DISABLE),!!(scope->alternateStack.ss_flags&SS_DISABLE));
    return stackClean&&maskClean;
}
static int restoreSignalContext(const HostScope *scope) {
    // A native fixture mutation makes mask restoration discriminating even
    // when this dialect happens to leave the main thread's mask unchanged.
    sigset_t mutation; sigemptyset(&mutation);sigaddset(&mutation,SIGUSR2);
    if(pthread_sigmask(SIG_BLOCK,&mutation,NULL))return 0;
    printf("HOST_SIGNAL_MASK_FIXTURE_MUTATED=1\n");
#ifndef RPGMR_ISOLATION_NEGATIVE_SIGNAL_RESTORE
    stack_t restoredStack=scope->alternateStack;
    // Darwin validates ss_size before SS_DISABLE (disabled snapshots report0).
    // The disabled stack has no active pointer/extent to preserve; supply the
    // minimum only for that syscall's validation, then assert disabled state.
    if((restoredStack.ss_flags&SS_DISABLE) && restoredStack.ss_size<MINSIGSTKSZ)
        restoredStack.ss_size=MINSIGSTKSZ;
    if(sigaltstack(&restoredStack,NULL)) {
        fprintf(stderr,"RESTORE_ERROR stage=altstack errno=%d flags=%d size=%zu\n",errno,scope->alternateStack.ss_flags,scope->alternateStack.ss_size);return 0;
    }
    int maskError=pthread_sigmask(SIG_SETMASK,&scope->signalMask,NULL);
    if(maskError){fprintf(stderr,"RESTORE_ERROR stage=signal-mask error=%d\n",maskError);return 0;}
#endif
    return signalContextGate(scope,"before-dispose");
}
static int cleanupSession(API *api,const HostScope *scope,int status,int restoreHost) {
    environmentOwnership("before-cleanup");
    dumpThreads("before-cleanup");
    int result=api->cleanup(status);
    /* Signal handlers can point into Ruby code. This safety restoration is
     * mandatory even in raw mode, before TLS disposal or image destruction;
     * ENV/cwd/stdio retain the selected mode's independent host-state policy. */
    if(!restoreSignals(scope))exit(126);
    printf("HOST_SIGNALS_RESTORED_BEFORE_TLS=1\n");
    // Main-thread signal context is host state too. Restore registration while
    // the image/allocator is still alive; no signal delivery is induced here.
    if(!restoreSignalContext(scope))exit(124);
    environmentOwnership("before-dispose");
    if(restoreHost) {
        // The Ruby allocator experiment may own process-global ENV storage.
        // Detach host state while that allocator is still alive.
        if(!restore(scope))exit(126);
        printf("HOST_SCOPE_RESTORED_BEFORE_DISPOSE=1\n");
        environmentOwnership("host-restored-before-dispose");
    }
    if(api->dispose_tls)api->dispose_tls();
    if(!signalContextGate(scope,"after-dispose"))exit(124);
    environmentOwnership("after-dispose");
    dumpThreads("after-hook");
    return result;
}
static int restore(const HostScope *scope) {
    /* Snapshot names before unsetenv invalidates the native environ array. */
    size_t count=0; while(environ[count]) ++count;
    char **current=calloc(count,sizeof(char *)); if(count && !current){fprintf(stderr,"RESTORE_ERROR stage=calloc errno=%d\n",errno);return 0;}
    for(size_t i=0;i<count;++i) { current[i]=strdup(environ[i]); if(!current[i]){fprintf(stderr,"RESTORE_ERROR stage=env-copy errno=%d\n",errno);return 0;} }
    for(size_t i=0;i<count;++i) {
        char *separator=strchr(current[i],'='); if(separator)*separator='\0';
        if(unsetenv(current[i])) {fprintf(stderr,"RESTORE_ERROR stage=unsetenv index=%zu length=%zu separator=%d firstByte=%u errno=%d\n",i,strlen(current[i]),separator!=NULL,(unsigned int)(unsigned char)current[i][0],errno);return 0;}
        free(current[i]);
    }
    free(current);
    for(size_t i=0;i<scope->envCount;++i) {
        char *entry=strdup(scope->environment[i]); if(!entry){fprintf(stderr,"RESTORE_ERROR stage=snapshot-copy errno=%d\n",errno);return 0;}
        char *separator=strchr(entry,'='); if(!separator){fprintf(stderr,"RESTORE_ERROR stage=snapshot-no-separator index=%zu\n",i);return 0;}
        *separator='\0'; int result=setenv(entry,separator+1,1); free(entry); if(result){fprintf(stderr,"RESTORE_ERROR stage=setenv index=%zu errno=%d\n",i,errno);return 0;}
    }
    if(fchdir(scope->cwd)){fprintf(stderr,"RESTORE_ERROR stage=cwd savedFd=%d errno=%d\n",scope->cwd,errno);return 0;}
    return restoreStdio(scope);
}
static Resource metrics(const char *stage, int cycle) {
    mach_task_basic_info_data_t info; mach_msg_type_number_t count=MACH_TASK_BASIC_INFO_COUNT;
    unsigned long long rss=0; if(task_info(mach_task_self(),MACH_TASK_BASIC_INFO,(task_info_t)&info,&count)==KERN_SUCCESS)rss=info.resident_size;
    thread_act_array_t threads=NULL; mach_msg_type_number_t threadCount=0;
    if(task_threads(mach_task_self(),&threads,&threadCount)==KERN_SUCCESS) {
        for(unsigned int i=0;i<threadCount;++i)mach_port_deallocate(mach_task_self(),threads[i]);
        vm_deallocate(mach_task_self(),(vm_address_t)threads,threadCount*sizeof(thread_act_t));
    }
    struct rlimit limit; int fdLimit=4096; if(!getrlimit(RLIMIT_NOFILE,&limit) && limit.rlim_cur<4096)fdLimit=(int)limit.rlim_cur;
    int descriptors=0; for(int fd=0;fd<fdLimit;++fd)if(fcntl(fd,F_GETFD)>=0)++descriptors;
    pthread_key_t keys[2048]; int available=0;
    while(available<2048 && !pthread_key_create(&keys[available],NULL))++available;
    for(int i=0;i<available;++i)pthread_key_delete(keys[i]);
    task_vm_info_data_t vmInfo; mach_msg_type_number_t vmCount=TASK_VM_INFO_COUNT;
    unsigned long long physical=0,virtualSize=info.virtual_size;
    if(task_info(mach_task_self(),TASK_VM_INFO,(task_info_t)&vmInfo,&vmCount)==KERN_SUCCESS) {
        physical=vmInfo.phys_footprint;virtualSize=vmInfo.virtual_size;
    }
    vm_address_t *zones=NULL; unsigned int zoneCount=0;
    unsigned long long mallocInUse=0,mallocAllocated=0,mallocBlocks=0;
    int zoneStatus=malloc_get_all_zones(mach_task_self(),NULL,&zones,&zoneCount);
    if(zoneStatus==KERN_SUCCESS)for(unsigned int i=0;i<zoneCount;++i) {
        malloc_statistics_t statistics; memset(&statistics,0,sizeof(statistics));
        malloc_zone_statistics((malloc_zone_t *)zones[i],&statistics);
        mallocInUse+=statistics.size_in_use;mallocAllocated+=statistics.size_allocated;
        mallocBlocks+=statistics.blocks_in_use;
    }
    printf("RESOURCE cycle=%d stage=%s rss=%llu threads=%u fds=%d fdScanLimit=%d tlsAvailable=%d tlsProbeCap=2048 physFootprint=%llu virtual=%llu mallocInUse=%llu mallocAllocated=%llu mallocBlocks=%llu mallocZones=%u mallocStatus=%d\n",cycle,stage,rss,threadCount,descriptors,fdLimit,available,physical,virtualSize,mallocInUse,mallocAllocated,mallocBlocks,zoneCount,zoneStatus);
    Resource result={threadCount,descriptors,available,rss}; return result;
}
static void dumpDescriptors(void) {
    for(int fd=0;fd<4096;++fd) {
        struct stat info; if(fstat(fd,&info))continue;
        char path[PATH_MAX]; const char *target=fcntl(fd,F_GETPATH,path)==0?path:"unavailable";
        const char *type=S_ISFIFO(info.st_mode)?"pipe":S_ISSOCK(info.st_mode)?"socket":
            S_ISREG(info.st_mode)?"file":S_ISDIR(info.st_mode)?"directory":
            S_ISCHR(info.st_mode)?"character":"unknown/kqueue";
        printf("FD_TARGET fd=%d type=%s device=%llu inode=%llu target=%s\n",fd,type,
            (unsigned long long)info.st_dev,(unsigned long long)info.st_ino,target);
    }
}
static void environmentOwnership(const char *stage) {
    malloc_zone_t *container=malloc_zone_from_ptr(environ);
    const char *containerName=container?malloc_get_zone_name(container):NULL;
    char names[16][128]; size_t zoneCounts[16]; memset(zoneCounts,0,sizeof(zoneCounts));
    size_t groups=0,entries=0; int unreadable=0;
    for(size_t i=0;i<2048;++i) {
        char *entry=NULL; vm_size_t got=0;
        if(vm_read_overwrite(mach_task_self(),(vm_address_t)&environ[i],sizeof(entry),(vm_address_t)&entry,&got)!=KERN_SUCCESS||got!=sizeof(entry)){unreadable=1;break;}
        if(!entry)break;
        malloc_zone_t *owner=malloc_zone_from_ptr(entry);
        const char *name=owner?malloc_get_zone_name(owner):NULL;
        if(!name)name=owner?"unnamed":"unowned";
        size_t group=0; while(group<groups && strcmp(names[group],name))++group;
        if(group==groups && groups<16){snprintf(names[group],sizeof(names[group]),"%s",name);++groups;}
        if(group<16)++zoneCounts[group]; ++entries;
    }
    printf("ENV_OWNER stage=%s containerZone=%s entries=%zu unreadable=%d\n",stage,containerName?containerName:(container?"unnamed":"unowned"),entries,unreadable);
    for(size_t i=0;i<groups;++i)printf("ENV_VALUE_OWNER stage=%s zone=%s count=%zu\n",stage,names[i],zoneCounts[i]);
}
static void describeAddress(const char *stage,unsigned int index,const char *kind,uintptr_t address) {
    Dl_info info; memset(&info,0,sizeof(info)); int found=dladdr((void *)address,&info);
    printf("THREAD_ADDRESS stage=%s thread=%u kind=%s address=0x%llx image=%s imageOffset=0x%llx symbol=%s\n",
        stage,index,kind,(unsigned long long)address,found&&info.dli_fname?info.dli_fname:"unresolved",
        (unsigned long long)(found?address-(uintptr_t)info.dli_fbase:0),
        found&&info.dli_sname?info.dli_sname:"unresolved");
}
static void dumpThreads(const char *stage) {
    if(!threadDumpEnabled)return;
    thread_act_array_t threads=NULL; mach_msg_type_number_t count=0;
    if(task_threads(mach_task_self(),&threads,&count)!=KERN_SUCCESS)return;
    thread_t main=pthread_mach_thread_np(pthread_self());
    printf("THREAD_SNAPSHOT stage=%s count=%u\n",stage,count);
    for(unsigned int i=0;i<count;++i) {
        printf("THREAD_ID stage=%s index=%u port=%u current=%d\n",stage,i,threads[i],threads[i]==main);
        arm_thread_state64_t state; mach_msg_type_number_t stateCount=ARM_THREAD_STATE64_COUNT;
        kern_return_t result=thread_get_state(threads[i],ARM_THREAD_STATE64,(thread_state_t)&state,&stateCount);
        if(result==KERN_SUCCESS) {
            describeAddress(stage,i,"PC",(uintptr_t)arm_thread_state64_get_pc(state));
            describeAddress(stage,i,"LR",(uintptr_t)arm_thread_state64_get_lr(state));
            uintptr_t frame=(uintptr_t)arm_thread_state64_get_fp(state);
            // Read our own task only, no suspension. A moving/unreadable frame
            // ends this bounded diagnostic rather than dereferencing pointers.
            for(int depth=0;depth<12 && frame && !(frame&15);++depth) {
                uintptr_t pair[2]; vm_size_t got=0;
                if(vm_read_overwrite(mach_task_self(),(vm_address_t)frame,sizeof(pair),(vm_address_t)pair,&got)!=KERN_SUCCESS||got!=sizeof(pair))break;
                char label[32]; snprintf(label,sizeof(label),"frame%d",depth);
                describeAddress(stage,i,label,pair[1]);
                if(pair[0]<=frame || pair[0]-frame>1024*1024)break;
                frame=pair[0];
            }
        } else printf("THREAD_STATE_ERROR stage=%s thread=%u code=%d\n",stage,i,result);
        mach_port_deallocate(mach_task_self(),threads[i]);
    }
    vm_deallocate(mach_task_self(),(vm_address_t)threads,count*sizeof(thread_act_t));
}
typedef struct { int (*get)(void); void (*set)(int); int passed; } TLSWorker;
static void *tlsWorker(void *context) {
    TLSWorker *worker=context;
    worker->passed=worker->get()==0;
    worker->set(-19); worker->passed=worker->passed && worker->get()==-19;
    return NULL;
}
static int stressTLS(API *api,int cycle) {
    if(!api->syntax_get || !api->syntax_set){printf("TLS_STRESS cycle=%d supported=0\n",cycle);return 1;}
    int baseline=api->syntax_get(); api->syntax_set(41);
    TLSWorker worker={api->syntax_get,api->syntax_set,0}; pthread_t thread;
    if(pthread_create(&thread,NULL,tlsWorker,&worker))return 0;
    if(pthread_join(thread,NULL))return 0;
    int mainValue=api->syntax_get();
    printf("TLS_STRESS cycle=%d supported=1 entry=%d main=%d workerClean=%d\n",cycle,baseline,mainValue,worker.passed);
    return baseline==0 && mainValue==41 && worker.passed;
}
static int images(const char *library, const char *stage) {
    char expected[PATH_MAX]; if(!realpath(library,expected))return -1;
    int own=0,foreign=0;
    for(uint32_t i=0;i<_dyld_image_count();++i) {
        const char *name=_dyld_get_image_name(i); char canonical[PATH_MAX];
        if(!name)continue;
        const char *identity=realpath(name,canonical)?canonical:name;
        if(strcmp(identity,expected) && !strstr(name,"libruby"))continue;
        printf("DYLD_IMAGE stage=%s path=%s\n",stage,identity);
        if(!strcmp(identity,expected))++own; else ++foreign;
    }
    printf("DYLD_COUNTS stage=%s own=%d foreignRuby=%d\n",stage,own,foreign);
    return own+foreign;
}
static int unload(void *h,const char *library,int restoreScope,int cycle) {
    Resource end=metrics("after-cleanup-before-unload",cycle);
    if(end.threads>baselineResource.threads) {
        dumpThreads("after-hook-0ms");
        usleep(100000);
        end=metrics("after-hook-100ms",cycle); dumpThreads("after-hook-100ms");
        // Allow up to one second for an epilogue to finish. This never waives
        // the strict gate; an extra native thread still prevents dlclose.
        for(int poll=0;poll<9 && end.threads>baselineResource.threads;++poll) {
            usleep(100000); end=metrics("after-hook-poll",cycle);
        }
        if(end.threads>baselineResource.threads)dumpThreads("after-hook-1000ms");
    }
    /* A successfully unloaded image does not prove its native threads stopped.
     * Future experiments must refuse dlclose when OS resources remain alive. */
    int clean=end.threads==baselineResource.threads && end.fds==baselineResource.fds &&
        end.tlsAvailable==baselineResource.tlsAvailable;
    printf("RESOURCE_GATE cycle=%d clean=%d threadsDelta=%d fdsDelta=%d tlsLost=%d\n",cycle,clean,
        (int)end.threads-(int)baselineResource.threads,end.fds-baselineResource.fds,
        baselineResource.tlsAvailable-end.tlsAvailable);
    if(!clean) {
        dumpDescriptors();
        return 124; /* disposable process exits; no code image is unloaded */
    }
    int closed=dlclose(h);
    /* Never call an old Ruby function pointer after dlclose. */
    void *existing=dlopen(library,RTLD_NOLOAD|RTLD_NOW|RTLD_GLOBAL);
    int loaded=existing!=NULL; if(existing)dlclose(existing);
    int remaining=images(library,"after-dlclose");
    printf("UNLOAD cycle=%d dlclose=%d noLoad=%d rubyImages=%d\n",cycle,closed,loaded,remaining);
    metrics("unloaded",cycle);
    // A scoped session already restored ENV/cwd/stdio before allocator disposal.
    metrics(restoreScope?"host-restored":"host-raw",cycle);
    return closed==0 && !loaded && remaining==0 ? 0 : 123;
}
static int runFixture(int argc,char **argv) {
    if(argc!=6)return 2; /* LIB MODE ROOT A B */
    setbuf(stdout,NULL);
    const char *library=argv[1],*mode=argv[2],*root=argv[3];
    const char *dumpSetting=getenv("RPGMR_ISOLATION_DUMP_THREADS");
    threadDumpEnabled=!dumpSetting||strcmp(dumpSetting,"0");
    printf("HOST_PID=%d THREAD_DUMP_ENABLED=%d\n",getpid(),threadDumpEnabled);
    int onlyA=!strcmp(mode,"single-a"),onlyB=!strcmp(mode,"single-b");
    int reload=!strcmp(mode,"reload-raw")||!strcmp(mode,"reload-host-scope");
    int hostScope=!strcmp(mode,"reload-host-scope");
    if(!onlyA&&!onlyB&&!reload&&strcmp(mode,"shared")&&strcmp(mode,"new-module"))return 2;
    char *a=source(argv[4],!strcmp(mode,"new-module")),*b=source(argv[5],!strcmp(mode,"new-module"));
    if(!a||!b)return 126;
    char baseline[8192]; snprintf(baseline,sizeof(baseline),"%s/baseline",root);
    if(chdir(baseline))return 126;
    stack_t originalStack; void *fixtureStack=NULL;
    if(sigaltstack(NULL,&originalStack))return 126;
    if(getenv("RPGMR_ISOLATION_HOST_ALTSTACK")) {
        fixtureStack=malloc(SIGSTKSZ*4);if(!fixtureStack)return 126;
        stack_t installed={fixtureStack,SIGSTKSZ*4,0};
        if(sigaltstack(&installed,NULL))return 126;
        printf("HOST_ALTSTACK_FIXTURE_ENABLED=1\n");
    }
    stdioMetadata(); HostScope scope; if(!snapshot(&scope))return 126;
    dlopen("/usr/lib/libz.1.dylib",RTLD_NOW|RTLD_GLOBAL);
    volatile uintptr_t stackStart=0; int overall=0;
    const char *cyclesString=getenv("RPGMR_ISOLATION_SESSION_CYCLES");
    int cycles=reload&&cyclesString?atoi(cyclesString):1; if(cycles<1||cycles>100)return 2;
    baselineResource=metrics("host-baseline",0);
    dumpThreads("host-baseline");
    dumpDescriptors();
    for(int cycle=0;cycle<cycles;++cycle) {
        printf("CYCLE_BEGIN=%d\n",cycle);
        if(!signalContextGate(&scope,"before-A-init"))return 124;
        void *h=dlopen(library,RTLD_NOW|RTLD_GLOBAL); if(!h){fprintf(stderr,"%s\n",dlerror());return 126;}
        API api; if(!bindAPI(h,&api)||!initialize(&api,&stackStart))return 125;
        if(api.syntax_get && api.syntax_get()!=0)return 122;
        images(library,"after-init"); int state=0;
        if(!onlyB) {
            if(!phase(root,"A_RUNNING"))return 126;
            api.eval(a,&state); printf("A_EXCEPTION=%d\n",state); metrics("A-running",cycle);
            if(!phase(root,"A_TEARDOWN"))return 126;
            if(state||onlyA) {
                // ruby_cleanup accepts MRI tag state, not the host exit code.
                int status=cleanupSession(&api,&scope,state,hostScope); if(!restoreStdio(&scope))return 126;
                printf("HOST_CLEANUP=%d\n",status); return state?3:status;
            }
            if(reload) {
                if(!stressTLS(&api,cycle))return 122;
                int status=cleanupSession(&api,&scope,0,hostScope); printf("A_CLEANUP=%d\n",status);
                int result=unload(h,library,hostScope,cycle); if(result)return result;
                if(getenv("RPGMR_ISOLATION_STOP_AFTER_FIRST_VM")) {
                    printf("HOST_DIAGNOSTIC_STOP_AFTER_FIRST_VM=1\n");goto hostFinish;
                }
                if(!signalContextGate(&scope,"before-B-init"))return 124;
                h=dlopen(library,RTLD_NOW|RTLD_GLOBAL); if(!h)return 126;
                if(!bindAPI(h,&api)||!initialize(&api,&stackStart))return 125;
                if(api.syntax_get && api.syntax_get()!=0)return 122;
                images(library,"B-init");
            }
        }
        if(!phase(root,"B_RUNNING"))return 126;
        api.eval(b,&state); printf("B_EXCEPTION=%d\n",state); metrics("B-complete",cycle);
        if(!phase(root,"B_TEARDOWN"))return 126;
        if(reload && !stressTLS(&api,cycle))return 122;
        int status=cleanupSession(&api,&scope,state,hostScope); printf("B_CLEANUP=%d\n",status);
        if(state)overall=4;
        if(reload) {int result=unload(h,library,hostScope,cycle);if(result)return result;}
        if(!restoreStdio(&scope))return 126;
        printf("CYCLE_END=%d\n",cycle);
    }
    if(hostScope) {
        /* Complete the final B->A boundary: N iterations prove N A->B->A
         * cycles, not just a sequence ending at the last B. */
        if(!signalContextGate(&scope,"before-final-A-init"))return 124;
        void *h=dlopen(library,RTLD_NOW|RTLD_GLOBAL); if(!h)return 126;
        API api; if(!bindAPI(h,&api)||!initialize(&api,&stackStart))return 125;
        if(api.syntax_get && api.syntax_get()!=0)return 122;
        int state=0; if(!phase(root,"A_RUNNING"))return 126;
        api.eval(a,&state); if(!phase(root,"A_TEARDOWN"))return 126;
        if(!stressTLS(&api,cycles))return 122;
        int status=cleanupSession(&api,&scope,state,1);
        printf("FINAL_A_EXCEPTION=%d CLEANUP=%d\n",state,status);
        int result=unload(h,library,1,cycles);if(result)return result;
        if(state)return 3;
    }
hostFinish:
    /* Snapshot-owned descriptors are host overhead, not a leaked Ruby fd. */
    for(int fd=0;fd<3;++fd)close(scope.stdio[fd]); close(scope.cwd);
    for(size_t i=0;i<scope.envCount;++i)free(scope.environment[i]); free(scope.environment);
    free(a);free(b);
    if(fixtureStack) {
        if((originalStack.ss_flags&SS_DISABLE) && originalStack.ss_size<MINSIGSTKSZ)originalStack.ss_size=MINSIGSTKSZ;
        if(sigaltstack(&originalStack,NULL))return 126;
        free(fixtureStack);
    }
    metrics("host-end",cycles);
    const char *holdSetting=getenv("RPGMR_ISOLATION_HOLD_SECONDS");
    int holdSeconds=holdSetting?atoi(holdSetting):0;
    if(holdSeconds<0||holdSeconds>30)return 2;
    if(holdSeconds) {
        char pidFile[8192];snprintf(pidFile,sizeof(pidFile),"%s/host-pid.txt",root);
        FILE *pidOutput=fopen(pidFile,"w");if(!pidOutput)return 126;
        fprintf(pidOutput,"%d\n",getpid());fclose(pidOutput);
        printf("HOST_HOLD_BEGIN pid=%d seconds=%d\n",getpid(),holdSeconds);
        sleep(holdSeconds);metrics("host-after-hold",cycles);
    }
    return overall;
}
typedef struct {int argc;char **argv;int result;} WorkerInvocation;
static void *fixtureWorker(void *argument) {
    WorkerInvocation *invocation=argument;
    invocation->result=runFixture(invocation->argc,invocation->argv);
    return NULL;
}
int main(int argc,char **argv) {
    if(!getenv("RPGMR_ISOLATION_NATIVE_WORKER"))return runFixture(argc,argv);
    setbuf(stdout,NULL);
    HostScope mainSignalScope;memset(&mainSignalScope,0,sizeof(mainSignalScope));
    if(sigaltstack(NULL,&mainSignalScope.alternateStack) ||
       pthread_sigmask(SIG_SETMASK,NULL,&mainSignalScope.signalMask))return 126;
    Resource before=metrics("host-before-native-worker",0);
    WorkerInvocation invocation={argc,argv,126};pthread_t worker;
    int error=pthread_create(&worker,NULL,fixtureWorker,&invocation);
    if(error){fprintf(stderr,"NATIVE_WORKER_ERROR stage=create error=%d\n",error);return 126;}
    error=pthread_join(worker,NULL);
    if(error){fprintf(stderr,"NATIVE_WORKER_ERROR stage=join error=%d\n",error);return 126;}
    Resource after=metrics("host-after-native-worker-join",0);
    for(int poll=0;poll<10 && after.threads>before.threads;++poll) {
        // pthread_join may return while the kernel retires the dead thread's
        // Mach port. Observe up to1s, retaining the exact final gate.
        usleep(100000);after=metrics("host-after-native-worker-poll",0);
    }
    int clean=after.threads==before.threads && after.tlsAvailable==before.tlsAvailable &&
        signalContextGate(&mainSignalScope,"host-main-after-worker-join");
    printf("HOST_NATIVE_WORKER_JOIN clean=%d result=%d threadsDelta=%d tlsLost=%d\n",
        clean,invocation.result,(int)after.threads-(int)before.threads,before.tlsAvailable-after.tlsAvailable);
    return clean?invocation.result:124;
}
