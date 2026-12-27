#include <ruby.h>
#include <ruby/version.h>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <new>
#include <string>
#include "exception.h"
static unsigned locks, unlocks, bodies, allocations, releases;
static bool owned, watch;
static void *tracked;
static const char *mode;
static VALUE sentinel, fixture;
static void check(bool okay, const char *message) {
    if (!okay) { std::fprintf(stderr, "FAIL %s\n", message); std::_Exit(2); }
}
void *operator new(std::size_t n) {
    void *p = std::malloc(n); if (!p) throw std::bad_alloc();
    if (watch && n == sizeof(Exception)) {
        check(!tracked, "overlapping native exception owners");
        tracked = p; ++allocations;
    }
    return p;
}
void *operator new[](std::size_t n) { return ::operator new(n); }
void operator delete(void *p) noexcept {
    if (p && p == tracked) { tracked = nullptr; ++releases; }
    std::free(p);
}
void operator delete[](void *p) noexcept { ::operator delete(p); }
void operator delete(void *p, std::size_t) noexcept { ::operator delete(p); }
void operator delete[](void *p, std::size_t) noexcept { ::operator delete(p); }
#include "rb-exception-enum.inc"
struct RbData { VALUE exc[RbExceptionsMax]; };
static RbData data;
static RbData *getRbData() { return &data; }
#define RAPI_MAJOR RUBY_API_VERSION_MAJOR
#include "translation.inc"
static void gfxRubyLock() {
    ++locks;
    if (!std::strcmp(mode, "lock-native-system-exit"))
        throw Exception(Exception::SystemExit, "%s", "coordinated shutdown");
    if (!std::strcmp(mode, "lock-native-runtime-error"))
        throw Exception(Exception::RuntimeError, "%s", "lock sentinel");
    if (!std::strcmp(mode, "lock-ruby-raise")) rb_exc_raise(sentinel);
    check(!owned, "recursive fixture acquisition"); owned = true;
}
static void gfxRubyUnlock() {
    check(owned, "unlock without ownership"); owned = false; ++unlocks;
}
#include "gfx-ruby-guard.inc"
static VALUE invoke(VALUE) {
    gfxRubyGuard([] {
        ++bodies;
        if (!std::strcmp(mode, "body-native-system-exit"))
            throw Exception(Exception::SystemExit, "%s", "body shutdown");
        if (!std::strcmp(mode, "body-native-runtime-error"))
            throw Exception(Exception::RuntimeError, "%s", "body sentinel");
        if (!std::strcmp(mode, "body-ruby-raise")) rb_exc_raise(sentinel);
    });
    return Qtrue;
}
static VALUE rubyCall(VALUE) {
    return rb_eval_string("begin; GuardFixture.invoke; ensure; $guard_ensured = true; end");
}
int main(int argc, char **argv) {
    check(argc == 2, "one case required"); mode = argv[1];
    const bool lockFailure = !std::strncmp(mode, "lock-", 5);
    const bool nativeFailure = std::strstr(mode, "native-") != nullptr;
    const bool normal = !std::strcmp(mode, "normal");
    ruby_sysinit(&argc, &argv); RUBY_INIT_STACK; ruby_init();
    char exe[]="gfx-guard-fixture", nogems[]="--disable-gems", dashE[]="-e", nil[]="nil";
    char *options[]={exe,nogems,dashE,nil,nullptr};
    check(ruby_exec_node(ruby_options(4, options)) == 0, "MRI bootstrap");
    for (int i=0; i<RbExceptionsMax; ++i) {
        data.exc[i] = rb_eRuntimeError; rb_gc_register_address(&data.exc[i]);
    }
    data.exc[SystemExit] = rb_eSystemExit;
    sentinel = rb_exc_new_cstr(rb_eRuntimeError, "Ruby sentinel"); rb_gc_register_address(&sentinel);
    fixture = rb_define_module("GuardFixture");
    rb_define_singleton_method(fixture, "invoke", RUBY_METHOD_FUNC(invoke), 0);
    const auto beforeGC = rb_gc_count(); int state = 0; watch = true;
    try { rb_protect(rubyCall, Qnil, &state); }
    catch (const Exception &error) {
        std::fprintf(stderr, "FAIL CXX_ESCAPED_MRI type=%d locks=%u bodies=%u unlocks=%u owned=%d\n",
                     static_cast<int>(error.type), locks, bodies, unlocks, owned);
        // Do not call MRI again after C++ unwound through its C exception boundary.
        std::_Exit(2);
    }
    watch = false;
    check(locks == 1, "lock attempt count");
    check(bodies == (lockFailure ? 0u : 1u), "body ran after failed lock");
    check(unlocks == (lockFailure ? 0u : 1u), "ownership/unlock imbalance");
    check(!owned && !tracked, "owner remains after unwind");
    check(allocations == (nativeFailure ? 1u : 0u) && releases == allocations,
          "native Exception not released exactly once");
    check((state == 0) == normal, "Ruby exception state");
    check(rb_gv_get("$guard_ensured") == Qtrue, "Ruby caller ensure skipped");
    if (!normal) {
        VALUE error = rb_errinfo();
        if (nativeFailure) {
            const bool exit = std::strstr(mode, "system-exit") != nullptr;
            check(rb_obj_class(error) == (exit ? rb_eSystemExit : rb_eRuntimeError), "Ruby class mapping");
            const char *expected = lockFailure ? (exit ? "coordinated shutdown" : "lock sentinel")
                                               : (exit ? "body shutdown" : "body sentinel");
            VALUE message = rb_funcall(error, rb_intern("message"), 0);
            check(!std::strcmp(StringValueCStr(message), expected), "Ruby message preservation");
        } else check(error == sentinel, "Ruby exception identity changed");
    }
    rb_set_errinfo(Qnil); rb_gc_start(); check(rb_gc_count() > beforeGC, "active GC");
    check(!owned && releases == allocations, "GC changed ownership");
    for (int i=0; i<RbExceptionsMax; ++i) rb_gc_unregister_address(&data.exc[i]);
    rb_gc_unregister_address(&sentinel);
    check(ruby_cleanup(0) == 0, "MRI cleanup");
    check(!owned && releases == allocations, "cleanup changed ownership");
    std::printf("PASS %s locks=%u bodies=%u unlocks=%u nativeReleased=%u rubyEnsure=1 cleanup=1\n",
                mode, locks, bodies, unlocks, releases);
}
