#include <ruby.h>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <new>
#include <string>
#include "exception.h"
static void *tracked;
static unsigned released,messageCalls,seenDuringMessage;
static bool injectMessage,forceGC;
static VALUE injected=Qnil;
static void check(bool okay,const char *text) { if(!okay) {std::fprintf(stderr,"FAIL %s\n",text);std::_Exit(2);} }
// Replacement allocation/deallocation observes only the real Exception pointer.
// All other allocations still use malloc/free; no destructor or source-body seam.
void *operator new(std::size_t size) {void *p=std::malloc(size);if(!p)throw std::bad_alloc();return p;}
void *operator new[](std::size_t size) {return ::operator new(size);}
void operator delete(void *p) noexcept {if(p&&p==tracked){++released;tracked=nullptr;}std::free(p);}
void operator delete[](void *p) noexcept {::operator delete(p);}
void operator delete(void *p,std::size_t) noexcept {::operator delete(p);}
void operator delete[](void *p,std::size_t) noexcept {::operator delete(p);}
#include "rb-exception-enum.inc"
struct RbData { VALUE exc[RbExceptionsMax]; };
static RbData data;
static RbData *getRbData() {return &data;}
static VALUE messageString(const char *text) {
    ++messageCalls;seenDuringMessage=tracked?1:0;
    if(forceGC)rb_gc_start();
    if(injectMessage)rb_exc_raise(injected);
    return rb_str_new2(text);
}
#define RAPI_MAJOR 3
#undef rb_str_new2
#define rb_str_new2 messageString
#include "translation.inc"
#undef rb_str_new2
static VALUE nativeLive(VALUE) {return INT2FIX(tracked?1:0);}
static VALUE allocationError(VALUE) {check(released==1&&!tracked,"native owner alive during class allocation");rb_exc_raise(injected);return Qnil;}
struct Context { Exception *error; };
static VALUE translate(VALUE opaque) {raiseRbExc(reinterpret_cast<Context*>(opaque)->error);return Qnil;}
static void eval(const char *script) {int state=0;rb_eval_string_protect(script,&state);check(state==0,"Ruby setup failed");}
static bool bytes(VALUE str,const std::string &expected) {return RB_TYPE_P(str,T_STRING)&&RSTRING_LEN(str)==static_cast<long>(expected.size())&&!std::memcmp(RSTRING_PTR(str),expected.data(),expected.size());}
int main(int argc,char **argv) {
    check(argc==2,"case required");const std::string name=argv[1];
    ruby_sysinit(&argc,&argv);RUBY_INIT_STACK;ruby_init();
    char exe[]="translation-fixture",nogems[]="--disable-gems",dashE[]="-e",empty[]="nil";
    char *options[]={exe,nogems,dashE,empty,nullptr};
    check(ruby_exec_node(ruby_options(4,options))==0,"MRI bootstrap failed");
    const char *names[]={"RGSSError","Reset","PHYSFSError","SDLError","MKXPError"};
    for(int i=0;i<5;++i)data.exc[i]=rb_define_class(names[i],i==RGSS?rb_eStandardError:rb_eException);
    data.exc[ErrnoENOENT]=rb_const_get(rb_const_get(rb_cObject,rb_intern("Errno")),rb_intern("ENOENT"));
    data.exc[IOError]=rb_eIOError;data.exc[TypeError]=rb_eTypeError;data.exc[ArgumentError]=rb_eArgError;
    data.exc[SystemExit]=rb_eSystemExit;data.exc[RuntimeError]=rb_eRuntimeError;
    for(int i=0;i<RbExceptionsMax;++i)rb_gc_register_address(&data.exc[i]);
    VALUE fixture=rb_define_module("TranslationFixture");rb_define_singleton_method(fixture,"native_live",RUBY_METHOD_FUNC(nativeLive),0);
    injected=rb_exc_new_cstr(rb_eNoMemError,"injected-before-string");rb_gc_register_address(&injected);
    std::string text="mensaje Español 日本語";
    Exception::Type type=Exception::RuntimeError;VALUE expectedClass=rb_eRuntimeError;
    if(name.rfind("mapping-",0)==0) {
        const int index=std::atoi(name.c_str()+8);check(index>=0&&index<11,"mapping index");type=static_cast<Exception::Type>(index);
        const RbException expected[]={RGSS,Reset,ErrnoENOENT,IOError,TypeError,ArgumentError,SystemExit,RuntimeError,PHYSFS,SDL,MKXP};
        expectedClass=data.exc[expected[index]];
    } else if(name=="empty")text.clear();
    else if(name=="long")text.assign(128*1024,'x');
    else if(name=="nul")text=std::string("antes\0después",14);
    else if(name=="message-raise"||name=="old-message-raise")injectMessage=true;
    else if(name=="gc")forceGC=true;
    else if(name=="initializer-raise"||name=="initializer-gc") {
        type=Exception::MKXPError;expectedClass=data.exc[MKXP];
        if(name=="initializer-raise") {
            eval("$translation_error=RuntimeError.new('initializer-sentinel'); class MKXPError; def initialize(message); raise 'native still live in initializer' unless TranslationFixture.native_live==0; GC.start; raise $translation_error; end; end");
            injected=rb_gv_get("$translation_error");
        } else eval("class MKXPError; def initialize(message); raise 'native still live in initializer' unless TranslationFixture.native_live==0; GC.start; super(message); end; end");
    } else if(name=="class-allocation-raise") {
        type=Exception::MKXPError;expectedClass=data.exc[MKXP];rb_define_alloc_func(expectedClass,allocationError);
    } else check(name=="utf8","unknown case");
    Context context{new Exception(type,"%s","")};context.error->msg=text;tracked=context.error;
    const auto gcBefore=rb_gc_count();int state=0;
    rb_protect(translate,reinterpret_cast<VALUE>(&context),&state);
    check(state!=0,"translation must raise");check(messageCalls==1&&seenDuringMessage==1,"message construction lost native owner");
    if(name=="old-message-raise") {
        check(tracked==context.error&&released==0,"old negative must retain native owner");
        check(rb_errinfo()==injected,"old error changed");
        std::puts("EXPECTED_NEGATIVE old-message-raise nativeLive=1 released=0");
        // Intentional bounded old-source leak remains observable until this child exits.
        std::fflush(stdout);std::_Exit(0);
    }
    check(tracked==nullptr&&released==1,"native owner was not released exactly once");
    if(injectMessage||name=="initializer-raise"||name=="class-allocation-raise")check(rb_errinfo()==injected,"cause identity changed");
    else {
        check(rb_obj_class(rb_errinfo())==expectedClass,"exception mapping changed");
        if(name.rfind("mapping-",0)!=0)check(bytes(rb_funcall(rb_errinfo(),rb_intern("message"),0),name=="nul"?std::string("antes"):text),"message bytes changed");
    }
    rb_set_errinfo(Qnil);rb_gc_start();check(rb_gc_count()>gcBefore,"GC was not active");check(released==1,"GC double release");
    for(int i=0;i<RbExceptionsMax;++i)rb_gc_unregister_address(&data.exc[i]);rb_gc_unregister_address(&injected);
    check(ruby_cleanup(0)==0,"MRI cleanup failed");check(released==1,"cleanup double release");
    std::printf("PASS %s released=1 activeGC=1\n",name.c_str());return 0;
}
