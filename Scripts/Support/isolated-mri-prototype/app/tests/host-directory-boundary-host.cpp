// Real methods are included from verbatim extraction; lifecycle APIs are explicit stubs.
#include "host-directory.h"
#include <atomic>
#include <cassert>
#include <cstdio>
#include <string>
#include <vector>
#include <limits.h>
#include <sys/stat.h>
#undef TARGET_OS_IPHONE // Select the iOS source branch, not the host platform.
#define TARGET_OS_IPHONE 1
static bool mainBranch=true,shutdownCompletes=true,vmCanRestore=true,quarantined=false;
static unsigned callbackCount=0,dispatchCount=0,loaderQueries=0;
static std::vector<std::string> events;
static std::string callbackCwd,hostPath,gamePath;
static bool callbackQuarantined=false;
static std::atomic<bool> s_rgssThreadQuiesced{false};
static std::string currentCwd() {char b[PATH_MAX];assert(getcwd(b,sizeof(b)));return b;}
class EngineHost {public:
 RPGMRHostDirectory hostDirectory_;
 bool resourcesShutdown_=false;
 void *rgssThread_=nullptr;
 void restoreHostDirectory() noexcept;
};
static int testMainThread() {return mainBranch?1:0;}
#define pthread_main_np testMainThread
static void *dispatch_get_main_queue() {return nullptr;}
static void dispatch_sync_f(void *,void *context,void (*fn)(void *)) {++dispatchCount;events.push_back("dispatch_stub");fn(context);}
static void shutdownEngineHostAndSDLOnMain(void *context) noexcept {
 events.push_back("host_SDL_shutdown_stub");
 auto *host=static_cast<EngineHost *>(context);
 // Simulates the observable completion flag only; does not shutdown real resources.
 if(shutdownCompletes)host->resourcesShutdown_=true;
}
static bool rpgmrCanRestoreHostDirectory() {++loaderQueries;return vmCanRestore;}
static void rpgmrQuarantineLauncher() {quarantined=true;events.push_back("quarantine");}
static void mkxp_setErrorMessage(const char *) {events.push_back("error_message");}
static void mkxp_setEngineTeardownCompleted() {
 ++callbackCount;callbackCwd=currentCwd();callbackQuarantined=quarantined;events.push_back("callback");
}
#include "boundary-methods.inc"
static bool containsBefore(const char *first,const char *second) {
 std::size_t a=events.size(),b=events.size();
 for(std::size_t i=0;i<events.size();++i){if(events[i]==first)a=i;if(events[i]==second)b=i;}
 return a<b && b<events.size();
}
int main(int argc,char **argv) {
 assert(argc==3);assert(!chdir(argv[2]));const auto root=currentCwd();hostPath=root+"/host";gamePath=root+"/A";
 assert(!mkdir(hostPath.c_str(),0700));assert(!mkdir(gamePath.c_str(),0700));assert(!chdir(hostPath.c_str()));
 const std::string name=argv[1];EngineHost host;
 if(name!="init-no-capture")assert(host.hostDirectory_.capture());
 assert(!chdir(gamePath.c_str()));
 if(name=="resources-not-shut")shutdownCompletes=false;
 else if(name=="rgss-active")host.rgssThread_=reinterpret_cast<void *>(1);
 else if(name=="vm-denied")vmCanRestore=false;
 else if(name=="fully-shutdown")mainBranch=false; // exercise dispatcher branch, explicitly stubbed
 else if(name!="init-no-capture")return 2;
 completeEngineHostTeardown(host);
 bool pass=callbackCount==1 && containsBefore("host_SDL_shutdown_stub","callback");
 if(name=="fully-shutdown")pass=pass && callbackCwd==hostPath && !callbackQuarantined && currentCwd()==hostPath && dispatchCount==1 && loaderQueries==1;
 else if(name=="init-no-capture")pass=pass && callbackCwd==gamePath && currentCwd()==gamePath && !callbackQuarantined;
 else pass=pass && callbackCwd==gamePath && currentCwd()==gamePath && callbackQuarantined && containsBefore("quarantine","callback");
 std::fprintf(stderr,"OBSERVED case=%s pass=%d callback_count=%u callback_host_cwd=%d callback_quarantined=%d final_host_cwd=%d dispatch_stub_count=%u loader_queries=%u\n",name.c_str(),pass?1:0,callbackCount,callbackCwd==hostPath?1:0,callbackQuarantined?1:0,currentCwd()==hostPath?1:0,dispatchCount,loaderQueries);
 for(const auto &event:events)std::fprintf(stderr,"EVENT %s\n",event.c_str());
 return pass?0:1;
}
