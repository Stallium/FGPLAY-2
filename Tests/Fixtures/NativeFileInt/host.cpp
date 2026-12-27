#include <ruby.h>
#include <ruby/thread.h>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <climits>
#include <cstdarg>
#include <algorithm>
#include <exception>
#include <stdexcept>
#include <string>
#include <vector>
#include "exception.h"
extern "C" int ruby_thread_has_gvl_p(void);
static void check(bool condition,const char *message){if(!condition){std::fprintf(stderr,"FAIL %s\n",message);std::_Exit(2);}}
using Sint64=long long;using PHYSFS_sint64=long long;using PHYSFS_uint64=unsigned long long;
struct PHYSFS_File { std::string contents;Sint64 position; };
struct SDL_RWops {
    Sint64 (*size)(SDL_RWops*);Sint64 (*seek)(SDL_RWops*,Sint64,int);
    size_t (*read)(SDL_RWops*,void*,size_t,size_t);size_t (*write)(SDL_RWops*,const void*,size_t,size_t);
    int (*close)(SDL_RWops*);int type;struct {struct {void *data1;} unknown;} hidden;
};
static unsigned allocated,freed,closed,reads,stringCalls,noGVLReads,restores;
static int activeWhence;
static bool failRW,failTell,failEnd,failSize,failRestore,badCount,readError,stringFailure;
static Sint64 syntheticSize=-2,initialPosition,readStart=-1;
static size_t capRead=SIZE_MAX;
static std::string fileBytes,openError;
static VALUE sentinel=Qnil;
#define SDL_RWOPS_PHYSFS 99
#define RW_SEEK_SET SEEK_SET
#define RW_SEEK_CUR SEEK_CUR
#define RW_SEEK_END SEEK_END
static SDL_RWops *SDL_AllocRW(){if(failRW)return nullptr;++allocated;return new SDL_RWops{};}
static void SDL_FreeRW(SDL_RWops*p){if(p){++freed;delete p;}}
static Sint64 PHYSFS_fileLength(PHYSFS_File*f){return failSize?-1:syntheticSize==-2?static_cast<Sint64>(f->contents.size()):syntheticSize;}
static Sint64 PHYSFS_tell(PHYSFS_File*f){return failTell?-1:f->position;}
static int PHYSFS_seek(PHYSFS_File*f,PHYSFS_uint64 position){++restores;if(failRestore&&activeWhence==SEEK_SET)return 0;f->position=static_cast<Sint64>(position);return 1;}
static PHYSFS_sint64 PHYSFS_readBytes(PHYSFS_File*f,void *dst,PHYSFS_uint64 amount){
    ++reads;if(!ruby_thread_has_gvl_p())++noGVLReads;readStart=f->position;
    if(readError)return -1;
    const size_t available=f->position>=static_cast<Sint64>(f->contents.size())?0:f->contents.size()-static_cast<size_t>(f->position);
    const size_t actual=std::min({available,static_cast<size_t>(amount),capRead});
    if(actual)std::memcpy(dst,f->contents.data()+f->position,actual);f->position+=actual;
    return static_cast<PHYSFS_sint64>(badCount?amount+1:actual);
}
static PHYSFS_sint64 PHYSFS_writeBytes(PHYSFS_File*,const void*,PHYSFS_uint64){return -1;}
static int PHYSFS_close(PHYSFS_File*f){++closed;delete f;return 1;}
static thread_local char sdlError[512];
static void SDL_ClearError(){sdlError[0]=0;}
static const char *SDL_GetError(){return sdlError;}
static size_t SDL_strlcpy(char *dst,const char *src,size_t size){const size_t length=std::strlen(src);if(size){const size_t copy=std::min(length,size-1);std::memcpy(dst,src,copy);dst[copy]=0;}return length;}
static int SDL_SetError(const char *format,...){va_list ap;va_start(ap,format);std::vsnprintf(sdlError,sizeof(sdlError),format,ap);va_end(ap);return -1;}
static int PHYSFS_getLastErrorCode(){return 123;}
static const char *PHYSFS_getErrorByCode(int){return "mock-disk-read-error";}
#include "rwops.inc"
static Sint64 SDL_RWtell(SDL_RWops*p){activeWhence=SEEK_CUR;return p->seek(p,0,SEEK_CUR);}
static Sint64 SDL_RWseek(SDL_RWops*p,Sint64 offset,int whence){
    activeWhence=whence;if(whence==SEEK_END&&failEnd)return -1;
    return p->seek(p,offset,whence);
}
static Sint64 SDL_RWsize(SDL_RWops*p){return p->size(p);}
static size_t SDL_RWread(SDL_RWops*p,void*d,size_t size,size_t count){return p->read(p,d,size,count);}
static int SDL_RWclose(SDL_RWops*p){return p->close(p);}
struct FileSystem {
    void openReadRaw(SDL_RWops &ops,const char*){
        if(openError=="engine")throw Exception(Exception::NoFileError,"missing-native-file");
        if(openError=="std")throw std::runtime_error("native-std-open");
        if(openError=="unknown")throw 77;
        auto *file=new PHYSFS_File{fileBytes,initialPosition};initReadOps(file,ops,false);
    }
};
struct SharedState {FileSystem fs;FileSystem& fileSystem(){return fs;}};
static SharedState stateObject;static SharedState *shState=&stateObject;
#define RAPI_MAJOR 3
#define RAPI_MINOR 4
#define RAPI_FULL 340
#define DEF_TYPE_FLAGS 0
#define DEF_TYPE_CUSTOMFREE(Klass,Free) rb_data_type_t Klass##Type={#Klass,{0,Free,0,0,0},0,0,DEF_TYPE_FLAGS}
#define RB_METHOD(Name) static VALUE Name(int argc,VALUE *argv,VALUE self)
#define RB_UNUSED_PARAM (void)argc;(void)argv;(void)self
#define RB_ARG_END
#define _rb_define_method(Klass,Name,Function) rb_define_method(Klass,Name,RUBY_METHOD_FUNC(Function),-1)
static void raiseDisposedAccess(VALUE){rb_raise(rb_eRuntimeError,"fixture disposed access");}
#include "private-data.inc"
static void rb_get_args(int argc,VALUE *argv,const char *format,int *length){
    check(std::strcmp(format,"|i")==0,"unexpected argument seam");if(argc==0)return;VALUE value=Qnil;rb_scan_args(argc,argv,"01",&value);if(argc)*length=NUM2INT(value);
}
static VALUE fixtureString(const char *ptr,long length){++stringCalls;if(stringFailure)rb_exc_raise(sentinel);return rb_str_new(ptr,length);}
#undef rb_str_new
#define rb_str_new fixtureString
#include "fileint.inc"
#undef rb_str_new
#include "archive.inc"
#include "register.inc"
struct Call {VALUE port;VALUE length;bool bounded;bool raw;};
static VALUE directRead(VALUE opaque){Call*c=reinterpret_cast<Call*>(opaque);return fileIntRead(c->bounded?1:0,c->bounded?&c->length:nullptr,c->port);}
static VALUE load(VALUE opaque){return kernelLoadDataInt("owned-fixture",true,reinterpret_cast<Call*>(opaque)->raw);}
static VALUE makePort(VALUE){return fileIntForPath("owned-fixture",true);}
static VALUE wrapperAllocationFail(VALUE){rb_exc_raise(sentinel);return Qnil;}
static bool equal(VALUE str,const std::string&text){return RB_TYPE_P(str,T_STRING)&&RSTRING_LEN(str)==static_cast<long>(text.size())&&!std::memcmp(RSTRING_PTR(str),text.data(),text.size());}
static void eval(const char *script){int tag=0;rb_eval_string_protect(script,&tag);check(tag==0,"Ruby setup failed");}
static void usableMRI(){int tag=0;rb_set_errinfo(Qnil);VALUE value=rb_eval_string_protect("6*7",&tag);check(tag==0&&NUM2INT(value)==42,"Ruby frame was not restored");}
int main(int argc,char **argv){
    check(argc==2,"case required");const std::string name=argv[1];
    ruby_sysinit(&argc,&argv);RUBY_INIT_STACK;ruby_init();
    char exe[]="fileint-fixture",nogems[]="--disable-gems",dashE[]="-e",empty[]="nil";char *opts[]={exe,nogems,dashE,empty,nullptr};
    check(ruby_exec_node(ruby_options(4,opts))==0,"MRI bootstrap");fileIntBindingInit();
    sentinel=rb_exc_new_cstr(rb_eRuntimeError,"fileint-sentinel");rb_gc_register_address(&sentinel);rb_gv_set("$fileint_sentinel",sentinel);
    fileBytes="abcde";Call call{Qnil,Qnil,false,false};int tag=0;VALUE result=Qnil;VALUE expected=Qnil;
    bool direct=false,error=false,range=false,argument=false;
    if(name=="raw")call.raw=true;
    else if(name=="raw-empty"){fileBytes.clear();call.raw=true;}
    else if(name=="marshal"||name=="archive-success"){
        int t=0;VALUE dumped=rb_eval_string_protect("Marshal.dump(['España',42,{:answer=>true}])",&t);check(t==0,"Marshal fixture");fileBytes.assign(RSTRING_PTR(dumped),RSTRING_LEN(dumped));
    }else if(name=="marshal-raise"||name=="archive-ruby-error") {eval("def Marshal.load(*); raise $fileint_sentinel; end");error=true;expected=sentinel;}
    else if(name=="marshal-invalid"){fileBytes="not-marshal";error=true;expected=rb_eTypeError;}
    else if(name=="close-hostile"){call.raw=true;eval("$close_called=0; class FileInt; def close; $close_called+=1; raise 'hostile close'; end; end");}
    else if(name=="raw-native-error"){readError=true;call.raw=true;error=true;expected=rb_eIOError;}
    else if(name=="string-raise"){stringFailure=true;call.raw=true;error=true;expected=sentinel;}
    else if(name=="wrapper-singleton-hostile"){eval("class FileInt; def self.allocate; raise 'not used'; end; end");call.raw=true;}
    else if(name=="wrapper-allocation-fail"){rb_define_alloc_func(rb_const_get(rb_cObject,rb_intern("FileInt")),wrapperAllocationFail);call.raw=true;error=true;expected=sentinel;}
    else if(name=="rw-allocation-fail"){failRW=true;call.raw=true;error=true;expected=rb_eNoMemError;}
    else if(name=="archive-native-engine")openError="engine";
    else if(name=="archive-native-std")openError="std";
    else if(name=="archive-native-unknown")openError="unknown";
    else {
        direct=true;call.bounded=true;call.length=INT2FIX(3);
        if(name=="read-partial"){call.length=INT2FIX(20);capRead=2;}
        else if(name=="read-all-partial"){call.bounded=false;capRead=2;}
        else if(name=="read-zero")call.length=INT2FIX(0);
        else if(name=="read-empty"){call.bounded=false;fileBytes.clear();}
        else if(name=="read-eof"){fileBytes.clear();}
        else if(name=="read-negative"){call.length=INT2FIX(-2);error=argument=true;}
        else if(name=="read-huge"){call.bounded=false;syntheticSize=static_cast<Sint64>(INT_MAX)+1;error=range=true;}
        else if(name=="read-tell-fail"){call.bounded=false;failTell=true;error=true;}
        else if(name=="read-fallback"){call.bounded=false;failEnd=true;}
        else if(name=="read-size-fail"){call.bounded=false;failEnd=failSize=true;error=true;}
        else if(name=="read-restore-fail"){call.bounded=false;failRestore=true;error=true;}
        else if(name=="read-end-before-cur"){call.bounded=false;initialPosition=3;syntheticSize=2;error=true;}
        else if(name=="read-remaining"){call.bounded=false;initialPosition=2;}
        else if(name=="read-invalid-count"){badCount=true;error=true;}
        else if(name=="read-native-error"){readError=true;error=true;}
        else if(name=="read-closed"){error=true;call.length=INT2FIX(1);}
        else if(name=="close-twice"){}
        else check(false,"unknown case");
    }
    if(name.rfind("archive-native-",0)==0){
        bool caught=false;
        try {loadScriptArchive("owned-fixture",&tag);}
        catch(const Exception&e){caught=name=="archive-native-engine"&&e.type==Exception::NoFileError&&e.msg.find("missing-native-file")==0;}
        catch(const std::runtime_error&e){caught=name=="archive-native-std"&&std::strcmp(e.what(),"native-std-open")==0;}
        catch(int n){caught=name=="archive-native-unknown"&&n==77;}
        check(caught&&tag==0&&allocated==1&&freed==1&&closed==0,"native error did not escape after protect / RW ownership");usableMRI();
    }else{
        if(direct){call.port=rb_protect(makePort,Qnil,&tag);check(tag==0,"port creation");rb_gc_register_address(&call.port);if(name=="read-closed")fileIntClose(0,nullptr,call.port);}
        if(name=="archive-success"||name=="archive-ruby-error")result=loadScriptArchive("owned-fixture",&tag);
        else result=rb_protect(direct?directRead:load,reinterpret_cast<VALUE>(&call),&tag);
        if(error){
            check(tag!=0,"error must become Ruby state");VALUE klass=argument?rb_eArgError:range?rb_eRangeError:expected==Qnil?rb_eIOError:expected;
            check(expected==sentinel?rb_errinfo()==sentinel:rb_obj_class(rb_errinfo())==klass,"Ruby error cause/class changed");
        }else{
            check(tag==0,"unexpected Ruby error");
            if(name=="marshal"||name=="archive-success")check(RB_TYPE_P(result,T_ARRAY)&&NUM2INT(rb_ary_entry(result,1))==42&&RHASH_SIZE(rb_ary_entry(result,2))==1,"Marshal result changed");
            else if(name=="read-eof")check(result==Qnil,"bounded zero-count must be nil");
            else check(equal(result,name=="raw-empty"||name=="read-empty"||name=="read-zero"?"":name=="read-partial"||name=="read-all-partial"?"ab":name=="read-remaining"?"cde":name=="read-fallback"?"abcde":direct?"abc":"abcde"),"raw/read length or bytes changed");
        }
        if(direct){
            if(name=="read-remaining")check(readStart==2&&restores>=3,"position not restored before read");
            if(name=="read-huge"||name=="read-tell-fail"||name=="read-size-fail"||name=="read-restore-fail"||name=="read-end-before-cur"||name=="read-negative")check(reads==0&&stringCalls==0,"invalid position/size reached allocation/read");
            if(name=="read-native-error"||name=="raw-native-error")check(equal(rb_funcall(rb_errinfo(),rb_intern("message"),0),"mock-disk-read-error"),"PHYSFS error text lost across noGVL");
            if(name=="read-closed")check(equal(rb_funcall(rb_errinfo(),rb_intern("message"),0),"File is closed"),"closed read appeared EOF");
            if(name=="read-fallback")check(readStart==0&&equal(result,"abcde"),"size fallback did not restore");
            fileIntClose(0,nullptr,call.port);fileIntClose(0,nullptr,call.port);check(closed==1,"repeated close double-closed handle");
            setPrivateData(call.port,nullptr);check(freed==1&&closed==1,"detach/destructor ownership");rb_gc_unregister_address(&call.port);
        }else if(name=="rw-allocation-fail"||name=="wrapper-allocation-fail")check(allocated==0&&closed==0,"failed RW allocation created owner");
        else check(allocated==1&&closed==1,"native loader did not close on success/Ruby raise");
        if(name=="close-hostile")check(NUM2INT(rb_gv_get("$close_called"))==0,"loader invoked hostile Ruby close");
        if(reads)check(noGVLReads==reads,"modern read did not actually release GVL");
        usableMRI();
    }
    const auto gcBefore=rb_gc_count();rb_gc_start();check(rb_gc_count()>gcBefore,"GC inactive");rb_gc_unregister_address(&sentinel);
    check(ruby_cleanup(0)==0,"MRI cleanup");check(closed<=allocated&&freed<=allocated,"duplicate resource retirement");
    std::printf("PASS %s rw_alloc=%u rw_free=%u handle_close=%u reads=%u nogvl=%u\n",name.c_str(),allocated,freed,closed,reads,noGVLReads);return 0;
}
