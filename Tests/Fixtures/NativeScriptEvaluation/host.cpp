#include <ruby.h>
#include <ruby/version.h>
#define RAPI_MAJOR 3
#define RAPI_MINOR 4
#include "script-evaluation.h"
#include "exception-report.h"
#include "ownership.h"
#include <fstream>
#include <iterator>
#include <cstring>

static unsigned stringCalls, failStringAt;
static bool rawStrings;
static VALUE makeString(const char *bytes,long length) {
    ++stringCalls;
    if (stringCalls==failStringAt) rb_raise(rb_eNoMemError,"injected string allocation %u",stringCalls);
    return rawStrings?rb_str_new(bytes,length):rb_utf8_str_new(bytes,length);
}
static bool stringEquals(VALUE value,const std::string &expected) {
    return RB_TYPE_P(value,T_STRING) && RSTRING_LEN(value)==static_cast<long>(expected.size()) &&
           !std::memcmp(RSTRING_PTR(value),expected.data(),expected.size());
}
static VALUE evaluateOwned(const std::string &source,const std::string &filename,int *state) {
    fixture::Owner script(source), name(filename);
    VALUE result=RPGMRRubyScriptEvaluation::bytes(Qnil,script.bytes.data(),script.bytes.size(),
        name.bytes.data(),name.bytes.size(),makeString,state);
    if (*state) throw fixture::RubyEvaluationFailed(*state);
    return result;
}
static std::string readFile(const char *path) {
    std::ifstream file(path,std::ios::binary);
    fixture::check(file.good(),"Ruby fixture open failed");
    return std::string(std::istreambuf_iterator<char>(file),std::istreambuf_iterator<char>());
}
static void checkError(int state,VALUE klass,const char *message) {
    fixture::check(state!=0 && rb_obj_class(rb_errinfo())==klass,message);
}
int main(int argc,char **argv) {
    fixture::check(argc==3,"case and Ruby fixture arguments required");
    const std::string name=argv[1];
    const std::string rubyFixture=readFile(argv[2]);
    ruby_sysinit(&argc,&argv); RUBY_INIT_STACK; ruby_init();
    char executable[]="script-evaluation-fixture",nogems[]="--disable-gems",dashE[]="-e",empty[]="nil";
    char *options[]={executable,nogems,dashE,empty,nullptr};
    fixture::check(ruby_exec_node(ruby_options(4,options))==0,"MRI bootstrap failed");
    const auto gcBefore=rb_gc_count();
    VALUE result=Qnil;
    int state=0;
    const std::string filename="fixtures/Ñandú 日本語.rb";
    bool expectedFailure=false, caughtNative=false;
    if (name=="utf8") {
        result=evaluateOwned("['Español 日本語', __FILE__]",filename,&state);
        fixture::check(RB_TYPE_P(result,T_ARRAY)&&stringEquals(rb_ary_entry(result,0),"Español 日本語")&&
            stringEquals(rb_ary_entry(result,1),filename),"UTF8 bytes or filename changed");
    } else if (name=="raw") {
        rawStrings=true;
        std::string source="'"; source+=static_cast<char>(0xff); source+="'";
        result=evaluateOwned(source,filename,&state);
        fixture::check(stringEquals(result,std::string(1,static_cast<char>(0xff))),"raw source byte changed");
    } else if (name=="empty") {
        result=evaluateOwned("","",&state);
        fixture::check(state==0&&result==Qnil&&stringCalls==2,"nonnull empty source/filename failed");
    } else if (name=="values") {
        VALUE source=rb_utf8_str_new_cstr("__FILE__"),file=rb_utf8_str_new(filename.data(),filename.size());
        result=RPGMRRubyScriptEvaluation::values(Qnil,source,file,&state);
        fixture::check(state==0&&stringCalls==0&&stringEquals(result,filename),"values evaluator changed filename");
    } else if (name=="named") {
        result=RPGMRRubyScriptEvaluation::named(Qnil,rb_utf8_str_new_cstr("__FILE__"),filename.data(),filename.size(),makeString,&state);
        fixture::check(state==0&&stringCalls==1&&stringEquals(result,filename),"named evaluator changed filename");
    } else if (name=="null-state-success" || name=="null-state-error") {
        const char *script=name=="null-state-success"?"42":"raise 'null-state-error'";
        result=RPGMRRubyScriptEvaluation::bytes(Qnil,script,std::strlen(script),"fixture",7,makeString,nullptr);
        if(name=="null-state-success") fixture::check(NUM2INT(result)==42,"null-state successful result lost");
        else fixture::check(rb_obj_class(rb_errinfo())==rb_eRuntimeError,"null-state error escaped or disappeared");
    } else if (name=="large-source" || name=="large-filename" || name=="large-named") {
        const auto huge=static_cast<size_t>(LONG_MAX)+1;
        if(name=="large-named") result=RPGMRRubyScriptEvaluation::named(Qnil,Qnil,"x",huge,makeString,&state);
        else result=RPGMRRubyScriptEvaluation::bytes(Qnil,"x",name=="large-source"?huge:1,
            "x",name=="large-filename"?huge:1,makeString,&state);
        checkError(state,rb_eArgError,"oversized input not rejected with ArgumentError");
        fixture::check(stringCalls==0,"oversized input touched StringConstructor");
    } else if (name=="missing") {
        state=RPGMRRubyScriptEvaluation::missingFile(filename.c_str());
        checkError(state,rb_eLoadError,"missing file must return LoadError state");
    } else if (name=="syntax" || name=="runtime" || name=="string-first" || name=="string-second") {
        expectedFailure=true;
        if(name=="string-first") failStringAt=1;
        if(name=="string-second") failStringAt=2;
        try { evaluateOwned(name=="syntax"?"def broken(":"raise 'runtime-owned'",filename,&state); }
        catch(const fixture::RubyEvaluationFailed &) { caughtNative=true; }
        fixture::check(caughtNative,"Ruby state did not become a C++ throw after protect returned");
        checkError(state,name=="syntax"?rb_eSyntaxError:name=="runtime"?rb_eRuntimeError:rb_eNoMemError,
            "wrong evaluation exception class");
        if(name=="runtime") {
            int reportState=0;VALUE error=rb_errinfo();
            VALUE report=RPGMRRubyExceptionReport::collect(error,&reportState);
            fixture::check(reportState==0&&rb_errinfo()==error,"runtime error formatter changed pending error");
            VALUE frames=rb_ary_entry(report,2);
            fixture::check(RARRAY_LEN(frames)>0,"runtime error filename backtrace absent");
            std::string first(RSTRING_PTR(rb_ary_entry(frames,0)),RSTRING_LEN(rb_ary_entry(frames,0)));
            fixture::check(first.find(filename+":1:")==0,"error backtrace filename changed");
        }
    } else if (name=="formatter-hostile" || name=="formatter-nil" || name=="formatter-frozen") {
        evaluateOwned(rubyFixture,"hostile_formatters.rb",&state);
        const char *className=name=="formatter-hostile"?"ScriptFixtureHostileError":
                              name=="formatter-nil"?"ScriptFixtureNilError":"ScriptFixtureFrozenError";
        std::string script=std::string("raise ")+className+", 'original'";
        expectedFailure=true;
        try { evaluateOwned(script,filename,&state); }
        catch(const fixture::RubyEvaluationFailed &) { caughtNative=true; }
        fixture::check(caughtNative&&state!=0,"malicious exception did not reach protected state");
        VALUE error=rb_errinfo();int collectState=0;
        VALUE report=RPGMRRubyExceptionReport::collect(error,&collectState);
        fixture::check(collectState==0 && rb_errinfo()==error && RB_TYPE_P(report,T_ARRAY),"formatter escaped/changed pending error");
        const std::string alert=RPGMRRubyExceptionReport::alertDetail(report);
        fixture::check(alert==(name=="formatter-frozen"?"mensaje español y 日本語":"Exception details are unavailable."),
            "protected formatter fallback changed");
        VALUE frames=rb_ary_entry(report,2);
        fixture::check(RARRAY_LEN(frames)==(name=="formatter-nil"?0:1),"backtrace filtered frozen/nil incorrectly");
        if(name=="formatter-frozen") fixture::check(stringEquals(rb_ary_entry(report,3),"\x1b[31mfull log only\x1b[0m"),"full log was changed/lost");
    } else fixture::fail("unknown case");
    fixture::check(!fixture::liveOwners && fixture::constructedOwners==fixture::destroyedOwners,"external std::string owner destructor skipped");
    rb_set_errinfo(Qnil);
    rb_gc_start();fixture::check(rb_gc_count()>gcBefore,"GC inactive after MRI bootstrap");
    const auto gcAfter=rb_gc_count();
    fixture::check(ruby_cleanup(0)==0,"MRI cleanup failed");
    std::printf("PASS %s MRI=%s state=%d expectedFailure=%d stringCalls=%u owners=%u/%u GC=%zu->%zu\n",
        name.c_str(),ruby_version,state,expectedFailure,stringCalls,fixture::constructedOwners,fixture::destroyedOwners,gcBefore,gcAfter);
}
