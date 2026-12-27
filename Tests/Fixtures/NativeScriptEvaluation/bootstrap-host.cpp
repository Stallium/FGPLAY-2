#include <ruby.h>
#include <ruby/version.h>
#define RAPI_MAJOR 3
#define RAPI_MINOR 4
#include "script-evaluation.h"
#include "exception-report.h"
#include "ownership.h"
#include <vector>
#include <map>
#include <cstring>
#include <fstream>
#include <iterator>

// Dependency seams only. The complete bootstrap namespace below is unchanged product code.
struct Config { std::vector<std::string> preloadScripts,postloadScripts; int rgssVersion=1; };
struct Runtime { Config config; bool rqTerm=false; };
struct SharedState { Runtime runtime; Runtime &rtData(){return runtime;} };
static SharedState sharedState; static SharedState *shState=&sharedState;
static std::map<std::string,std::string> diskScripts;
static std::vector<std::string> diskReads,logs;
static std::string bundledSource="nil";
static unsigned mkxpStringCalls;
static bool bundledMissing=false,postloadEnabled=true;
static bool readFileSDL(const char *filename,std::string &data) {
    diskReads.emplace_back(filename);auto item=diskScripts.find(filename);
    if(item==diskScripts.end())return false;
    data=item->second;return true;
}
static VALUE mkxp_str_new(const char *p,long size) { ++mkxpStringCalls;return rb_str_new(p,size); }
static void mkxp_debugLog(const char *tag,const char *,const char *text) { logs.emplace_back(std::string(tag)+":"+text); }
struct DebugWriter { template<class T> DebugWriter &operator<<(const T &){return *this;} };
static DebugWriter Debug(){return {};}
static bool mkxp_getPostloadEnabled(){return postloadEnabled;}
namespace mkxp_fs {
static std::string contentsOfAssetAsString(const char *,const char *) {
    if(bundledMissing)throw std::runtime_error("fixture asset missing");
    return bundledSource;
}
}
struct Exception:std::runtime_error {
    enum {MKXPError};
    Exception(int,const char *,const char *name,const char *detail):std::runtime_error(std::string(name)+": "+detail){}
};
#include "bootstrap.inc"
#include "optional-error.inc"
using namespace mkxp::ScriptBootstrap;

static void setupRuby(const std::string &source) {
    int state=0;
    RPGMRRubyScriptEvaluation::bytes(Qnil,source.data(),source.size(),"setup.rb",8,rb_utf8_str_new,&state);
    fixture::check(state==0,"fixture Ruby setup failed");
}
static bool logged(const char *needle) {
    for(const auto &line:logs) if(line.find(needle)!=std::string::npos)return true;
    return false;
}
static VALUE rubyValue(const std::string &source) {
    int state=0;
    VALUE value=RPGMRRubyScriptEvaluation::bytes(Qnil,source.data(),source.size(),"selector-fixture.rb",19,rb_utf8_str_new,&state);
    fixture::check(state==0,"selector Ruby setup failed");return value;
}
static void optionalDecision(const char *profile,const char *script,VALUE error,bool expected,VALUE previous) {
    RPGMRRubyExceptionReport::restoreError(previous);
    fixture::check(isKnownOptionalNativeScriptError(profile,script,error)==expected,"optional-script allowlist result changed");
    fixture::check(rb_errinfo()==previous,"optional-script formatter changed caller pending error");
}
int main(int argc,char **argv) {
    fixture::check(argc==3,"case + Ruby fixture required");
    const std::string name=argv[1];
    std::ifstream file(argv[2],std::ios::binary);fixture::check(file.good(),"hostile Ruby fixture open");
    const std::string hostile(std::istreambuf_iterator<char>(file),{});
    ruby_sysinit(&argc,&argv);RUBY_INIT_STACK;ruby_init();
    char exe[]="bootstrap-real-fixture",nogems[]="--disable-gems",dashE[]="-e",nil[]="nil";
    char *options[]={exe,nogems,dashE,nil,nullptr};
    fixture::check(ruby_exec_node(ruby_options(4,options))==0,"MRI bootstrap failed");
    setEvalReceiver(reinterpret_cast<void *>(Qnil));
    setenv("MKXPZ_CERTIFIED_RUNTIME_PROFILE","pokemon_uranium",1);
    setupRuby(hostile);
    VALUE previous=rb_exc_new2(rb_eRuntimeError,"caller-original-error");
    rb_gc_register_address(&previous);
    RPGMRRubyExceptionReport::restoreError(previous);
    const auto gcBefore=rb_gc_count();
    unsigned expectedThrows=0,nativeThrows=0;
    if(name=="wrapper-named-success"||name=="wrapper-source-success"||name=="wrapper-named-error"||name=="wrapper-source-error") {
        const bool named=name.find("named")!=std::string::npos;
        const bool error=name.find("error")!=std::string::npos;
        std::string code=error?"raise 'wrapper failure'":"__FILE__";
        const char *filename="named Ñ 日本語.rb";
        int state=0; bool caught=false;
        try {
            fixture::Owner outer(code);
            if(named) {
                VALUE source=rb_utf8_str_new(outer.bytes.data(),outer.bytes.size());
                evalRubyStringNamed(reinterpret_cast<void *>(source),filename,&state);
            } else evalRubySource(outer.bytes,filename,&state);
            if(state)throw fixture::RubyEvaluationFailed(state);
        } catch(const fixture::RubyEvaluationFailed &) {caught=true;}
        fixture::check(caught==error,"new bootstrap wrapper did not propagate protected state");
        fixture::check(mkxpStringCalls==(named?0U:2U),"source wrapper encoding constructor policy changed");
        if(error)fixture::check(rb_obj_class(rb_errinfo())==rb_eRuntimeError,"new wrapper error class changed");
        else {
            // Observe filename through an actual Ruby side effect rather than ignored void result.
            std::string record="$wrapper_filename=__FILE__";
            if(named)evalRubyStringNamed(reinterpret_cast<void *>(rb_utf8_str_new_cstr(record.c_str())),filename,&state);
            else evalRubySource(record,filename,&state);
            VALUE value=rb_gv_get("$wrapper_filename");
            fixture::check(state==0 && RB_TYPE_P(value,T_STRING)&&RSTRING_LEN(value)==static_cast<long>(std::strlen(filename))&&
                !std::memcmp(RSTRING_PTR(value),filename,std::strlen(filename)),"new wrapper filename bytes changed");
        }
    } else if(name=="wrapper-source-raw") {
        std::string code="$wrapper_raw='";code+=static_cast<char>(0xff);code+="'";
        int state=0;evalRubySource(code,"raw-wrapper.rb",&state);
        VALUE value=rb_gv_get("$wrapper_raw");
        fixture::check(state==0&&RB_TYPE_P(value,T_STRING)&&RSTRING_LEN(value)==1&&
            static_cast<unsigned char>(RSTRING_PTR(value)[0])==0xff&&mkxpStringCalls==2,"source wrapper truncated/reencoded raw byte");
    } else if(name=="optional-load-allowlist") {
        VALUE load=rb_exc_new2(rb_eLoadError,"unavailable native DLL");
        for(const char *script:{"RGSS Linker","F-Mod","DiscordRichPresence"})optionalDecision(nullptr,script,load,true,previous);
        for(const char *script:{"RGSS Linker extra","f-mod","DiscordRichPresence ","arbitrary native"})optionalDecision("pokemon_uranium",script,load,false,previous);
        optionalDecision(nullptr,"F-Mod",rb_exc_new2(rb_eRuntimeError,"LoadError"),false,previous);
        setupRuby("$load_formatter_calls=0");
        VALUE hostileLoad=rubyValue("LoadError.new('native').tap { |e| def e.message; $load_formatter_calls+=1; raise 'must not format'; end }");
        optionalDecision(nullptr,"F-Mod",hostileLoad,true,previous);
        fixture::check(NUM2INT(rb_gv_get("$load_formatter_calls"))==0,"LoadError allowlist invoked message formatter");
    } else if(name=="optional-syntax-boundary") {
        VALUE error=rb_exc_new2(rb_eSyntaxError,"prefix undefined (?...) sequence suffix");
        optionalDecision("pokemon_uranium","GENERATE WIKI PAGES",error,true,previous);
        optionalDecision(nullptr,"GENERATE WIKI PAGES",error,false,previous);
        optionalDecision("pokemon_z","GENERATE WIKI PAGES",error,false,previous);
        optionalDecision("pokemon_uranium","GENERATE WIKI PAGES extra",error,false,previous);
        optionalDecision("pokemon_uranium","GENERATE WIKI PAGES",rb_exc_new2(rb_eSyntaxError,"other syntax error"),false,previous);
    } else if(name=="optional-type-boundary") {
        VALUE error=rb_exc_new2(rb_eTypeError,"prefix superclass mismatch suffix");
        optionalDecision(nullptr,"BW_Bag",error,true,previous);
        optionalDecision("pokemon_uranium","BW_Bag extra",error,false,previous);
        optionalDecision(nullptr,"BW_Bag",rb_exc_new2(rb_eTypeError,"other type error"),false,previous);
        optionalDecision(nullptr,"BW_Bag",rb_exc_new2(rb_eRuntimeError,"superclass mismatch"),false,previous);
    } else if(name=="optional-null") {
        optionalDecision("pokemon_uranium","BW_Bag",Qnil,false,previous);
        optionalDecision("pokemon_uranium",nullptr,rb_exc_new2(rb_eLoadError,"native"),false,previous);
    } else if(name.find("optional-formatter-")==0) {
        const std::string mode=name.substr(std::strlen("optional-formatter-"));
        const std::string value=mode=="raise"?"raise 'formatter raises'":mode=="nil"?"nil":mode=="type"?"17":
            mode=="hostile"?"Object.new.tap { |o| def o.to_str; $optional_coercions+=1; raise 'hostile coercion'; end }":
            mode=="nul"?"\"superclass mismatch\\0tail\"":"'superclass mismatch'.freeze";
        setupRuby("$optional_coercions=0");
        VALUE error=rubyValue("TypeError.new('original').tap { |e| def e.message; "+value+"; end }");
        optionalDecision(nullptr,"BW_Bag",error,mode=="frozen",previous);
        fixture::check(NUM2INT(rb_gv_get("$optional_coercions"))==0,"optional policy coerced hostile non-string message");
    } else if(name.find("bundled-")==0) {
        const bool required=name.find("required")!=std::string::npos;
        const std::string mode=name.substr(name.find_last_of('-')+1);
        const char *script=required?"pokemon_graphics_compat":"pokemon_online_stubs";
        if(mode=="runtime")bundledSource="raise 'bundled-runtime'";
        else if(mode=="syntax")bundledSource="def broken(";
        else if(mode=="hostile")bundledSource="raise ScriptFixtureHostileError, 'original'";
        else if(mode=="empty")bundledSource="";
        else if(mode=="missing")bundledMissing=true;
        else fixture::check(mode=="success","unknown bundled case");
        expectedThrows=required&&mode!="success";
        try {
            fixture::Owner outer("bundled outer owner");
            runBundledScript("Postload",script,"POSTLOAD");
        } catch(const Exception &) {++nativeThrows;}
        fixture::check(nativeThrows==expectedThrows,"bundled required/optional boundary changed");
        fixture::check(rb_errinfo()==previous,"bundled did not restore caller pending exception");
        fixture::check(logged(mode=="success"?"OK ":mode=="empty"?"EMPTY content":mode=="missing"?"CXX EXC":"FAILED "),
            "bundled status log missing");
        fixture::check(logged("REQUIRED_PATCH_FAILED")==static_cast<bool>(expectedThrows),"required failure log changed");
    } else if(name=="config-missing"||name=="config-empty"||name=="config-runtime"||name=="config-syntax") {
        const std::string path="configured/espacio Ñ.rb";
        if(name=="config-empty")diskScripts[path]="";
        if(name=="config-runtime")diskScripts[path]="raise 'configured runtime'";
        if(name=="config-syntax")diskScripts[path]="def broken(";
        int state=runConfigScript(path);
        if(name=="config-empty")fixture::check(state==0,"empty configured file is valid Ruby");
        else fixture::check(state!=0&&rb_obj_class(rb_errinfo())==(name=="config-missing"?rb_eLoadError:name=="config-runtime"?rb_eRuntimeError:rb_eSyntaxError),
            "configured failure not propagated as Ruby state");
        fixture::check(diskReads.size()==1&&diskReads[0]==path,"configured path not respected");
    } else if(name=="config-pre-post-distinct"||name=="config-pre-firstfail"||name=="config-post-firstfail"||name=="config-terminated") {
        Config conf;conf.preloadScripts={"pre-one.rb","pre-two.rb"};conf.postloadScripts={"post-one.rb","post-two.rb"};
        for(const auto &path:conf.preloadScripts)diskScripts[path]="$order ||= []; $order << '"+path+"'";
        for(const auto &path:conf.postloadScripts)diskScripts[path]="$order ||= []; $order << '"+path+"'";
        if(name=="config-terminated") {
            sharedState.runtime.rqTerm=true;
            fixture::check(loadConfigPreloadScripts(conf)==0&&loadConfigPostloadScripts(conf)==0&&diskReads.empty(),"terminated config performed reads");
        } else if(name=="config-pre-post-distinct") {
            fixture::check(loadConfigPreloadScripts(conf)==0&&loadConfigPostloadScripts(conf)==0,"pre/post config failed");
            fixture::check(diskReads==std::vector<std::string>({"pre-one.rb","pre-two.rb","post-one.rb","post-two.rb"}),"pre/post paths/order mixed");
            VALUE order=rb_gv_get("$order");fixture::check(RARRAY_LEN(order)==4,"config execution order absent");
        } else {
            const bool pre=name=="config-pre-firstfail";
            const std::string first=pre?"pre-one.rb":"post-one.rb";
            diskScripts.erase(first);
            fixture::check((pre?loadConfigPreloadScripts(conf):loadConfigPostloadScripts(conf))!=0&&diskReads==std::vector<std::string>({first}),
                "config continued after first failure");
        }
    } else if(name=="required-list") {
        const char *required[]={"platform_compat","pokemon_compat","win32_wrap","mkxp_wrap","pokemon_input","pokemon_graphics_compat"};
        for(const char *script:required)fixture::check(isRequiredCompatibilityScript(script),"Pokemon required script missing");
        fixture::check(!isRequiredCompatibilityScript("pokemon_online_stubs"),"optional online hook became required");
        setenv("MKXPZ_CERTIFIED_RUNTIME_PROFILE","generic_xp_mri18",1);
        fixture::check(isRequiredCompatibilityScript("platform_compat")&&!isRequiredCompatibilityScript("pokemon_input"),"generic XP required profile wrong");
        unsetenv("MKXPZ_CERTIFIED_RUNTIME_PROFILE");
        fixture::check(!isRequiredCompatibilityScript("platform_compat"),"uncertified profile became required");
    } else fixture::fail("unknown bootstrap case");
    fixture::check(!fixture::liveOwners&&fixture::constructedOwners==fixture::destroyedOwners,"native owner skipped on Ruby/native failure");
    rb_set_errinfo(Qnil);rb_gc_start();fixture::check(rb_gc_count()>gcBefore,"GC inactive");
    rb_gc_unregister_address(&previous);previous=Qnil;
    rb_gc_unregister_address(&g_topSelf);
    fixture::check(ruby_cleanup(0)==0,"MRI cleanup failed");
    std::printf("PASS %s MRI=%s nativeThrows=%u/%u owners=%u/%u diskReads=%zu\n",name.c_str(),ruby_version,
        nativeThrows,expectedThrows,fixture::constructedOwners,fixture::destroyedOwners,diskReads.size());
}
