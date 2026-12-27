#include <ruby.h>
#include <ruby/encoding.h>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <iterator>
#include <string>
#include <stdexcept>
#include <type_traits>
#include <utility>
#include "exception.h"
static void check(bool okay,const char*m){if(!okay){std::fprintf(stderr,"FAIL %s\n",m);std::_Exit(2);}}
static unsigned live,created,destroyed,stringCalls,arrayCalls,storeCalls,passed;
static unsigned failStringAt,failArrayAt,failStoreAt;
static bool collectDuringString;
static int normalizerFailure;
static VALUE sentinel=Qnil;
static void inspectPreviousSource();
struct NativeOwner {std::string bytes;NativeOwner():bytes(2048,'o'){++created;++live;}~NativeOwner(){++destroyed;--live;}};
static VALUE makeString(const char*p,long n){++stringCalls;inspectPreviousSource();if(collectDuringString)rb_gc_start();if(stringCalls==failStringAt)rb_exc_raise(sentinel);return rb_utf8_str_new(p,n);}
static VALUE duplicate(VALUE value){++arrayCalls;if(arrayCalls==failArrayAt)rb_exc_raise(sentinel);return rb_ary_dup(value);}
static void store(VALUE ary,long index,VALUE value){++storeCalls;if(storeCalls==failStoreAt)rb_exc_raise(sentinel);rb_ary_store(ary,index,value);}
#define rb_ary_dup duplicate
#define rb_ary_store store
#include "script-archive.h"
#undef rb_ary_dup
#undef rb_ary_store
static_assert(std::is_same<decltype(RPGMRScriptArchive::Source::name),std::string>::value,"Source name must be native");
static_assert(std::is_same<decltype(RPGMRScriptArchive::Source::source),std::string>::value,"Source bytes must be native");
static_assert(std::is_same<decltype(RPGMRScriptArchive::Source::normalizations),std::vector<std::string>>::value,"Source tags must be native");
static std::vector<RPGMRScriptArchive::Source> *observedSources;
static bool inspectConsumption,sawPreviousConsumed;
static void inspectPreviousSource(){if(observedSources&&stringCalls==2){check((*observedSources)[0].source.empty(),"previous native source retained in next Ruby constructor");check((*observedSources)[0].name=="Nombre español 日本語"&&(*observedSources)[0].normalizations==std::vector<std::string>{"fixture tag"},"source diagnostic metadata consumed");sawPreviousConsumed=true;}}
struct DebugStub {template<class T> DebugStub& operator<<(const T&){return *this;}};
static DebugStub Debug(){return {};}
static void normalizerSeam(){if(normalizerFailure==1)throw std::runtime_error("native-normalizer-failure");if(normalizerFailure==2)throw 91;}
static void prepareRealideaOptionalAttributeRescues(std::vector<RPGMRScriptArchive::Source>&){normalizerSeam();}
static bool normalizeLegacyScriptSource(long,const char*,std::string&,std::vector<std::string>&){normalizerSeam();return false;}
#define mkxp_str_new makeString
#define newStringUTF8 makeString
static void prepareCaller(VALUE &scriptArray){NativeOwner outsideRuby;
#include "caller.inc"
    ++passed;
}
#undef mkxp_str_new
#undef newStringUTF8
static void eval(const char *script){int tag=0;rb_eval_string_protect(script,&tag);check(tag==0,"Ruby setup failed");}
static bool equal(VALUE v,const std::string&s){return RB_TYPE_P(v,T_STRING)&&RSTRING_LEN(v)==static_cast<long>(s.size())&&!std::memcmp(RSTRING_PTR(v),s.data(),s.size());}
static std::string compressed(const std::string&s){uLongf n=compressBound(s.size());std::string out(n,'\0');check(compress2(reinterpret_cast<Bytef*>(&out[0]),&n,reinterpret_cast<const Bytef*>(s.data()),s.size(),Z_BEST_SPEED)==Z_OK,"real zlib compression failed");out.resize(n);return out;}
static int preparedPublish(VALUE archive,VALUE *result,bool countMismatch=false){
    NativeOwner outsideRuby;std::vector<RPGMRScriptArchive::Source> sources;
    if(int state=RPGMRScriptArchive::validate(archive))return state;
    for(long i=0;i<RARRAY_LEN(archive);++i){RPGMRScriptArchive::Entry e{archive,i,2,Qnil,Qnil};int state=RPGMRScriptArchive::readEntry(e);if(state)return state;
        RPGMRScriptArchive::Source source;source.name.assign(RSTRING_PTR(e.name),RSTRING_LEN(e.name));source.source=RPGMRScriptArchive::decode(RSTRING_PTR(e.source),RSTRING_LEN(e.source),i);source.normalizations.push_back("fixture tag");sources.push_back(std::move(source));}
    if(countMismatch)sources.pop_back();
    int state=0;if(inspectConsumption)observedSources=&sources;
    *result=RPGMRScriptArchive::publish(archive,sources,makeString,&state);observedSources=nullptr;
    if(inspectConsumption){
        check(sources.size()==2&&sources[0].normalizations==std::vector<std::string>{"fixture tag"}&&sources[1].normalizations==std::vector<std::string>{"fixture tag"},"diagnostic tags lost");
        if(failStoreAt){check(sources[0].source=="alpha"&&sources[1].source=="beta","unsuccessful row consumed source");}
        else if(failStringAt){check(sources[0].source.empty()&&sources[1].source=="beta"&&sawPreviousConsumed,"failure did not preserve uncommitted bytes");}
        else check(sources[0].source.empty()&&sources[1].source.empty()&&sawPreviousConsumed,"successful rows did not consume native bytes");
    }
    return state;
}
static void inputIntact(VALUE input){check(rb_ary_entry(rb_ary_entry(input,0),3)==ID2SYM(rb_intern("old")),"first input row mutated");check(rb_ary_entry(rb_ary_entry(input,1),3)==ID2SYM(rb_intern("old2")),"second input row mutated");}
static void metadata(VALUE input,VALUE result){check(result!=input&&rb_ary_entry(result,0)!=rb_ary_entry(input,0),"publication did not copy arrays");
    for(long i=0;i<2;++i){VALUE old=rb_ary_entry(input,i),row=rb_ary_entry(result,i);check(RARRAY_LEN(row)==RARRAY_LEN(old),"extra columns lost");for(long c=0;c<RARRAY_LEN(old);++c)if(c!=3)check(rb_ary_entry(row,c)==rb_ary_entry(old,c),"metadata identity changed");}
    check(equal(rb_ary_entry(rb_ary_entry(result,0),3),"alpha")&&equal(rb_ary_entry(rb_ary_entry(result,1),3),"beta"),"published bytes incorrect");}
int main(int argc,char**argv){
    check(argc==3,"case and Ruby fixture path required");const std::string name=argv[1];std::ifstream file(argv[2]);check(file.good(),"fixture missing");const std::string setup{std::istreambuf_iterator<char>(file),std::istreambuf_iterator<char>()};
    ruby_sysinit(&argc,&argv);RUBY_INIT_STACK;ruby_init();char exe[]="archive-fixture",nogems[]="--disable-gems",dashE[]="-e",nil[]="nil";char*options[]={exe,nogems,dashE,nil,nullptr};check(ruby_exec_node(ruby_options(4,options))==0,"MRI bootstrap");eval(setup.c_str());
    VALUE input=rb_gv_get("$input"),oldGlobal=rb_gv_get("$RGSS_SCRIPTS"),result=Qnil;
    rb_gc_register_address(&input);rb_gc_register_address(&oldGlobal);rb_gc_register_address(&result);sentinel=rb_gv_get("$archive_sentinel");rb_gc_register_address(&sentinel);
    int state=0;bool nativeFailed=false;
    if(name.rfind("validate-",0)==0){
        if(name=="validate-root")eval("$input=ArchiveHostile.new");
        else if(name=="validate-row")eval("$input[1]=ArchiveHostile.new");
        else if(name=="validate-short")eval("$input[1]=[:id,'Only name']");
        else if(name=="validate-name")eval("$input[1][1]=ArchiveHostile.new");
        else if(name=="validate-compressed")eval("$input[1][2]=ArchiveHostile.new");
        else if(name=="validate-nul")eval("$input[1][1]=\"a\\0b\"");
        else check(false,"unknown validate case");input=rb_gv_get("$input");state=RPGMRScriptArchive::validate(input);
        check(state!=0&&rb_obj_class(rb_errinfo())==(name=="validate-nul"?rb_eArgError:rb_eTypeError),"format error class/state");check(NUM2INT(rb_gv_get("$coercions"))==0,"type check coerced hostile object");check(rb_gv_get("$RGSS_SCRIPTS")==oldGlobal,"validation published");
    }else if(name.rfind("decode-",0)==0){
        size_t size=name=="decode-empty"?0:name=="decode-4095"?4095:name=="decode-4096"?4096:name=="decode-4097"?4097:name=="decode-8191"?8191:name=="decode-8192"?8192:name=="decode-8193"?8193:12;
        std::string bytes(size,'x');if(name=="decode-utf8")bytes="Español 日本語";if(name=="decode-binary")bytes=std::string("a\0\xff\0z",5);
        std::string zip=compressed(bytes);const bool invalid=name=="decode-truncated"||name=="decode-corrupt"||name=="decode-no-input";
        if(name=="decode-truncated")zip.resize(zip.size()-2);if(name=="decode-corrupt")zip[0]^=0x7f;if(name=="decode-no-input")zip.clear();
        try{NativeOwner owner;const std::string decoded=RPGMRScriptArchive::decode(zip.data(),zip.size(),9);check(!invalid&&decoded==bytes,"zlib bytes/boundary changed");}
        catch(const Exception&e){nativeFailed=true;check(invalid&&e.type==Exception::MKXPError&&e.msg.find("script 9")!=std::string::npos,"wrong native decode error");}
        check(nativeFailed==invalid&&live==0&&created==destroyed,"decode did not retire native owners");
    }else if(name=="runtime-name"||name=="runtime-source"||name=="runtime-row"){
        state=preparedPublish(input,&result);check(state==0,"initial publish failed");rb_gv_set("$runtime",result);
        eval(name=="runtime-name"?"$runtime[0][1]=nil":name=="runtime-source"?"$runtime[0][3]=ArchiveHostile.new":"$runtime[0]=nil");
        RPGMRScriptArchive::Entry entry{result,0,3,Qnil,Qnil};state=RPGMRScriptArchive::readEntry(entry);check(state!=0&&rb_obj_class(rb_errinfo())==rb_eTypeError&&NUM2INT(rb_gv_get("$coercions"))==0,"runtime reread not validated");
    }else{
        if(name=="frozen")eval("$input.each(&:freeze);$input.freeze");
        if(name=="empty-archive")eval("$input=[]");
        if(name=="string-first")failStringAt=1;if(name=="string-second"||name=="consume-second-failure")failStringAt=2;
        if(name=="array-first")failArrayAt=1;if(name=="array-second")failArrayAt=3;
        if(name=="store-second"||name=="consume-store-failure")failStoreAt=3;
        if(name=="late-decode"||name=="caller-late-decode")eval("$input[1][2]='corrupt'");
        if(name=="trace-raise"||name=="consume-trace-failure")eval("trace_var(:$RGSS_SCRIPTS) { |archive| $trace_complete=(archive.length==2 && archive.all?{|row| row[3].is_a?(String)});raise $archive_sentinel }");
        if(name=="gc-stress"||name=="finalizers"){
            collectDuringString=true;
            if(name=="gc-stress")eval("GC.stress=true");
            else eval("30.times { ObjectSpace.define_finalizer(Object.new,proc { $finalizer_hits+=1 }) };GC.start");
        }
        if(name=="caller-binary")eval("$input[0][2]=Zlib::Deflate.deflate('/[\\\\x7f-\\\\x9f]/')");
        if(name=="caller-explicit")eval("$input[0][2]=Zlib::Deflate.deflate(\"# encoding: UTF-8\\n/[\\\\x7f-\\\\x9f]/\")");
        if(name=="caller-native-std")normalizerFailure=1;if(name=="caller-native-unknown")normalizerFailure=2;
        input=rb_gv_get("$input");inspectConsumption=name.rfind("consume-",0)==0;
        if(name.rfind("caller-",0)==0){prepareCaller(input);result=input;state=NIL_P(rb_errinfo())?0:1;
            const bool failed=name=="caller-late-decode"||normalizerFailure;
            check((passed==0)==failed,"caller continued after preparation error");
            if(failed)check(state!=0&&rb_obj_class(rb_errinfo())==rb_eRuntimeError&&rb_gv_get("$RGSS_SCRIPTS")==oldGlobal,"caller native failure escaped or published");
            else {
                check(state==0&&equal(rb_ary_entry(rb_ary_entry(result,1),3),"beta"),"caller result");
                if(name=="caller-binary")check(equal(rb_ary_entry(rb_ary_entry(result,0),3),FIXTURE_MOBILE?"# encoding: ASCII-8BIT\n/[\\x7f-\\x9f]/":"/[\\x7f-\\x9f]/"),"caller encoding policy changed");
                if(name=="caller-explicit")check(equal(rb_ary_entry(rb_ary_entry(result,0),3),"# encoding: UTF-8\n/[\\x7f-\\x9f]/"),"explicit directive changed");
            }
        }else{
            try{state=preparedPublish(input,&result,name=="count-mismatch");}
            catch(const Exception&e){nativeFailed=true;check(name=="late-decode"&&e.type==Exception::MKXPError,"unexpected native prepare error");}
            if(name=="gc-stress")eval("GC.stress=false");
            if(nativeFailed||name=="string-first"||name=="string-second"||name=="array-first"||name=="array-second"||name=="store-second"||name=="consume-second-failure"||name=="consume-store-failure"||name=="count-mismatch"){
                check(nativeFailed||state!=0,"expected publication failure absent");check(rb_gv_get("$RGSS_SCRIPTS")==oldGlobal,"failure published partial archive");inputIntact(input);
                if(name=="count-mismatch")check(rb_obj_class(rb_errinfo())==rb_eArgError,"count mismatch error");else if(!nativeFailed)check(rb_errinfo()==sentinel,"injected Ruby cause changed");
            }else if(name=="trace-raise"||name=="consume-trace-failure"){
                check(state!=0&&rb_errinfo()==sentinel&&RTEST(rb_gv_get("$trace_complete")),"trace did not see complete archive / cause changed");
                VALUE observed=rb_gv_get("$RGSS_SCRIPTS");check(RARRAY_LEN(observed)==2,"trace global state not full archive");metadata(input,observed);inputIntact(input);
                eval("untrace_var(:$RGSS_SCRIPTS)");
            }else{
                check(state==0&&rb_gv_get("$RGSS_SCRIPTS")==result,"successful publication missing");if(name=="empty-archive")check(RARRAY_LEN(result)==0,"empty archive");else{metadata(input,result);inputIntact(input);}
                if(name=="finalizers")check(NUM2INT(rb_gv_get("$finalizer_hits"))>0,"finalizers not exercised");
            }
        }
        check(live==0&&created==destroyed,"Ruby/native error bypassed owner destructor");
    }
    rb_set_errinfo(Qnil);const auto count=rb_gc_count();rb_gc_start();check(rb_gc_count()>count,"GC inactive");
    rb_gc_unregister_address(&input);rb_gc_unregister_address(&oldGlobal);rb_gc_unregister_address(&result);rb_gc_unregister_address(&sentinel);check(ruby_cleanup(0)==0,"MRI cleanup failed");
    std::printf("PASS %s owners=%u/%u constructors=%u arrays=%u stores=%u\n",name.c_str(),created,destroyed,stringCalls,arrayCalls,storeCalls);return 0;
}
