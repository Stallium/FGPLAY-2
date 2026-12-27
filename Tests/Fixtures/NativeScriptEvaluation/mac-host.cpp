#include <ruby.h>
#include <ruby/encoding.h>
#include <ruby/version.h>
#define RAPI_MAJOR 3
#define RAPI_MINOR 4
#define RAPI_FULL 340
#include "script-evaluation.h"
#include "exception-report.h"
#include "ownership.h"
#include <vector>
#include <map>
#include <sstream>
#include <fstream>
#include <iterator>
#include <cstring>

struct Config { std::vector<std::string> postloadScripts; };
struct Runtime { Config config; bool rqTerm=false; };
static std::vector<std::string> telemetry,dialogs,debugLog,diskReads;
struct EventThread { void enqueueTelemetry(const char *p,size_t n){telemetry.emplace_back(p,n);} };
struct SharedState {Runtime runtime;EventThread events;Runtime &rtData(){return runtime;}EventThread &eThread(){return events;}};
static SharedState sharedState;static SharedState *shState=&sharedState;
static VALUE topSelf=Qnil;
static std::map<std::string,std::string> diskScripts;
static bool cancelAfterFirstRead;
static bool readFileSDL(const char *filename,std::string &data) {
    diskReads.emplace_back(filename);auto item=diskScripts.find(filename);
    if(item==diskScripts.end())return false;
    data=item->second;
    if(cancelAfterFirstRead&&diskReads.size()==1)sharedState.runtime.rqTerm=true;
    return true;
}
struct DebugWriter {template<class T>DebugWriter &operator<<(const T &item){std::ostringstream text;text<<item;debugLog.push_back(text.str());return *this;}};
static DebugWriter Debug(){return {};}
static void showMsg(const std::string &message){dialogs.push_back(message);}
struct Names {
    std::map<std::string,std::string> values;
    std::string value(const std::string &key,const std::string &fallback)const {
        auto found=values.find(key);return found==values.end()?fallback:found->second;
    }
};
struct BacktraceData {Names scriptNames;};
enum {Reset=0};
struct RubyData {VALUE exc[1];};static RubyData rubyData;
static RubyData *getRbData(){return &rubyData;}
static bool processReset(bool){fixture::fail("unexpected reset in synthetic case");}
#include "mac-callers.inc"
static VALUE executeRuby(const std::string &source,int *state) {
    return RPGMRRubyScriptEvaluation::bytes(Qnil,source.data(),source.size(),"mac-fixture.rb",14,rb_utf8_str_new,state);
}
int main(int argc,char **argv) {
    fixture::check(argc==3,"case + Ruby fixture required");
    const std::string name=argv[1];
    std::ifstream input(argv[2]);fixture::check(input.good(),"hostile Ruby source open failed");
    const std::string hostile(std::istreambuf_iterator<char>(input),{});
    ruby_sysinit(&argc,&argv);RUBY_INIT_STACK;ruby_init();
    char executable[]="mac-callers-fixture",nogems[]="--disable-gems",dashE[]="-e",nil[]="nil";
    char *options[]={executable,nogems,dashE,nil,nullptr};
    fixture::check(ruby_exec_node(ruby_options(4,options))==0,"MRI bootstrap failed");
    rubyData.exc[Reset]=rb_eSyntaxError;
    int state=0;executeRuby(hostile,&state);fixture::check(!state,"hostile formatter setup");
    resetScriptEvalBreadcrumbs();const auto gcBefore=rb_gc_count();
    if(name=="custom-missing"||name=="custom-empty"||name=="custom-runtime"||name=="custom-syntax"||name=="custom-hostile") {
        const std::string path="custom Ñ 日本語.rb";
        if(name=="custom-empty")diskScripts[path]="";
        if(name=="custom-runtime")diskScripts[path]="raise 'custom runtime'";
        if(name=="custom-syntax")diskScripts[path]="def broken(";
        if(name=="custom-hostile")diskScripts[path]="raise ScriptFixtureHostileError";
        {fixture::Owner outside("custom outer");state=runCustomScript(path);}
        if(name=="custom-empty")fixture::check(!state&&lastCompletedScriptBreadcrumbSet&&!currentScriptBreadcrumbSet,"empty custom script not completed");
        else {
            fixture::check(state!=0,"custom error returned success");
            fixture::check(!lastCompletedScriptBreadcrumbSet,"failed custom script marked completed");
            if(name=="custom-missing")fixture::check(rb_obj_class(rb_errinfo())==rb_eLoadError,"missing custom not LoadError");
            else fixture::check(currentScriptBreadcrumbSet&&currentScriptBreadcrumb.filename==path,"failed custom breadcrumb missing");
        }
    } else if(name=="postload-once"||name=="postload-firstfail"||name=="postload-cancel-before"||name=="postload-cancel-between") {
        auto &conf=sharedState.runtime.config;conf.postloadScripts={"post-one.rb","post-two.rb"};
        diskScripts["post-one.rb"]="nil";diskScripts["post-two.rb"]="nil";
        if(name=="postload-firstfail")diskScripts.erase("post-one.rb");
        if(name=="postload-cancel-before")sharedState.runtime.rqTerm=true;
        if(name=="postload-cancel-between")cancelAfterFirstRead=true;
        state=runConfiguredPostloadScriptsIfNeeded();
        if(name=="postload-once") {
            fixture::check(!state&&configuredPostloadScriptsExecuted&&diskReads.size()==2,"successful postload flag/order");
            fixture::check(!runConfiguredPostloadScriptsIfNeeded()&&diskReads.size()==2,"postload executed twice");
        } else {
            fixture::check(!configuredPostloadScriptsExecuted,"failed/canceled postload marked executed");
            fixture::check(diskReads.size()==(name=="postload-cancel-before"?0U:1U),"postload continued past failure/cancel");
            fixture::check((state!=0)==(name=="postload-firstfail"),"cancel/failure return state conflated");
        }
    } else if(name=="breadcrumb-failure"||name=="breadcrumb-hostile") {
        auto good=makeScriptEvalBreadcrumb("game",0,"good","000:good.rb");
        auto bad=makeScriptEvalBreadcrumb("game",1,"failed","001:failed.rb");
        evalSourceWithBreadcrumb("nil",good.filename,good,&state);
        fixture::check(!state&&lastCompletedScriptBreadcrumb.name=="good","initial completed breadcrumb absent");
        evalSourceWithBreadcrumb(name=="breadcrumb-hostile"?"raise ScriptFixtureHostileError":"raise 'failed'",bad.filename,bad,&state);
        fixture::check(state&&currentScriptBreadcrumbSet&&currentScriptBreadcrumb.name=="failed"&&lastCompletedScriptBreadcrumb.name=="good",
            "failed breadcrumb overwrote last completed");
        VALUE original=rb_errinfo();logCurrentScriptExceptionBreadcrumb();fixture::check(rb_errinfo()==original,"breadcrumb formatter changed original cause");
    } else if(name=="rgss-main-error"||name=="rgss-main-cancel"||name=="rgss-main-success") {
        rb_define_singleton_method(rb_cObject,"__fixture_rgss_main",RUBY_METHOD_FUNC(fixture_rgssMain),0);
        sharedState.runtime.config.postloadScripts={"post.rb"};
        if(name!="rgss-main-error")diskScripts["post.rb"]="nil";
        if(name=="rgss-main-cancel")sharedState.runtime.rqTerm=true;
        executeRuby("$entered_block=0; Object.__fixture_rgss_main { $entered_block+=1 }",&state);
        fixture::check(NUM2INT(rb_gv_get("$entered_block"))==(name=="rgss-main-success"?1:0),"rgss_main entered block after failure/cancel");
        fixture::check((state!=0)==(name=="rgss-main-error"),"rgss_main jump/cancel behavior changed");
        if(state)fixture::check(rb_obj_class(rb_errinfo())==rb_eLoadError,"rgss_main did not propagate exact pending cause");
    } else if(name=="show-hostile"||name=="show-frozen") {
        executeRuby(name=="show-hostile"?"raise ScriptFixtureHostileError":"raise ScriptFixtureFrozenError",&state);
        fixture::check(state!=0,"show fixture did not raise");VALUE original=rb_errinfo();BacktraceData bt;
        showExc(original,bt);
        fixture::check(rb_errinfo()==original&&dialogs.size()==1&&!debugLog.empty(),"showExc cause/dialog/debug lost");
        fixture::check(dialogs[0].find('\x1b')==std::string::npos,"terminal escapes leaked into dialog");
        fixture::check(dialogs[0].find(name=="show-hostile"?"Exception details are unavailable.":"mensaje español y 日本語")!=std::string::npos,"showExc fallback/detail changed");
    } else fixture::fail("unknown Mac caller case");
    fixture::check(!fixture::liveOwners&&fixture::constructedOwners==fixture::destroyedOwners,"Mac outer native owner skipped");
    rb_set_errinfo(Qnil);rb_gc_start();fixture::check(rb_gc_count()>gcBefore,"GC inactive");
    fixture::check(ruby_cleanup(0)==0,"MRI cleanup failed");
    std::printf("PASS %s MRI=%s state=%d diskReads=%zu telemetry=%zu dialogs=%zu\n",name.c_str(),ruby_version,state,diskReads.size(),telemetry.size(),dialogs.size());
}
