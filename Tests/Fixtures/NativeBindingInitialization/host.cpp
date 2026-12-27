#include <ruby.h>
#include <ruby/thread.h>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <new>
#include <string>
#include <stdexcept>
#include "exception.h"
extern "C" int ruby_thread_has_gvl_p(void);
namespace fixture {
static int live=0,allocated=0,freed=0,registerCalls=0,registered=0,classCalls=0,initializerCalls=0,published=0,cleared=0;
static bool rubyRunning=false,complete=false,failAllocate=false;
static int failRegister=0,rgssVersion=1;
static std::string failClass,nativeKind;
static VALUE *addresses[64];
[[noreturn]] void fail(const char *m){std::fprintf(stderr,"ASSERT %s\n",m);std::_Exit(2);}
void check(bool v,const char*m){if(!v)fail(m);}
void *allocate(size_t n){if(failAllocate)throw std::bad_alloc();void *p=std::malloc(n);if(!p)throw std::bad_alloc();++live;++allocated;return p;}
void release(void *p){if(p){--live;++freed;std::free(p);}}
void api(){
 if(!rubyRunning){std::fputs("EXPECTED_FAILURE Ruby API before VM/publication\n",stderr);std::_Exit(88);}
 check(ruby_thread_has_gvl_p()!=0,"Ruby operation without GVL");
}
}
#include "binding-util.h"
#include "sharedstate.h"
SharedState *SharedState::instance=nullptr;
static VALUE defineClass(const char *name,VALUE superclass){fixture::api();++fixture::classCalls;if(fixture::failClass==name)rb_raise(rb_eRuntimeError,"define-failure:%s",name);return rb_define_class(name,superclass);}
static void registerRoot(VALUE *slot){fixture::api();++fixture::registerCalls;fixture::check(SharedState::instance->bindingData()!=nullptr,"register before publication");if(fixture::registerCalls==fixture::failRegister)rb_raise(rb_eRuntimeError,"register-failure:%d",fixture::registerCalls);fixture::addresses[fixture::registered++]=slot;rb_gc_register_address(slot);}
#define rb_define_class defineClass
#define rb_gc_register_address registerRoot
#define ARRAY_SIZE(a) (sizeof(a)/sizeof((a)[0]))
#define rgssVer fixture::rgssVersion
#include "rbdata.inc"
#include "binding-data-owner.h"
#undef rb_define_class
#undef rb_gc_register_address
static RbData *getRbData(){return static_cast<RbData*>(SharedState::instance->bindingData());}
static int completed(){return fixture::complete?1:0;}
static void initializeBindings(){++fixture::initializerCalls;getRbData()->initializeRubyObjects();if(fixture::nativeKind=="engine")throw Exception(Exception::MKXPError,"native-init-engine");if(fixture::nativeKind=="std")throw std::runtime_error("native-init-std");if(fixture::nativeKind=="unknown")throw 777;}
static void evalOK(const char *code){int state=0;VALUE result=rb_eval_string_protect(code,&state);(void)result;fixture::check(state==0,"protected evaluation failed");}
static void restoredTag(){VALUE original=rb_errinfo();int state=0;rb_eval_string_protect("raise 'subsequent-protected-error'",&state);fixture::check(state!=0,"subsequent eval must raise");rb_set_errinfo(Qnil);state=0;VALUE result=rb_eval_string_protect("6 * 7",&state);fixture::check(state==0&&NUM2INT(result)==42,"MRI tag not restored");rb_set_errinfo(original);}
static void correctClasses(RbData*d){fixture::check(d->exc[MKXP]==rb_const_get(rb_cObject,rb_intern("MKXPError")),"custom class reference");fixture::check(d->exc[RGSS]==rb_const_get(rb_cObject,rb_intern("RGSSError")),"RGSS class reference");fixture::check(rb_class_superclass(d->exc[RGSS])==rb_eStandardError,"RGSS superclass");fixture::check(rb_class_superclass(d->exc[MKXP])==rb_eException,"native exception superclass");fixture::check(d->exc[Reset]==rb_const_get(rb_cObject,rb_intern(fixture::rgssVersion==3?"RGSSReset":"Reset")),"Reset branch");if(fixture::rgssVersion==1){bool has=rb_const_defined(rb_cObject,rb_intern("Hangup"));fixture::check(has==bool(FIXTURE_HAS_HANGUP),"source-specific Hangup presence");if(has)fixture::check(RB_TYPE_P(rb_const_get(rb_cObject,rb_intern("Hangup")),T_CLASS),"Hangup class");}fixture::check(d->exc[ErrnoENOENT]==rb_const_get(rb_const_get(rb_cObject,rb_intern("Errno")),rb_intern("ENOENT")),"Errno reference");}
static VALUE populateHash(VALUE opaque){RbData*d=reinterpret_cast<RbData*>(opaque);d->buttoncodeHash=rb_hash_new();rb_hash_aset(d->buttoncodeHash,ID2SYM(rb_intern("probe")),rb_str_new_cstr("button-root"));return Qnil;}
static VALUE populateSentinels(VALUE opaque){RbData*d=reinterpret_cast<RbData*>(opaque);char text[32];for(int i=0;i<RbExceptionsMax;++i){std::snprintf(text,sizeof(text),"root-slot-%d",i);d->exc[i]=rb_str_new_cstr(text);}return populateHash(opaque);}
static void collectGC(){evalOK("GC.start; GC.compact; GC.verify_compaction_references; nil");}
static void hashSurvives(RbData*d){VALUE value=rb_hash_aref(d->buttoncodeHash,ID2SYM(rb_intern("probe")));fixture::check(RB_TYPE_P(value,T_STRING)&&RSTRING_LEN(value)==11&&!std::memcmp(RSTRING_PTR(value),"button-root",11),"button hash root after GC");}
static void verifyAddresses(RbData*d,int n){fixture::check(fixture::registered==n,"registered root count");for(int i=0;i<n;++i){VALUE *expected=i<RbExceptionsMax?&d->exc[i]:&d->buttoncodeHash;fixture::check(fixture::addresses[i]==expected,"root address differs from heap member");}}
int main(int argc,char**argv){
 if(argc<2)return 64;std::string mode=argv[1];SharedState host;SharedState::instance=&host;
 if(mode=="ctor-pure"||mode=="negative-constructor-api"){
  RbData*d=new RbData;for(VALUE value:d->exc)fixture::check(value==Qnil,"ctor exc must be Qnil");fixture::check(d->buttoncodeHash==Qnil&&!fixture::registerCalls&&!fixture::classCalls,"pure ctor called Ruby");delete d;fixture::check(!fixture::live&&fixture::allocated==fixture::freed,"pure ctor leaked");std::printf("PASS %s\n",argv[1]);return 0;
 }
 ruby_sysinit(&argc,&argv);RUBY_INIT_STACK;ruby_init();char a0[]="binding-init-fixture",a1[]="--disable-gems",a2[]="-e",a3[]="nil";char*opts[]={a0,a1,a2,a3,nullptr};void*node=ruby_options(4,opts);fixture::check(ruby_exec_node(node)==0,"MRI boot failed");fixture::rubyRunning=true;
 if(mode=="allocation-failure"){
  fixture::failAllocate=true;bool caught=false;try{RPGMRBindingDataOwner owner(completed);}catch(const std::bad_alloc&){caught=true;}fixture::check(caught&&!host.bindingData()&&!fixture::live&&!fixture::classCalls&&!fixture::registerCalls,"allocation failure published/touched Ruby");fixture::failAllocate=false;int cleanup=ruby_cleanup(0);fixture::rubyRunning=false;fixture::complete=true;fixture::check(cleanup==0,"allocation cleanup failed");std::printf("PASS %s\n",argv[1]);return 0;
 }
 if(mode=="success-rgss3")fixture::rgssVersion=3;
 if(mode.rfind("register-",0)==0)fixture::failRegister=std::atoi(mode.c_str()+9);
 if(mode.rfind("class-",0)==0){fixture::failClass=mode.substr(6);if(fixture::failClass=="RGSSReset")fixture::rgssVersion=3;}
 if(mode.rfind("native-",0)==0)fixture::nativeKind=mode.substr(7);
 int callsBefore=fixture::classCalls+fixture::registerCalls;
 RPGMRBindingDataOwner *owner=new RPGMRBindingDataOwner(completed);RbData*d=getRbData();fixture::check(d&&fixture::live==1&&fixture::published==1&&fixture::classCalls+fixture::registerCalls==callsBefore,"owner ctor is not pure/published");for(VALUE value:d->exc)fixture::check(value==Qnil,"owner default slot must be nil");fixture::check(d->buttoncodeHash==Qnil,"owner default hash nil");
 int state=0;bool nativeCaught=false;
 try{state=owner->initializeProtected(initializeBindings);}catch(const Exception&e){nativeCaught=fixture::nativeKind=="engine"&&e.type==Exception::MKXPError&&e.msg.find("native-init-engine")!=std::string::npos;}catch(const std::runtime_error&e){nativeCaught=fixture::nativeKind=="std"&&std::strcmp(e.what(),"native-init-std")==0;}catch(int e){nativeCaught=fixture::nativeKind=="unknown"&&e==777;}
 bool rubyFailure=fixture::failRegister||!fixture::failClass.empty();
 if(rubyFailure){fixture::check(state!=0&&!nativeCaught,"rb_raise not protected");VALUE error=rb_errinfo();fixture::check(rb_obj_class(error)==rb_eRuntimeError,"original Ruby exception class lost");VALUE message=rb_funcall(error,rb_intern("message"),0);const char *text=StringValueCStr(message);char expected[128];if(fixture::failRegister)std::snprintf(expected,sizeof(expected),"register-failure:%d",fixture::failRegister);else std::snprintf(expected,sizeof(expected),"define-failure:%s",fixture::failClass.c_str());fixture::check(!std::strcmp(text,expected),"original Ruby error message lost");}
 else fixture::check(state==0&&nativeCaught==!fixture::nativeKind.empty(),"native exception not rethrown correctly");
 verifyAddresses(d,fixture::failRegister?fixture::failRegister-1:RbExceptionsMax+1);
 if(fixture::failRegister)fixture::check(!fixture::initializerCalls&&!fixture::classCalls&&fixture::registerCalls==fixture::failRegister,"initialized after partial register");
 if(!fixture::failClass.empty()){const char *names[]={"MKXPError","PHYSFSError","SDLError","RGSSError",fixture::rgssVersion==3?"RGSSReset":"Reset","Hangup"};int expected=0;for(int i=0;i<6;++i)if(fixture::failClass==names[i])expected=i+1;fixture::check(expected&&fixture::classCalls==expected,"continued defining classes after error");}
 if(rubyFailure){VALUE original=rb_errinfo();collectGC();fixture::check(rb_errinfo()==original,"GC changed original error info");}
 restoredTag();fixture::check(host.bindingData()==d&&fixture::live==1&&!fixture::cleared,"owner lost heap before cleanup");
 if(!rubyFailure){correctClasses(d);int s=0;rb_protect(populateHash,reinterpret_cast<VALUE>(d),&s);fixture::check(!s,"hash populate failed");collectGC();correctClasses(d);hashSurvives(d);}
 bool pinned=mode.rfind("native-",0)==0||mode=="incomplete-owner";
 if(pinned){delete owner;owner=nullptr;fixture::check(host.bindingData()==d&&fixture::live==1&&!fixture::freed&&!fixture::cleared,"incomplete owner freed/unpublished data");collectGC();correctClasses(d);hashSurvives(d);}
 if(mode=="gc-sentinels"){
  int s=0;rb_protect(populateSentinels,reinterpret_cast<VALUE>(d),&s);fixture::check(!s,"sentinel populate failed");collectGC();for(int i=0;i<RbExceptionsMax;++i){char expected[32];std::snprintf(expected,sizeof(expected),"root-slot-%d",i);VALUE value=d->exc[i];fixture::check(RB_TYPE_P(value,T_STRING)&&RSTRING_LEN(value)==(long)std::strlen(expected)&&!std::memcmp(RSTRING_PTR(value),expected,std::strlen(expected)),"heap root sentinel lost after GC");}hashSurvives(d);
 }
 SharedState second;int foreignMarker=9;
 if(mode=="host-replaced"){SharedState::instance=&second;second.setBindingData(&foreignMarker);}
 if(mode=="binding-replaced")host.setBindingData(&foreignMarker);
 int clearsBefore=fixture::cleared;int cleanup=ruby_cleanup(state);fixture::rubyRunning=false;fixture::complete=true;
 if(owner)delete owner;
 else { // fixture-only rescue after VM death, not production late recovery.
  host.setBindingData(nullptr);delete d;
 }
 fixture::check(!fixture::live&&fixture::allocated==fixture::freed,"post-cleanup data not deleted exactly once");
 if(mode=="host-replaced")fixture::check(host.bindingData()==d&&second.bindingData()==&foreignMarker&&fixture::cleared==clearsBefore,"owner cleared foreign/current host");
 else if(mode=="binding-replaced")fixture::check(host.bindingData()==&foreignMarker&&fixture::cleared==clearsBefore,"owner cleared replacement data");
 else fixture::check(!host.bindingData()&&fixture::cleared==clearsBefore+1,"completed owner did not clear own publication");
 fixture::check(rubyFailure?cleanup!=0:cleanup==0,"unexpected ruby_cleanup status");std::printf("PASS %s\n",argv[1]);return 0;
}
