/* Architecture probe only. Run in a disposable child process: MRI may abort
 * after cleanup/reinitialization. This is never linked into the application. */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <dlfcn.h>

int main(int argc, char **argv) {
    if (argc != 3) return 2;
    setbuf(stdout, NULL);
    dlopen("/usr/lib/libz.1.dylib", RTLD_NOW | RTLD_GLOBAL);
    void *h = dlopen(argv[1], RTLD_NOW | RTLD_GLOBAL);
    if (!h) { fprintf(stderr, "%s\n", dlerror()); return 126; }
    void (*init)(void) = dlsym(h, "ruby_init");
    void (*stack)(volatile uintptr_t *) = dlsym(h, "ruby_init_stack");
    int (*cleanup)(int) = dlsym(h, "ruby_cleanup");
    uintptr_t (*eval)(const char *, int *) = dlsym(h, "rb_eval_string_protect");
    void (*sysinit)(int *, char ***) = dlsym(h, "ruby_sysinit");
    void *(*options)(int, char **) = dlsym(h, "ruby_options");
    int (*exec_node)(void *) = dlsym(h, "ruby_exec_node");
    if (!init || !stack || !cleanup || !eval) return 126;
    if (sysinit) sysinit(&argc, &argv);
    volatile uintptr_t stack_start = 0;
    stack(&stack_start);
    init();
    char *setup[] = { "rpgmr-session-probe", "--disable-gems", "-e", "" };
    if (exec_node && options && exec_node(options(4, setup))) return 125;
    int state = 0;
    eval("STDOUT.sync = true; puts RUBY_VERSION; $rpgmr_probe_secret = 'A'; "
         "class String; def rpgmr_probe_marker; 'A'; end; end; "
         "GC.start; puts 'A_OK'", &state);
    if (state) { printf("A_EXCEPTION=%d\n", state); return 3; }
    puts("A_EVAL_COMPLETED");
    if (!strcmp(argv[2], "baseline")) return 0;
    if (!strcmp(argv[2], "reinitialize")) {
        puts("CLEANUP_BEGIN");
        int result = cleanup(0);
        printf("CLEANUP_END=%d\n", result);
        stack(&stack_start);
        puts("INIT_B_BEGIN");
        init();
        puts("INIT_B_END");
        if (exec_node && options && exec_node(options(4, setup))) return 125;
    } else if (strcmp(argv[2], "wrapped_scope")) return 2;
    /* A fresh Module isolates constants, but Ruby globals and core classes
     * are still shared. Both checks must be clean for arbitrary RPG scripts. */
    eval("Module.new.module_eval { STDOUT.sync = true; "
         "puts 'GLOBAL=' + (defined?($rpgmr_probe_secret) ? 'leaked' : 'clean'); "
         "puts 'CORE=' + (''.respond_to?(:rpgmr_probe_marker) ? 'leaked' : 'clean'); "
         "raise 'global leaked' if defined?($rpgmr_probe_secret); "
         "raise 'core patch leaked' if ''.respond_to?(:rpgmr_probe_marker); "
         "GC.start; puts 'B_ISOLATED' }", &state);
    printf("B_EXCEPTION=%d\n", state);
    return state ? 4 : 0;
}
