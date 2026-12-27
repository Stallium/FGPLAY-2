#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <dlfcn.h>
/* Standalone CLI for the exact packaged MRI, never the Ruby in a user cache.
 * The public entrypoints match the shipped Ruby 1.8 and 3.1 headers. Every
 * invocation owns a fresh process; this does not attempt MRI reinitialization.
 */
#ifndef RPGMR_RUBY_LIBRARY
#error RPGMR_RUBY_LIBRARY must identify the packaged runtime
#endif
int main(int argc, char **argv) {
    const char *lib = RPGMR_RUBY_LIBRARY;
    if (!dlopen("/usr/lib/libz.1.dylib", RTLD_NOW | RTLD_GLOBAL)) {
        fprintf(stderr, "libz: %s\n", dlerror()); return 126;
    }
    void *handle = dlopen(lib, RTLD_NOW | RTLD_GLOBAL);
    if (!handle) { fprintf(stderr, "%s\n", dlerror()); return 126; }
    void (*sysinit)(int *, char ***) = dlsym(handle, "ruby_sysinit");
    void (*init_stack)(volatile uintptr_t *) = dlsym(handle, "ruby_init_stack");
    void (*init)(void) = dlsym(handle, "ruby_init");
    int (*run_node)(void *) = dlsym(handle, "ruby_run_node");
    if (!init_stack || !init) return 126;
    if (sysinit) sysinit(&argc, &argv);
    volatile uintptr_t stack_start = 0;
    init_stack(&stack_start);
    init();
    if (!run_node) {
        void (*init_zlib)(void) = dlsym(handle, "Init_zlib");
        void (*provide)(const char *) = dlsym(handle, "rb_provide");
        if (init_zlib && provide) { init_zlib(); provide("zlib.so"); }
    }
    if (run_node) {
        void *(*options)(int, char **) = dlsym(handle, "ruby_options");
        if (!options) return 126;
        /* No RubyGems/stdlib from the user's host may leak into validation. */
        char **isolated_argv = calloc((size_t)argc + 2, sizeof(char *));
        if (!isolated_argv) return 126;
        isolated_argv[0] = argv[0];
        isolated_argv[1] = "--disable-gems";
        for (int i = 1; i < argc; ++i) isolated_argv[i + 1] = argv[i];
        return run_node(options(argc + 1, isolated_argv));
    }
    void (*options)(int, char **) = dlsym(handle, "ruby_options");
    void (*run)(void) = dlsym(handle, "ruby_run");
    if (!options || !run) return 126;
    options(argc, argv);
    run();
    return 0;
}
