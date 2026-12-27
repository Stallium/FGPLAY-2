#include "binding-util.h"
#ifndef RPGMR_EXCEPTION_REPORT_HEADER
#define RPGMR_EXCEPTION_REPORT_HEADER "exception-report.h"
#endif
#include RPGMR_EXCEPTION_REPORT_HEADER
#include <dlfcn.h>
#include <signal.h>
#include <pthread.h>
#include <cstdlib>
#include <cstdio>

static char *readFixture(const char *path) {
    FILE *f=fopen(path,"rb"); if(!f)return nullptr;
    if(fseek(f,0,SEEK_END)){fclose(f);return nullptr;}
    long size=ftell(f); rewind(f); if(size<0){fclose(f);return nullptr;}
    char *buffer=(char*)malloc((size_t)size+1);
    if(!buffer){fclose(f);return nullptr;}
    size_t count=fread(buffer,1,(size_t)size,f); fclose(f);
    if(count!=(size_t)size){free(buffer);return nullptr;}buffer[size]=0;return buffer;
}
static int fail(const char *stage,int state) {
    fprintf(stderr,"FAIL stage=%s state=%d\n",stage,state);return 1;
}
struct ProtectedCollect {
    VALUE exc;
    VALUE report;
    int state;
};
static VALUE collectOuter(VALUE opaque) {
    ProtectedCollect *call=reinterpret_cast<ProtectedCollect*>(opaque);
    call->report=RPGMRRubyExceptionReport::collect(call->exc,&call->state);
    return call->report;
}
#if RAPI_MAJOR == 1 && RAPI_MINOR == 8
static bool hostileErrinfoTrace(bool negative) {
    int setupState=0;
    rb_eval_string_protect("Object.class_eval { remove_method(:pbGetExceptionMessage) } rescue nil; $trace_hits=0; $report_exc=RuntimeError.new('trace-original'); trace_var(:'$!') { $trace_hits += 1; raise 'trace-restoration-failed' }",&setupState);
    if(setupState)return false;
    VALUE exc=rb_gv_get("$report_exc");
    // Do not trigger the hostile Ruby callback while arranging the fixture.
    ruby_errinfo=exc;
    ProtectedCollect call={exc,Qnil,-1};int outerState=0;
    rb_protect(collectOuter,reinterpret_cast<VALUE>(&call),&outerState);
    bool same=ruby_errinfo==exc;
    long hits=NUM2LONG(rb_gv_get("$trace_hits"));
    // The callback remains registered for this direct restoration control.
    ruby_errinfo=exc;bool directSame=ruby_errinfo==exc;
    long afterHits=NUM2LONG(rb_gv_get("$trace_hits"));
    int removeState=0;rb_eval_string_protect("untrace_var(:'$!')",&removeState);
    bool good=removeState==0 && directSame && afterHits==hits &&
        (negative ? outerState!=0 && !same && hits>0 : outerState==0 && call.state==0 && same && hits==0 && TYPE(call.report)==T_ARRAY);
    printf("TRACE_ERRINFO negative=%d outerState=%d innerState=%d errinfoSame=%d traceHits=%ld directControlSame=%d directTraceDelta=%ld untraceState=%d pass=%d\n",negative,outerState,call.state,same,hits,directSame,afterHits-hits,removeState,good);
    ruby_errinfo=Qnil;
    return good;
}
#endif
int main(int argc,char **argv) {
    if(argc!=2&&argc!=3)return 2;
    bool negative=argc==3;
    char *fixture=readFixture(argv[1]);if(!fixture)return fail("fixture-read",0);
    struct sigaction actions[NSIG];bool valid[NSIG]={};
    for(int s=1;s<NSIG;++s)valid[s]=s!=SIGKILL&&s!=SIGSTOP&&sigaction(s,nullptr,&actions[s])==0;
    stack_t stack;if(sigaltstack(nullptr,&stack))return 3;
    sigset_t mask;if(pthread_sigmask(SIG_SETMASK,nullptr,&mask))return 3;
    int sysargc=1;char name[]="exception-report-fixture";char *args[]={name,nullptr};char **sysargv=args;
    auto sysinit=(void(*)(int*,char***))dlsym(RTLD_DEFAULT,"ruby_sysinit");if(sysinit)sysinit(&sysargc,&sysargv);
    volatile VALUE stackStart=0; ruby_init_stack(&stackStart);ruby_init();
#if RAPI_FULL <= 187
    auto initext=(void(*)())dlsym(RTLD_DEFAULT,"Init_ext");if(initext)initext();
#else
    char noGems[]="--disable-gems",evalArg[]="-e",empty[]="";char *options[]={name,noGems,evalArg,empty,nullptr};
    if(ruby_exec_node(ruby_options(4,options)))return fail("ruby-options",0);
#endif
    int state=0;rb_eval_string_protect(fixture,&state);free(fixture);if(state)return fail("fixture-setup",state);
    VALUE cases=rb_gv_get("$report_cases");long count=RARRAY_LEN(cases);int failed=0;
    for(long i=0;i<count;++i){
        char expression[96];snprintf(expression,sizeof(expression),"report_prepare(%ld)",i);
        rb_set_errinfo(Qnil);rb_eval_string_protect(expression,&state);if(state)return fail("prepare",state);
        VALUE exc=rb_gv_get("$report_exc");rb_set_errinfo(exc);
        int collectionState=-1;VALUE report=RPGMRRubyExceptionReport::collect(exc,&collectionState);
        bool same=rb_errinfo()==exc;
        if(collectionState||!same||NIL_P(report)) {fprintf(stderr,"FAIL case=%ld collectorState=%d errinfoSame=%d nil=%d\n",i,collectionState,same,NIL_P(report));failed++;continue;}
        rb_gv_set("$report_result",report);
#ifdef RPGMR_EXCEPTION_REPORT_API
        std::string alert=RPGMRRubyExceptionReport::alertDetail(report);
        rb_gv_set("$report_alert",rb_str_new(alert.data(),static_cast<long>(alert.size())));
#endif
        snprintf(expression,sizeof(expression),"report_check(%ld)",i);
        VALUE caseName=rb_eval_string_protect(expression,&state);
        if(state){fprintf(stderr,"FAIL case=%ld validationState=%d\n",i,state);failed++;}
        else printf("CASE %s PASS state=0 errinfoSame=1\n",StringValueCStr(caseName));
        rb_set_errinfo(Qnil);
    }
    long traceCases=0;
#if RAPI_MAJOR == 1 && RAPI_MINOR == 8
    traceCases=1;if(!hostileErrinfoTrace(negative))failed++;
#endif
    rb_set_errinfo(Qnil);int clean=ruby_cleanup(0);
    for(int s=1;s<NSIG;++s)if(valid[s]&&sigaction(s,&actions[s],nullptr))return 3;
    stack_t saved=stack;if((saved.ss_flags&SS_DISABLE)&&saved.ss_size<MINSIGSTKSZ)saved.ss_size=MINSIGSTKSZ;
    if(sigaltstack(&saved,nullptr)||pthread_sigmask(SIG_SETMASK,&mask,nullptr))return 3;
    auto dispose=(void(*)())dlsym(RTLD_DEFAULT,"rpgmr_dispose_native_tls");if(dispose)dispose();
    printf("SUMMARY total=%ld failed=%d rubyCleanup=%d traceCases=%ld\n",count,failed,clean,traceCases);
    return failed||clean?1:0;
}
