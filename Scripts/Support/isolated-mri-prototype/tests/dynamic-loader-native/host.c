#include "session-dynamic-loader.h"
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
#define CHECK(x) do { if(!(x)) { fprintf(stderr,"FAIL line=%d expression=%s errno=%d\n",__LINE__,#x,errno);exit(1); } } while(0)
static void *(*imageOpen)(const char *,int);
static char *(*imageError)(void);
static int (*initialize)(const RPGMRDynamicLoaderHostV1 *),(*seal)(void),(*destroy)(void);
static unsigned (*state)(void);
static int fdCount(void) { int n=0;for(int i=0;i<512;i++)if(fcntl(i,F_GETFD)>=0)n++;return n; }
static void denied(const char *path,int mode) {
    errno=0;CHECK(!imageOpen(path,mode)&&errno==ENOTSUP);
    errno=ERANGE;char *e=imageError();CHECK(e&&strstr(e,"disabled")&&errno==ERANGE);
    CHECK(!imageError()&&errno==ERANGE);
}
typedef struct Worker {int bootstrap;pthread_mutex_t mutex;pthread_cond_t condition;int pending;int release;} Worker;
static void *worker(void *arg) {
    Worker *w=arg;
    denied("/usr/lib/libSystem.B.dylib",RTLD_NOW|RTLD_LOCAL);
    if(w->bootstrap) { errno=0;CHECK(seal()==-1&&errno==EPERM); }
    errno=0;CHECK(destroy()==-1&&errno==EPERM);
    errno=0;CHECK(!imageOpen(NULL,RTLD_NOW)&&errno==ENOTSUP);
    CHECK(!pthread_mutex_lock(&w->mutex));w->pending=1;CHECK(!pthread_cond_signal(&w->condition));
    while(!w->release)CHECK(!pthread_cond_wait(&w->condition,&w->mutex));
    CHECK(!pthread_mutex_unlock(&w->mutex));
    errno=EDOM;CHECK(imageError()!=NULL&&errno==EDOM);CHECK(!imageError()&&errno==EDOM);return NULL;
}
static void runWorker(int bootstrap,const char *hostMissing) {
    Worker w={.bootstrap=bootstrap,.mutex=PTHREAD_MUTEX_INITIALIZER,.condition=PTHREAD_COND_INITIALIZER};pthread_t id;
    (void)dlerror();CHECK(!dlopen(hostMissing,RTLD_NOW));
    CHECK(!pthread_create(&id,NULL,worker,&w));
    CHECK(!pthread_mutex_lock(&w.mutex));while(!w.pending)CHECK(!pthread_cond_wait(&w.condition,&w.mutex));
    /* MAIN's real libdl error is not cleared by the peer's private errors. */
    char *hostError=dlerror();CHECK(hostError&&strstr(hostError,hostMissing));CHECK(!dlerror());
    CHECK(!imageError()); /* Peer pending error must not become MAIN's error. */
    errno=0;CHECK(!imageOpen(NULL,RTLD_NOW)&&errno==ENOTSUP);
    CHECK(imageError()!=NULL);CHECK(!imageError());
    w.release=1;CHECK(!pthread_cond_signal(&w.condition));CHECK(!pthread_mutex_unlock(&w.mutex));
    CHECK(!pthread_join(id,NULL));CHECK(!pthread_cond_destroy(&w.condition));CHECK(!pthread_mutex_destroy(&w.mutex));
    printf("CASE %s-peer-isolation PASS pendingClearedOnce=1 hostMainErrorPreserved=1 joined=1\n",bootstrap?"bootstrap":"sealed");
}
int main(int argc,char **argv) {
    CHECK(argc==5);CHECK(!setenv("RPGMR_OWNED_LOADER_MARKER",argv[3],1));int before=fdCount();
    struct stat host[3];int flags[3];off_t offsets[3];for(int i=0;i<3;i++){CHECK(!fstat(i,&host[i]));flags[i]=fcntl(i,F_GETFL);offsets[i]=lseek(i,0,SEEK_CUR);}
    struct sigaction slots[NSIG];int valid[NSIG];for(int s=1;s<NSIG;s++)valid[s]=!sigaction(s,NULL,&slots[s]);
    void *image=dlopen(argv[1],RTLD_NOW|RTLD_LOCAL);CHECK(image);
#define LOAD(var,name) do { *(void **)(&var)=dlsym(image,name);CHECK(var); } while(0)
    LOAD(imageOpen,"fixture_open");LOAD(imageError,"fixture_error");LOAD(initialize,"rpgmr_session_dynamic_loader_initialize");LOAD(seal,"rpgmr_session_dynamic_loader_seal");LOAD(destroy,"rpgmr_session_dynamic_loader_destroy");LOAD(state,"rpgmr_session_dynamic_loader_state");
    CHECK(state()==0);errno=0;CHECK(!imageOpen(argv[2],RTLD_NOW)&&errno==ENXIO);errno=0;CHECK(imageError()!=NULL&&errno==ENXIO);CHECK(state()==0);puts("CASE preinit PASS");
    RPGMRDynamicLoaderHostV1 callbacks={.abi=1,.size=sizeof(callbacks),.open=dlopen,.error=dlerror};
    errno=0;CHECK(initialize(NULL)==-1&&errno==EINVAL&&state()==0);
    RPGMRDynamicLoaderHostV1 bad=callbacks;bad.open=NULL;errno=0;CHECK(initialize(&bad)==-1&&errno==EINVAL&&state()==0);
    bad=callbacks;bad.abi=0;errno=0;CHECK(initialize(&bad)==-1&&errno==EINVAL&&state()==0);
    CHECK(!initialize(&callbacks)&&state()==1);errno=0;CHECK(initialize(&callbacks)==-1&&errno==EALREADY);puts("CASE initialize-retry PASS");
    void *system=imageOpen("/usr/lib/libSystem.B.dylib",RTLD_NOW|RTLD_LOCAL);CHECK(system);
    pid_t(*pid)(void);*(void **)(&pid)=dlsym(system,"getpid");CHECK(pid&&pid()==getpid());CHECK(!dlclose(system));
    puts("CASE owner-bootstrap-system PASS dlsymUsable=1");
    denied(argv[2],RTLD_NOW|RTLD_LOCAL);CHECK(access(argv[3],F_OK)==-1&&errno==ENOENT);
    CHECK(!dlopen(argv[2],RTLD_NOW|RTLD_NOLOAD));(void)dlerror();
    denied("/usr/lib/libSystem.B.dylib",RTLD_NOW|RTLD_GLOBAL);denied("/usr/lib//libSystem.B.dylib",RTLD_NOW|RTLD_LOCAL);
    denied(NULL,RTLD_NOW);puts("CASE bootstrap-denied PASS otherImageNeverLoaded=1 globalDenied=1 literalPath=1");
    runWorker(1,argv[4]);CHECK(!seal()&&state()==2);errno=0;CHECK(seal()==-1&&errno==EALREADY);puts("CASE seal PASS");
    const char *paths[]={NULL,"/usr/lib/libSystem.B.dylib",argv[2],"/usr/lib//libSystem.B.dylib"};
    const int modes[]={RTLD_NOW|RTLD_LOCAL,RTLD_NOW|RTLD_NOLOAD,RTLD_NOW|RTLD_GLOBAL,0};
    for(unsigned p=0;p<sizeof(paths)/sizeof(paths[0]);p++)for(unsigned m=0;m<sizeof(modes)/sizeof(modes[0]);m++)denied(paths[p],modes[m]);
    puts("CASE sealed-denies PASS combinations=16");runWorker(0,argv[4]);
    void *other=dlopen(argv[2],RTLD_NOW|RTLD_LOCAL);CHECK(other);int(*probe)(void);*(void **)(&probe)=dlsym(other,"owned_probe");CHECK(probe&&probe()==77);
    int marker=open(argv[3],O_RDONLY);CHECK(marker>=3);char bytes[4];CHECK(read(marker,bytes,4)==4&&!memcmp(bytes,"HOST",4));CHECK(!close(marker));
    denied(argv[2],RTLD_NOW|RTLD_NOLOAD);CHECK(!dlclose(other));CHECK(!dlopen(argv[2],RTLD_NOW|RTLD_NOLOAD));(void)dlerror();
    puts("CASE host-libdl PASS hostCanLoad=1 privateNOLOADDenied=1");
    CHECK(!destroy()&&state()==3);errno=0;CHECK(destroy()==-1&&errno==ENXIO);CHECK(!dlclose(image));CHECK(!dlopen(argv[1],RTLD_NOW|RTLD_NOLOAD));(void)dlerror();
    CHECK(fdCount()==before);
    for(int i=0;i<3;i++){struct stat now;CHECK(!fstat(i,&now));CHECK(now.st_dev==host[i].st_dev&&now.st_ino==host[i].st_ino&&fcntl(i,F_GETFL)==flags[i]&&lseek(i,0,SEEK_CUR)==offsets[i]);}
    for(int s=1;s<NSIG;s++)if(valid[s]){struct sigaction now;CHECK(!sigaction(s,NULL,&now));CHECK(now.sa_flags==slots[s].sa_flags);if(now.sa_flags&SA_SIGINFO)CHECK(now.sa_sigaction==slots[s].sa_sigaction);else CHECK(now.sa_handler==slots[s].sa_handler);for(int n=1;n<NSIG;n++)CHECK(sigismember(&now.sa_mask,n)==sigismember(&slots[s].sa_mask,n));}
    puts("CASE destroy-unload PASS joinedPeers=2 NOLOAD=0 FD=preserved hostSTDIO=preserved kernelSlots=preserved");
    puts("DYNAMIC_LOADER_RESULT PASS cases=10");return 0;
}
