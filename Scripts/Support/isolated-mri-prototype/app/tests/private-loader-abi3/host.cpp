#include "binding.h"
#include "session-image.h"
#include "runtime-session-options.h"
#include <CoreFoundation/CoreFoundation.h>
#include <atomic>
#include <mutex>
#include <vector>
#include <map>
#include <string>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <dlfcn.h>
#include <fcntl.h>
#include <unistd.h>
#include <mach-o/dyld.h>
extern const char *rpgmrCopySessionMetadata(int);
extern bool rpgmrCanReuseSessionImage();
static int selected=MKXP_RUBY_18,resourcesDestroyed;
static std::string caseName,saveRoot,runtimeRoot,zone;
static std::mutex ledgerMutex;
static std::vector<std::pair<int,std::string>> events;
static std::map<std::string,std::string> diagnostics;
static RPGMRRuntimeSessionOptions options;
static std::atomic<unsigned> assertions{0};
static std::atomic<unsigned> gcObservations{0};
#define CHECK(x) do {++assertions;if(!(x)){fprintf(stderr,"FAIL line=%d %s\n",__LINE__,#x);_exit(126);}}while(0)
extern "C" MKXPRubyVersion mkxp_getActiveRubyVersion(){return static_cast<MKXPRubyVersion>(selected);}
extern "C" const char *mkxp_getUserDataDirectory(){return saveRoot.c_str();}
extern "C" const char *mkxp_getManagedConfigDir(){return runtimeRoot.c_str();}
RPGMRRuntimeSessionOptions mkxp_copyRuntimeSessionOptions(){return options;}
extern "C" const char *fixture_case(){return caseName.c_str();}
extern "C" const char *fixture_expected_zone(){return zone.c_str();}
extern "C" int fixture_host_resources_destroyed(){return resourcesDestroyed;}
extern "C" void fixture_event(int v,const char *s){std::lock_guard<std::mutex> lock(ledgerMutex);events.emplace_back(v,s);}
extern "C" void mkxp_recordRuntimeActivity(int kind,double milliseconds){
 CHECK(kind==1 && milliseconds==2.5);++gcObservations;
}
extern "C" void mkxp_debugLog(const char *tag,const char *file,const char *text){
 CHECK(tag&&file&&text&&strlen(text)<=4096);CHECK(!strcmp(file,"session-image.cpp"));
 std::lock_guard<std::mutex> lock(ledgerMutex);diagnostics[tag]+=text;
}
static int count(int v,const char *s){std::lock_guard<std::mutex> lock(ledgerMutex);int n=0;for(auto &e:events)if(e.first==v&&e.second==s)++n;return n;}
static int index(int v,const char *s){std::lock_guard<std::mutex> lock(ledgerMutex);for(size_t i=0;i<events.size();++i)if(events[i].first==v&&events[i].second==s)return static_cast<int>(i);return -1;}
static void before(int v,const char *a,const char *b){CHECK(index(v,a)>=0&&index(v,b)>index(v,a));}
static bool mapped(int v){char executable[4096];uint32_t size=sizeof executable;CHECK(!_NSGetExecutablePath(executable,&size));std::string path=executable;path.resize(path.find_last_of('/'));std::string name="RPGMRRuby"+std::to_string(v);path+="/Frameworks/"+name+".framework/"+name;void *h=dlopen(path.c_str(),RTLD_NOW|RTLD_NOLOAD);bool present=h;if(h)dlclose(h);bool listed=false;for(uint32_t i=0;i<_dyld_image_count();++i){const char *p=_dyld_get_image_name(i);if(p&&path==p)listed=true;}CHECK(present==listed);return present;}
static void runNormalCase(int version,bool pin){
 auto binding=rpgmrBeginSessionImage();CHECK(binding&&mapped(version));CHECK(!rpgmrBeginSessionImage()&&!rpgmrCanRestoreHostDirectory());
 if(pin){selected=MKXP_RUBY_31;CHECK(strlen(rpgmrCopySessionMetadata(0))==0&&!mkxp_get_script_binding_31()&&mapped(version)&&!mapped(31));}
 binding->execute();CHECK(gcObservations==1&&count(version,"gc-observer-called")==1);CHECK(rpgmrSessionCleanupComplete());CHECK(!count(version,"time-destroy")&&!count(version,"dispose-tls"));
 before(version,"image-load","gc-observer-installed");before(version,"gc-observer-installed","dynamic-init");
 resourcesDestroyed=1;fixture_event(version,"host-resources-destroy");CHECK(rpgmrReleaseSessionImage());CHECK(!mapped(version));
 CHECK(rpgmrCanRestoreHostDirectory()&&rpgmrCanReuseSessionImage()&&!rpgmrReleaseSessionImage());
 before(version,"dynamic-init","signals-init");before(version,"signals-enter","environment-init");before(version,"stdio-init","time-init");before(version,"time-init","dynamic-seal");before(version,"dynamic-seal","execute");before(version,"cleanup-complete","host-resources-destroy");before(version,"host-resources-destroy","time-destroy");before(version,"time-destroy","dispose-tls");before(version,"dispose-tls","signals-leave");before(version,"signals-finish","stdio-destroy");before(version,"stdio-destroy","dynamic-destroy");before(version,"dynamic-destroy","image-unload");
 CHECK(count(version,"dispose-tls")==1&&count(version,"stdio-destroy")==1&&count(version,"image-unload")==1);
 {std::lock_guard<std::mutex> lock(ledgerMutex);CHECK(diagnostics["RUBY_STDOUT"]=="out?tail\n"&&diagnostics["RUBY_STDERR"]=="private-error\n");}
}
int main(int argc,char **argv){
 CHECK(argc==4);caseName=argv[1];saveRoot=argv[2];runtimeRoot=argv[3];CHECK(saveRoot.front()=='/'&&runtimeRoot.front()=='/');
 options.certifiedProfile="fixture-owned-profile";options.certifiedOffline=true;options.audioOutputLimiter=true;options.audioEffectResampler="bsinc24";options.audioDiagnostics=true;
 CFTimeZoneRef tz=CFTimeZoneCopyDefault();CHECK(tz);char name[1024];CHECK(CFStringGetCString(CFTimeZoneGetName(tz),name,sizeof name,kCFStringEncodingUTF8));zone=name;CFRelease(tz);
 if(caseName=="startup-required"){CHECK(!rpgmrBeginSessionImage()&&!mapped(18)&&!count(18,"image-load"));}
 CHECK(rpgmrInitializeSessionHost()&&rpgmrInitializeSessionHost());
 if(caseName=="metadata-switch"){
  const char *p=rpgmrCopySessionMetadata(0);std::string owned=p;CHECK(owned.find("revision-18")!=std::string::npos&&mapped(18));selected=MKXP_RUBY_19;
  CHECK(std::string(rpgmrCopySessionMetadata(0)).find("revision-19")!=std::string::npos&&!mapped(18)&&mapped(19));CHECK(!count(18,"dispose-tls")&&!count(18,"dynamic-init"));
  rpgmrQuarantineSessionAfterNativeFailure();CHECK(!mapped(19)&&!count(19,"dispose-tls")&&owned.find("revision-18")!=std::string::npos&&rpgmrCanRestoreHostDirectory());
 }else if(caseName=="old-abi"||caseName=="missing-observer"||caseName=="hidden-observer"){
  CHECK(!strlen(rpgmrCopySessionMetadata(0))&&!mapped(18));CHECK(!rpgmrBeginSessionImage()&&!mapped(18));CHECK(!count(18,"dynamic-init")&&!count(18,"dispose-tls"));
  CHECK(!count(18,"gc-observer-installed")&&gcObservations==0);
 }else if(caseName=="dynamic-failure"||caseName=="environment-failure"||caseName=="time-failure"){
  CHECK(!rpgmrBeginSessionImage()&&!mapped(18));CHECK(!count(18,"execute")&&!count(18,"dispose-tls")&&rpgmrCanRestoreHostDirectory()&&rpgmrCanReuseSessionImage());
  if(caseName!="dynamic-failure")CHECK(count(18,"dynamic-destroy")==1&&count(18,"signals-leave")==1);
  if(caseName=="time-failure")CHECK(count(18,"stdio-destroy")==1);
 }else if(caseName=="cleanup-incomplete"||caseName=="pending-worker"||caseName=="native-quarantine"){
  auto binding=rpgmrBeginSessionImage();CHECK(binding);binding->execute();
  if(caseName=="native-quarantine")rpgmrQuarantineSessionAfterNativeFailure();
  CHECK(!rpgmrSessionCleanupComplete()&&!rpgmrReleaseSessionImage()&&mapped(18)&&!rpgmrCanRestoreHostDirectory()&&!rpgmrBeginSessionImage());
  CHECK(!resourcesDestroyed&&!count(18,"time-destroy")&&!count(18,"dispose-tls")&&!count(18,"environment-destroy")&&!count(18,"stdio-destroy")&&!count(18,"dynamic-destroy")&&!count(18,"image-unload"));
 }else{
  if(caseName=="normal19"||caseName=="pin-version")selected=MKXP_RUBY_19;
  if(caseName=="normal31")selected=MKXP_RUBY_31;
  runNormalCase(selected==MKXP_RUBY_18?18:selected==MKXP_RUBY_19?19:31,caseName=="pin-version");
 }
 printf("PASS %s assertions=%u mockMRI=1\n",caseName.c_str(),assertions.load());fflush(stdout);
 /* Quarantine intentionally retains image/streams. No global destructors can
  * pretend to have disposed a partial VM. Each case owns its CLI process. */
 _exit(0);
}
