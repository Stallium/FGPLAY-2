#include "backend.h"
#include <cstring>
#include <exception>
#include <new>
#include <memory>
#include <cstdlib>
#include "rb-exception.inc"
struct RbData { VALUE exc[RbExceptionsMax]; };
static RbData data;
static RbData *getRbData(){return &data;}
#include <utility>
#define RAPI_FULL 340
#define RAPI_MAJOR 3
#define RB_METHOD(name) static VALUE name(int argc, VALUE *argv, VALUE self)
#define RB_UNUSED_PARAM { (void)argc; (void)argv; (void)self; }
// Binding guard shim matches the real Exception catch; raises outside the catch.
#define RB_METHOD_GUARD(name) RB_METHOD(name) { Exception *exc=0; try {
#define RB_METHOD_GUARD_END } catch(const Exception &e){exc=new Exception(e);} if(exc){raiseRbExc(exc);} return Qnil; }
static void raiseRbExc(Exception *e){VALUE klass=e->type==Exception::TypeError?rb_eTypeError:rb_eRuntimeError;VALUE msg=rb_str_new_cstr(e->msg.c_str());delete e;rb_exc_raise(rb_exc_new_str(klass,msg));}
static void rb_bool_arg(VALUE arg,bool *out,int=0){if(arg==Qtrue){*out=true;}else if(arg==Qfalse||arg==Qnil){*out=false;}else{throw Exception(Exception::TypeError,"Expected bool");}}
static void *drop_gvl_guard(void *(*fn)(void*),void *arg,rb_unblock_function_t *ubf,void *data){return rb_thread_call_without_gvl(fn,arg,ubf,data);}
static VALUE mkxp_str_new(const char *p,long n){fixture::rubyGVL();return rb_utf8_str_new(p,n);}
static VALUE mkxp_str_new_cstr(const char *p){fixture::rubyGVL();return rb_utf8_str_new_cstr(p);}
// These intercept real response conversion APIs only to assert GVL; then call MRI.
static VALUE guarded_hash_new(){fixture::rubyGVL();return rb_hash_new();}
static VALUE guarded_str_new(const char *p,long n){fixture::rubyGVL();return rb_str_new(p,n);}
static VALUE guarded_str_new_cstr(const char *p){fixture::rubyGVL();return rb_str_new_cstr(p);}
static VALUE guarded_hash_aset(VALUE h,VALUE k,VALUE v){fixture::rubyGVL();return rb_hash_aset(h,k,v);}
#define rb_hash_new guarded_hash_new
#define rb_str_new guarded_str_new
#define rb_str_new_cstr guarded_str_new_cstr
#define rb_hash_aset guarded_hash_aset
#include "http-extracted.inc"
#undef rb_hash_new
#undef rb_str_new
#undef rb_str_new_cstr
#undef rb_hash_aset
static VALUE configure(VALUE,VALUE blocked,VALUE error){std::lock_guard<std::mutex> lock(fixture::mutex);fixture::block=RTEST(blocked);fixture::entered=false;fixture::released=false;fixture::error=StringValueCStr(error);fixture::nativeCalls=0;fixture::rubyCalls=0;return Qnil;}
static VALUE entered(VALUE){std::lock_guard<std::mutex> lock(fixture::mutex);return fixture::entered?Qtrue:Qfalse;}
static VALUE release(VALUE){std::lock_guard<std::mutex> lock(fixture::mutex);fixture::released=true;fixture::cv.notify_all();return Qnil;}
static VALUE stats(VALUE){VALUE h=rb_hash_new();rb_hash_aset(h,ID2SYM(rb_intern("transactions")),INT2NUM(fixture::transactions.load()));rb_hash_aset(h,ID2SYM(rb_intern("requests")),INT2NUM(fixture::requests.load()));rb_hash_aset(h,ID2SYM(rb_intern("responses")),INT2NUM(fixture::responses.load()));rb_hash_aset(h,ID2SYM(rb_intern("native_calls")),INT2NUM(fixture::nativeCalls.load()));rb_hash_aset(h,ID2SYM(rb_intern("ruby_calls")),INT2NUM(fixture::rubyCalls.load()));return h;}
static VALUE snapshot(VALUE){std::lock_guard<std::mutex> lock(fixture::mutex);VALUE a=rb_ary_new();rb_ary_push(a,rb_str_new_cstr(fixture::path.c_str()));rb_ary_push(a,rb_str_new(fixture::body.data(),fixture::body.size()));rb_ary_push(a,rb_str_new_cstr(fixture::ctype.c_str()));rb_ary_push(a,stringMap2hash(fixture::headers));VALUE d=rb_hash_new();for(auto &pair:fixture::postData)rb_hash_aset(d,rb_str_new(pair.first.data(),pair.first.size()),rb_str_new(pair.second.data(),pair.second.size()));rb_ary_push(a,d);return a;}
extern "C" __attribute__((visibility("default"))) void Init_http_fixture(){for(auto &v:data.exc)v=rb_eRuntimeError;data.exc[TypeError]=rb_eTypeError;data.exc[ArgumentError]=rb_eArgError;data.exc[IOError]=rb_eIOError;data.exc[SystemExit]=rb_eSystemExit;VALUE m=rb_define_module("HTTPFixture");rb_define_singleton_method(m,"get",RUBY_METHOD_FUNC(httpGet),-1);rb_define_singleton_method(m,"post",RUBY_METHOD_FUNC(httpPost),-1);rb_define_singleton_method(m,"post_body",RUBY_METHOD_FUNC(httpPostBody),-1);rb_define_singleton_method(m,"configure",RUBY_METHOD_FUNC(configure),2);rb_define_singleton_method(m,"entered?",RUBY_METHOD_FUNC(entered),0);rb_define_singleton_method(m,"release",RUBY_METHOD_FUNC(release),0);rb_define_singleton_method(m,"stats",RUBY_METHOD_FUNC(stats),0);rb_define_singleton_method(m,"snapshot",RUBY_METHOD_FUNC(snapshot),0);}
