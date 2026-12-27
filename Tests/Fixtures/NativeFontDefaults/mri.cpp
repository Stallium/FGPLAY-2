#include <ruby.h>
#include <ruby/version.h>
#include "prelude.h"
#include "font.inc"
static VALUE fontClass;
static unsigned wrapperCalls,wrapperFailAt,ivarCalls,ivarFailAt,gcDuringSecond;
static bool frozenFirst,expectFirstRoot;
static void free_color(void *p) { delete static_cast<Color *>(p); }
static rb_data_type_t ColorType={"Color",{nullptr,free_color,nullptr,nullptr,{nullptr}},nullptr,nullptr,RUBY_TYPED_FREE_IMMEDIATELY};

// MRI allocation seam: actual empty wrapper allocation, real ivars/GC and failure boundaries.
static void before_wrapper() {
    ++wrapperCalls;
    if (wrapperCalls==wrapperFailAt) rb_raise(rb_eRuntimeError,"fixture wrapper failure");
    if (wrapperCalls==2 && expectFirstRoot) {
        VALUE first=rb_iv_get(fontClass,"default_color");
        check(first!=Qnil && DATA_PTR(first),"first color must be rooted by class ivar before second allocation");
        rb_gc_start(); ++gcDuringSecond;
        check(rb_iv_get(fontClass,"default_color")==first,"first color root changed during GC");
    }
}
static VALUE fixture_typed_wrap(VALUE klass,void *p,const rb_data_type_t *type) {
    before_wrapper(); return rb_data_typed_object_wrap(klass,p,type);
}
static VALUE fixture_data_wrap(VALUE klass,void *p,RUBY_DATA_FUNC mark,RUBY_DATA_FUNC free) {
    before_wrapper(); return rb_data_object_wrap(klass,p,mark,free);
}
static unsigned publicAllocCalls;
static VALUE hostile_public_allocator(VALUE) {
    ++publicAllocCalls; rb_raise(rb_eRuntimeError,"public Color allocator must not run");
}
template<class T> static void freeInstance(void *p) { delete static_cast<T *>(p); }
static VALUE fixture_iv_set(VALUE klass,const char *iv,VALUE object) {
    ++ivarCalls;
    if (ivarCalls==ivarFailAt) rb_raise(rb_eRuntimeError,"fixture ivar failure");
    VALUE result=rb_iv_set(klass,iv,object);
    if (frozenFirst && ivarCalls==1) rb_obj_freeze(klass);
    return result;
}
#define rb_data_typed_object_wrap fixture_typed_wrap
#undef rb_data_object_wrap
#define rb_data_object_wrap fixture_data_wrap
#include "wrapper.inc"
#define rb_iv_set fixture_iv_set
#include "helper.inc"
#undef rb_iv_set
#undef rb_data_typed_object_wrap
#undef rb_data_object_wrap

// C++ exception context lives outside rb_protect; no C++ owner is skipped by Ruby longjmp.
static bool nativeFailure;
static VALUE initialize(VALUE) {
    try {
#include "binding-init.inc"
    } catch (const std::bad_alloc &) { nativeFailure=true; }
    return Qnil;
}

static bool validationSuccess;
static std::string validationName;
static VALUE validate_and_unroot(VALUE) {
    if (validationSuccess) {
        VALUE object=rb_iv_get(fontClass,"default_color");
        check(FontPrivate::defaultColor==DATA_PTR(object),"borrowed foreground ownership commit");
        check(heapColors.size()==(rgssVer>=3?2U:1U),"placeholder leaked or wrong color count");
        check(freedColors==0,"empty wrappers unexpectedly allocated/freed placeholder");
        if(rgssVer>=3) {
            check(gcDuringSecond==1,"GC during second color not exercised");
            check(FontPrivate::defaultOutColor==DATA_PTR(rb_iv_get(fontClass,"default_out_color")),"borrowed outline ownership commit");
        } else check(FontPrivate::defaultOutColor==&FontPrivate::defaultOutColorTmp,"legacy outline fallback");
        FontPrivate::defaultColor->r=42;
    } else {
        check(FontPrivate::defaultColor==&FontPrivate::defaultColorTmp && FontPrivate::defaultOutColor==&FontPrivate::defaultOutColorTmp,
              "partial binding must not publish borrowed defaults");
        if(validationName.find("second")!=std::string::npos)
            check(rb_iv_get(fontClass,"default_color")!=Qnil,"first color class root missing after second failure");
    }

    if (!RB_OBJ_FROZEN(fontClass)) {
        rb_iv_set(fontClass,"default_color",Qnil);
        rb_iv_set(fontClass,"default_out_color",Qnil);
        check(rb_iv_get(fontClass,"default_color")==Qnil && rb_iv_get(fontClass,"default_out_color")==Qnil,"class roots not actually cleared");
        rb_const_remove(rb_cObject,rb_intern("Font"));
    } else {
        // Keep the actual class constant root for the frozen first color, not a native borrowed pointer.
        check(rb_const_get(rb_cObject,rb_intern("Font"))==fontClass,"frozen class root not present");
    }
    fontClass=Qnil;
    return Qnil;
}
static VALUE run_case(VALUE) {
    VALUE colorClass=rb_define_class("Color",rb_cObject);
    rb_define_alloc_func(colorClass,hostile_public_allocator);
    fontClass=rb_define_class("Font",rb_cObject);
    const std::string &name=validationName;
    rgssVer=name=="rgss1"?1:name=="rgss2"?2:3;
    Font::initDefaults(SharedFontState{});
    if(name=="wrapper-first") wrapperFailAt=1;
    if(name=="wrapper-second") wrapperFailAt=2;
    if(name=="native-first") allocFailAt=1;
    if(name=="native-second") allocFailAt=2;
    if(name=="ivar-first") ivarFailAt=1;
    if(name=="ivar-second") ivarFailAt=2;
    if(name=="frozen-first") rb_obj_freeze(fontClass);
    if(name=="frozen-second") frozenFirst=true;
    expectFirstRoot=rgssVer>=3;
    int state=0;
    rb_protect(initialize,Qnil,&state);
    check(publicAllocCalls==0,"default helper invoked public Color allocator");
    const bool success=name=="rgss1"||name=="rgss2"||name=="rgss3";
    check(success?state==0&&!nativeFailure:state!=0||nativeFailure,"expected success/failure classification");
    rb_set_errinfo(Qnil);
    validationSuccess=success; validationName=name;
    int validationState=0;
    rb_protect(validate_and_unroot,Qnil,&validationState);
    check(validationState==0,"validate/unroot failed");
    return Qnil;
}
static VALUE collect_case(VALUE) {
    return rb_eval_string("Object.__font_case; GC.start(full_mark: true, immediate_sweep: true); GC.start(full_mark: true, immediate_sweep: true); GC.start(full_mark: true, immediate_sweep: true); nil");
}
int main(int argc,char **argv) {
    check(argc==2,"case argument");
    ruby_sysinit(&argc,&argv);
    RUBY_INIT_STACK;
    ruby_init();
    char exe[]="font-fixture",disable[]="--disable-gems",option[]="-e",program[]="nil";
    char *options[]={exe,disable,option,program,nullptr};
    void *node=ruby_options(4,options);
    check(ruby_exec_node(node)==0,"MRI bootstrap program result");
    const auto gcBefore=rb_gc_count();
    validationName=argv[1];
    rb_define_singleton_method(rb_cObject,"__font_case",RUBY_METHOD_FUNC(run_case),0);
    int outerState=0;
    rb_protect(collect_case,Qnil,&outerState);
    check(outerState==0,"Ruby test driver raised");
    check(rb_gc_count()>gcBefore,"real GC did not run after VM startup");
    std::printf("fixture native live=%zu freed=%u GC=%zu->%zu\n",heapColors.size(),freedColors,gcBefore,rb_gc_count());
    const std::size_t rootedRetained=validationName=="frozen-second"?1U:0U;
    check(heapColors.size()==rootedRetained,"orphan Color survived real GC after removable roots dropped");
    check(ruby_cleanup(0)==0,"MRI cleanup result");
    check(heapColors.size()<=rootedRetained,"unexpected Color retention after actual MRI cleanup");
    rgssVer=1; Font::initDefaults(SharedFontState{}); Font next;
    check(same(*next.p->color,255,255,255,255)&&same(*next.p->outColor,0,0,0,128),"post-GC 3-to-1 reset");
    std::printf("PASS %s MRI %s RAPI=%d colors=%zu freed=%u secondGC=%u\n",argv[1],ruby_version,RAPI_FULL,heapColors.size(),freedColors,gcDuringSecond);
}
