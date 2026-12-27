/* Synthetic ABI3 VM image. Real host broker callbacks, no Ruby implementation. */
#include "binding.h"
#include "session-signal-domain.h"
#include "session-dynamic-loader.h"
#include <map>
#include <string>
#include <cstring>
#include <cerrno>
#include <cstdlib>
#include <fcntl.h>
#include <unistd.h>
#ifndef FIXTURE_VERSION
#error version required
#endif
#ifndef FIXTURE_ABI
#define FIXTURE_ABI 3
#endif
extern "C" void fixture_event(int,const char *);
extern "C" const char *fixture_case();
extern "C" const char *fixture_expected_zone();
extern "C" int fixture_host_resources_destroyed();
#define ASSERT(x) do {if(!(x)){fixture_event(FIXTURE_VERSION,"mock-contract-failure");_exit(125);}}while(0)
static void event(const char *s){fixture_event(FIXTURE_VERSION,s);}
static bool is(const char *s){return !strcmp(fixture_case(),s);}
static RPGMRSignalHostV1 signals;
static unsigned dynamicState,pending;
static bool environmentReady,timeReady,complete,entered,disarmed;
static void (*gcObserver)(double);
#if !defined(FIXTURE_MISSING_GC_OBSERVER)
#if defined(FIXTURE_HIDDEN_GC_OBSERVER)
#define GC_EXPORT __attribute__((visibility("hidden")))
#else
#define GC_EXPORT __attribute__((visibility("default")))
#endif
extern "C" GC_EXPORT void rpgmr_session_set_gc_observer(void (*observer)(double)) {
 ASSERT(observer && !gcObserver);gcObserver=observer;event("gc-observer-installed");
}
#endif
static int descriptors[3]={-1,-1,-1};
static std::map<std::string,std::string> environment;
__attribute__((constructor)) static void loaded(){event("image-load");}
__attribute__((destructor)) static void unloaded(){event("image-unload");}
static int dispatch(void *,int,siginfo_t *,void *){return 0;}
extern "C" unsigned rpgmr_session_abi_version(){return FIXTURE_ABI;}
extern "C" int rpgmr_session_dynamic_loader_initialize(const RPGMRDynamicLoaderHostV1 *h){
 ASSERT(!dynamicState&&h&&h->abi==1&&h->size==sizeof(*h)&&h->open&&h->error);
 event("dynamic-init");if(is("dynamic-failure")){errno=ENOMEM;return -1;}dynamicState=1;return 0;
}
extern "C" unsigned rpgmr_session_dynamic_loader_state(){return dynamicState;}
extern "C" int rpgmr_session_dynamic_loader_seal(){ASSERT(dynamicState==1);dynamicState=2;event("dynamic-seal");return 0;}
extern "C" int rpgmr_session_dynamic_loader_destroy(){ASSERT(dynamicState==1||dynamicState==2);dynamicState=3;event("dynamic-destroy");return 0;}
extern "C" int rpgmr_session_signals_initialize(const RPGMRSignalHostV1 *h){ASSERT(dynamicState==1&&h&&h->abi==1);signals=*h;event("signals-init");return 0;}
extern "C" int rpgmr_session_signals_enter(){ASSERT(!entered);int r=signals.bind(signals.token,dispatch,nullptr);if(!r){entered=true;event("signals-enter");}return r;}
extern "C" int rpgmr_session_signals_disarm(){if(!entered||signals.leases(signals.token)!=1||pending){errno=EBUSY;return -1;}disarmed=true;event("signals-disarm");return 0;}
extern "C" int rpgmr_session_signals_leave(){ASSERT(entered&&disarmed);int r=signals.unbind(signals.token);if(!r){entered=false;event("signals-leave");}return r;}
extern "C" int rpgmr_session_signals_finish(){ASSERT(!entered&&!pending&&!signals.leases(signals.token));event("signals-finish");return 0;}
extern "C" unsigned rpgmr_session_signals_pending_workers(){return pending;}
extern "C" int rpgmr_session_cleanup_complete(){return complete;}
extern "C" int rpgmr_session_environment_initialize(const char *const *entries,size_t count){
 ASSERT(entered&&dynamicState==1);event("environment-init");
 if(is("environment-failure")){errno=ENOMEM;return -1;}
 for(size_t i=0;i<count;++i){std::string e=entries[i];auto at=e.find('=');ASSERT(at!=std::string::npos);environment[e.substr(0,at)]=e.substr(at+1);}
 ASSERT(environment.size()==9&&environment["HOME"].front()=='/'&&environment["TMPDIR"].front()=='/');
 ASSERT(environment["RPGMR_NETWORK_POLICY"]=="certified_offline"&&environment["MKXPZ_CERTIFIED_RUNTIME_PROFILE"]=="fixture-owned-profile"&&environment["MKXPZ_AUDIO_OUTPUT_LIMITER"]=="1"&&environment["MKXPZ_AUDIO_SE_RESAMPLER"]=="bsinc24"&&environment["MKXPZ_AUDIO_DIAGNOSTICS"]=="1");
 environmentReady=true;return 0;
}
extern "C" void rpgmr_session_environment_destroy(){ASSERT(environmentReady);environmentReady=false;environment.clear();event("environment-destroy");}
extern "C" int rpgmr_session_stdio_initialize(const int *fds){
 ASSERT(environmentReady&&dynamicState==1);for(int i=0;i<3;++i){ASSERT(fds[i]>=3&&fcntl(fds[i],F_GETFD)>=0);descriptors[i]=fds[i];}ASSERT(descriptors[0]!=descriptors[1]&&descriptors[1]!=descriptors[2]&&descriptors[0]!=descriptors[2]);event("stdio-init");return 0;
}
extern "C" int rpgmr_session_stdio_destroy(){for(int &fd:descriptors){ASSERT(fd>=3);ASSERT(!close(fd));fd=-1;}event("stdio-destroy");return 0;}
extern "C" unsigned rpgmr_session_time_abi(){return 1;}
extern "C" int rpgmr_session_time_ready(){return timeReady;}
extern "C" int rpgmr_session_time_initialize(const char *zone,const char *locale){
 ASSERT(environmentReady&&dynamicState==1&&zone&&locale&&!strcmp(locale,"C")&&!strcmp(zone,fixture_expected_zone()));event("time-init");
 if(is("time-failure")){errno=EINVAL;return -1;}timeReady=true;return 0;
}
extern "C" int rpgmr_session_time_destroy(){ASSERT(timeReady);if(complete)ASSERT(fixture_host_resources_destroyed());timeReady=false;event("time-destroy");return 0;}
extern "C" void rpgmr_dispose_native_tls(){ASSERT(complete&&!pending&&disarmed&&fixture_host_resources_destroyed());event("dispose-tls");rpgmr_session_environment_destroy();}
static void execute(){
 ASSERT(dynamicState==2&&timeReady&&environmentReady&&entered);event("execute");
 ASSERT(gcObserver);gcObserver(2.5);event("gc-observer-called");
 const char out[]="out\0tail\n",err[]="private-error\n";ASSERT(write(descriptors[1],out,sizeof(out)-1)==sizeof(out)-1);ASSERT(write(descriptors[2],err,sizeof(err)-1)==sizeof(err)-1);
 if(is("cleanup-incomplete"))return;
 if(is("pending-worker")){pending=1;complete=true;return;}
 ASSERT(!rpgmr_session_signals_disarm());complete=true;event("cleanup-complete");
}
static void terminate(){event("terminate");}
static void reset(){event("reset");}
#define STR_(x) #x
#define STR(x) STR_(x)
static ScriptBinding binding={execute,terminate,reset,"private-loader-abi3-revision-" STR(FIXTURE_VERSION) "-owned-long-metadata","private-loader-abi3-fingerprint-" STR(FIXTURE_VERSION),"synthetic-only"};
extern "C" ScriptBinding *rpgmr_get_binding(){return &binding;}
