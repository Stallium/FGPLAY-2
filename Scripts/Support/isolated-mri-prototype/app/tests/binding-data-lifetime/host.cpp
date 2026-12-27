// Exact PublishedBindingData is included below. RbData/Ruby/SharedState are
// explicit ownership/root-address stubs, not a Ruby GC implementation.
#include <atomic>
#include <cstdint>
#include <cstdlib>
#include <iostream>
#include <new>
#include <stdexcept>
#include <string>
#include <thread>
#define CHECK(x) do{if(!(x)){std::cerr<<"FAIL line="<<__LINE__<<" "<<#x<<"\n";std::exit(1);}}while(0)
using VALUE=uintptr_t;constexpr VALUE Qnil=4;
#include "real-enum.inc"
static unsigned allocated,deallocated,destroyed,publishedCalls,clearedCalls,registerCalls,registeredCount,failRegisterAt;
static bool allocationFailure,constructorFailure,completed,apiRetired,quarantined,canRestore;
static VALUE *registered[RbExceptionsMax+1];
struct RbData{
#include "real-value-fields.inc"
 RbData():exc{},buttoncodeHash(Qnil){if(constructorFailure)throw std::runtime_error("fixture ctor");}
 ~RbData(){destroyed++;}
 static void *operator new(size_t size){if(allocationFailure)throw std::bad_alloc();void *p=std::malloc(size);CHECK(p);allocated++;return p;}
 static void operator delete(void *p){deallocated++;std::free(p);}
};
struct SharedState{
 static SharedState *instance;RbData *binding=nullptr;
 void setBindingData(RbData *p){binding=p;if(p)publishedCalls++;else clearedCalls++;}
};SharedState *SharedState::instance=nullptr;
#define shState SharedState::instance
extern "C" int rpgmr_session_cleanup_complete(){return completed?1:0;}
static void rb_gc_register_address(VALUE *p){CHECK(!apiRetired && shState && shState->binding);auto *data=shState->binding;registerCalls++;
 bool member=p==&data->buttoncodeHash;for(VALUE &value:data->exc)member=member || p==&value;CHECK(member);CHECK(registeredCount<RbExceptionsMax+1);
 if(failRegisterAt==registerCalls)throw std::runtime_error("fixture register");registered[registeredCount++]=p;
}
#include "published.inc"
static unsigned shutdownCalls,terminateCalls,errorCalls;
static void rpgmrQuarantineSessionAfterNativeFailure(){quarantined=true;}
static bool rpgmrCanRestoreHostDirectory(){return canRestore;}
static void mkxp_setErrorMessage(const char *){errorCalls++;}
struct EventStub{void requestTerminate(){terminateCalls++;}};
struct RGSSThreadData{EventStub *ethread;};
static void rgssThreadShutdown(RGSSThreadData *){CHECK(quarantined);shutdownCalls++;}
#include "failure-main.inc"
static void rootsExact(){auto *data=shState->binding;CHECK(data);CHECK(registeredCount==RbExceptionsMax+1);for(unsigned i=0;i<RbExceptionsMax;i++){CHECK(registered[i]==&data->exc[i]);CHECK(data->exc[i]==0);}CHECK(registered[RbExceptionsMax]==&data->buttoncodeHash && data->buttoncodeHash==Qnil);}
static void markCleanup(bool flag,int simulatedRubyStatus){(void)simulatedRubyStatus;completed=flag;if(flag){apiRetired=true;registeredCount=0;}}
static void rescueFixtureOnly(){CHECK(!completed && shState->binding);RbData *data=shState->binding;registeredCount=0;shState->binding=nullptr;delete data;}
static void execute(bool throwNative,bool cleanup,int status=0){
#if OLD_CONTROL
 RbData rbData;PublishedBindingData scope(&rbData);
#else
 PublishedBindingData scope;
#endif
 if(!OLD_CONTROL)rootsExact();
 shState->binding->buttoncodeHash=123456;shState->binding->exc[0]=654321;
 markCleanup(cleanup,status);if(throwNative)throw std::runtime_error("fixture native unwind");
}
static void afterIncomplete(){CHECK(shState->binding && allocated==1 && !deallocated && !destroyed && !clearedCalls);CHECK(registeredCount==RbExceptionsMax+1);
 auto *data=shState->binding;std::thread later([data]{CHECK(data->buttoncodeHash==123456 && data->exc[0]==654321);});later.join();for(VALUE *p:registered)CHECK(p);rescueFixtureOnly();CHECK(deallocated==1 && destroyed==1);
}
int main(int argc,char **argv){CHECK(argc==2);SharedState state;SharedState::instance=&state;std::string name=argv[1];
#if OLD_CONTROL
 CHECK(name=="native-throw-incomplete");bool caught=false;try{execute(true,false);}catch(const std::runtime_error &){caught=true;}CHECK(caught);afterIncomplete();
#else
 if(name=="completed-status0" || name=="completed-status1"){execute(false,true,name=="completed-status1"?1:0);CHECK(!state.binding && allocated==1 && deallocated==1 && destroyed==1 && clearedCalls==1 && registerCalls==RbExceptionsMax+1 && !registeredCount);}
 else if(name=="incomplete-return"){execute(false,false);afterIncomplete();}
 else if(name=="native-throw-incomplete" || name=="native-throw-completed"){bool clean=name=="native-throw-completed";bool caught=false;try{execute(true,clean);}catch(const std::runtime_error &){caught=true;}CHECK(caught);if(clean)CHECK(!state.binding && deallocated==1 && destroyed==1 && clearedCalls==1);else afterIncomplete();}
 else if(name=="constructor-allocation-failure" || name=="constructor-throw-before-publication"){allocationFailure=name=="constructor-allocation-failure";constructorFailure=!allocationFailure;bool caught=false;try{PublishedBindingData scope;}catch(const std::exception &){caught=true;}CHECK(caught && !state.binding && !publishedCalls && !clearedCalls && !registerCalls && !destroyed);CHECK(allocated==deallocated && allocated==(allocationFailure?0:1));}
 else if(name=="register-first-failure" || name=="register-partial-failure"){failRegisterAt=name=="register-first-failure"?1:7;bool caught=false;try{PublishedBindingData scope;}catch(const std::runtime_error &){caught=true;}CHECK(caught && state.binding && publishedCalls==1 && !clearedCalls && allocated==1 && !deallocated && !destroyed && registeredCount==failRegisterAt-1);for(unsigned i=0;i<registeredCount;i++)CHECK(registered[i]==&state.binding->exc[i]);state.binding->buttoncodeHash=777;CHECK(state.binding->buttoncodeHash==777);rescueFixtureOnly();CHECK(deallocated==1 && destroyed==1);}
 else if(name=="main-failure-retains"){execute(false,false);EventStub event;RGSSThreadData data{&event};canRestore=false;mkxp_rgssThreadShutdownAfterFailure(&data);CHECK(quarantined && errorCalls==1 && terminateCalls==1 && !shutdownCalls && !clearedCalls);afterIncomplete();}
 else if(name=="main-failure-complete"){execute(false,true);EventStub event;RGSSThreadData data{&event};canRestore=true;mkxp_rgssThreadShutdownAfterFailure(&data);CHECK(quarantined && shutdownCalls==1 && !errorCalls && !terminateCalls && !state.binding && deallocated==1 && destroyed==1);}
 else CHECK(false);
#endif
 CHECK(!state.binding);std::cout<<"PASS "<<name<<" exc_slots="<<RbExceptionsMax<<" roots="<<(RbExceptionsMax+1)<<" register_calls="<<registerCalls<<"\n";return 0;
}
