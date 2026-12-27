#include <cassert>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <new>
#include <stdexcept>
#include <string>
#include <vector>
#include "exception.h"
#include "memory_budget.h"
namespace fixture {
static std::string stage,kind;
static bool fired=false,privateTeardown=false;
static int ibo=0,state=0,priv=0,font=0,fontPriv=0,members=0,resets=0;
static std::vector<std::string> events;
[[noreturn]] void fail(const char *m){std::fprintf(stderr,"ASSERT %s\n",m);std::_Exit(2);}
void check(bool v,const char *m){if(!v)fail(m);}
void hit(const char *name){
 if(stage!=name||fired)return;fired=true;
 if(kind=="engine")throw Exception(Exception::MKXPError,"fault@%s",name);
 if(kind=="bad_alloc")throw std::bad_alloc();
 if(kind=="unknown")throw 777;
 throw std::runtime_error(std::string("fault@")+name);
}
void *allocate(size_t n,const char *name,int &count){hit(name);void *p=std::malloc(n);if(!p)throw std::bad_alloc();++count;return p;}
void release(void *p,int &count){if(p){--count;std::free(p);}}
void clean(){check(!ibo&&!state&&!priv&&!font&&!fontPriv&&!members,"owners remain after fini/failure");}
void duringPrivateTeardown();
}
struct Config {int rgssVersion=1;bool allowSymlinks=false;std::vector<std::string> patches;};
struct SDL_Window {};struct Scene {};struct EventThread {};
struct RGSSThreadData {SDL_Window *window=nullptr;const char *argv0="synthetic";EventThread *ethread;bool rqTerm=false;Config config;};
struct Member {
 Member(){++fixture::members;}
 ~Member(){if(fixture::privateTeardown)fixture::duringPrivateTeardown();--fixture::members;}
};
struct FileSystem:Member {FileSystem(const char*,bool){}};
struct SharedMidiState:Member {SharedMidiState(Config&){}};
struct Graphics:Member {explicit Graphics(RGSSThreadData*){}Scene *getScreen();};
struct Input:Member {explicit Input(RGSSThreadData&){}};
struct Audio:Member {explicit Audio(RGSSThreadData&){}};
struct GLState:Member {explicit GLState(Config&){}};
struct ShaderSet:Member {};struct TexPool:Member {explicit TexPool(uint32_t bytes=1){fixture::check(bytes>0,"texture budget");}};struct Quad:Member {};
struct SharedFontState:Member {explicit SharedFontState(Config&){fixture::hit("private-member-constructor");}};
struct Shader {static std::string &commonHeader(){static std::string h;return h;}};
struct GLMeta {static void resetBlitDimensions(){++fixture::resets;}};
struct TEX {struct ID {unsigned value=0;};static void del(ID){fixture::privateTeardown=true;fixture::events.push_back("private");fixture::duringPrivateTeardown();}};
struct TEXFBO {static uint64_t liveBytes;static int currentGeneration;static void fini(TEXFBO&){fixture::duringPrivateTeardown();}};int TEXFBO::currentGeneration=0;uint64_t TEXFBO::liveBytes=0;
struct GlobalIBO {
 static void *operator new(size_t n){return fixture::allocate(n,"newGlobalIBO",fixture::ibo);}
 static void operator delete(void *p)noexcept{fixture::release(p,fixture::ibo);}
 void ensureSize(int n){fixture::check(n==1,"IBO startup size");fixture::hit("ensureSize");}
 ~GlobalIBO();
};
struct FontPrivate;
struct Font {
 FontPrivate *p;
 static void *operator new(size_t n){return fixture::allocate(n,"newFont",fixture::font);}
 static void operator delete(void *p)noexcept{fixture::release(p,fixture::font);}
 Font(const std::vector<std::string> *names=nullptr,int size=0);~Font();
 void setName(const std::vector<std::string>&);
 static void initDefaults(const SharedFontState&);
};
struct SharedStatePrivate;
struct SharedState {
 static SharedState *instance;static int rgssVersion;SharedStatePrivate *p;
 static void *operator new(size_t n){return fixture::allocate(n,"newSharedState",fixture::state);}
 static void operator delete(void *p)noexcept{fixture::release(p,fixture::state);}
 explicit SharedState(RGSSThreadData*);~SharedState();static void initInstance(RGSSThreadData*);static void finiInstance();
};
#include "globals.inc"
struct SharedStatePrivate {
#include "private-members.inc"
 static void *operator new(size_t n){return fixture::allocate(n,"newPrivate",fixture::priv);}
 static void operator delete(void *p)noexcept{fixture::privateTeardown=false;fixture::release(p,fixture::priv);}
#include "private-ctor.inc"
#include "private-dtor.inc"
 // EXPLICIT seam: filesystem/GL/audio work of real Private::init is not executed.
 void init(RGSSThreadData*){fixture::check(screen==nullptr&&defaultFont==nullptr,"private default fields initialized null");fixture::check(SharedState::instance&&fixture::ibo==1,"state/IBO published before private init");fixture::hit("private-init");}
};
struct Name {
 std::string value;
 Name &operator=(const std::string &s){fixture::hit("font-default-assignment");value=s;return *this;}
};
static FontPrivate *publishedDefault=nullptr;
struct FontPrivate {
 static int defaultSize;static std::string defaultName;int size;Name name;
 static void *operator new(size_t n){return fixture::allocate(n,"newFontPrivate",fixture::fontPriv);}
 static void operator delete(void *p)noexcept{fixture::release(p,fixture::fontPriv);}
 explicit FontPrivate(int s):size(s){}
 ~FontPrivate(){
  if(this==publishedDefault){fixture::check(!SharedState::instance&&!fixture::priv&&!fixture::state&&fixture::ibo==1,"font must follow state and precede IBO");publishedDefault=nullptr;fixture::events.push_back("font");}
 }
};int FontPrivate::defaultSize=22;std::string FontPrivate::defaultName="Fixture default";
#include "font-ctor.inc"
#include "font-dtor.inc"
void Font::setName(const std::vector<std::string>&names){fixture::hit("font-lookup");p->name.value=names.empty()?"":names.front();}
void Font::initDefaults(const SharedFontState&){fixture::check(SharedState::instance&&fixture::ibo==1,"Font defaults require state/IBO");fixture::hit("FontinitDefaults");}
Scene *Graphics::getScreen(){fixture::check(SharedState::instance->p->screen==nullptr,"screen is null before getScreen");fixture::hit("getScreen");static Scene scene;return &scene;}
void fixture::duringPrivateTeardown(){
 check(SharedState::instance!=nullptr&&ibo==1,"singleton and IBO alive through member disposal");
 if(SharedState::instance->p->defaultFont)check(font==1&&fontPriv==1,"defaultFont alive through member disposal");
}
GlobalIBO::~GlobalIBO(){fixture::check(!SharedState::instance&&!fixture::state&&!fixture::priv&&!fixture::font&&!fixture::fontPriv,"IBO must be released last");fixture::events.push_back("ibo");}
#include "state-ctor.inc"
#include "state-dtor.inc"
#include "init.inc"
#include "fini.inc"
static void init(RGSSThreadData *td){SharedState::initInstance(td);fixture::check(SharedState::instance&&_globalIBO,"singleton published");fixture::check(SharedState::instance->p->screen&&SharedState::instance->p->defaultFont,"ready fields");publishedDefault=SharedState::instance->p->defaultFont->p;}
static void finish(){SharedState::finiInstance();fixture::check(!SharedState::instance&&!_globalIBO,"null after fini");fixture::clean();}
static void order(){auto &e=fixture::events;fixture::check(e.size()>=3,"disposal events missing");size_t n=e.size();fixture::check(e[n-3]=="private"&&e[n-2]=="font"&&e[n-1]=="ibo","state-font-IBO ordering");}
static bool matchingException(const std::string &expected,const std::string &location,RGSSThreadData *td,bool fontLookup=false){
 try{if(fontLookup){std::vector<std::string>names{"lookup"};Font *extra=new Font(&names);delete extra;}else{SharedState::initInstance(td);}}catch(const Exception&e){return expected=="engine"&&e.msg.find("fault@"+location)!=std::string::npos;}catch(const std::bad_alloc&){return expected=="bad_alloc";}catch(const std::runtime_error&e){return expected=="std"&&std::string(e.what())=="fault@"+location;}catch(int e){return expected=="unknown"&&e==777;}catch(...){return false;}return false;
}
int main(int argc,char **argv){
 if(argc!=2)return 64;std::string name=argv[1];EventThread eth;RGSSThreadData td;td.ethread=&eth;
 if(name=="success-double-fini"){init(&td);finish();order();finish();}
 else if(name=="successive-cycles"){for(int i=0;i<4;++i){td.config.rgssVersion=(i%3)+1;init(&td);finish();order();}}
 else if(name=="double-init-preserved"){
  init(&td);SharedState *old=SharedState::instance;GlobalIBO *ibo=_globalIBO;Shader::commonHeader()="live-header";int generation=TEXFBO::currentGeneration,resets=fixture::resets,version=SharedState::rgssVersion;td.config.rgssVersion=3;bool rejected=false;
  try{SharedState::initInstance(&td);}catch(const Exception&e){rejected=e.type==Exception::MKXPError;}fixture::check(rejected,"double init must reject");fixture::check(SharedState::instance==old&&_globalIBO==ibo,"double init replaced instance");fixture::check(Shader::commonHeader()=="live-header"&&TEXFBO::currentGeneration==generation&&fixture::resets==resets&&SharedState::rgssVersion==version,"double init mutated globals");fixture::check(fixture::state==1&&fixture::priv==1&&fixture::font==1&&fixture::fontPriv==1&&fixture::ibo==1,"double init changed owners");finish();order();
 }else{
  size_t colon=name.find(':');fixture::check(colon!=std::string::npos,"case format");fixture::stage=name.substr(0,colon);fixture::kind=name.substr(colon+1);if(fixture::stage=="cancellation-private-init"){fixture::stage="private-init";td.rqTerm=true;}
  bool lookup=fixture::stage=="font-lookup";if(lookup)init(&td);
  fixture::check(matchingException(fixture::kind,fixture::stage,&td,lookup),"original exception type/message not preserved");fixture::check(fixture::fired,"fault did not execute");
  if(lookup){fixture::check(fixture::state==1&&fixture::priv==1&&fixture::font==1&&fixture::fontPriv==1&&fixture::ibo==1,"font ctor leaked or replaced live state");fixture::stage.clear();finish();order();}
  else{fixture::check(!SharedState::instance&&!_globalIBO,"failure publication survives");fixture::clean();finish();fixture::stage.clear();init(&td);finish();order();}
 }
 fixture::clean();std::printf("PASS %s\n",argv[1]);return 0;
}
