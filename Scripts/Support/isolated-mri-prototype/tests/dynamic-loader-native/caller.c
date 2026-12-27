#include <dlfcn.h>
#define PUBLIC __attribute__((visibility("default")))
PUBLIC void *fixture_open(const char *path,int mode) { return dlopen(path,mode); }
PUBLIC char *fixture_error(void) { return dlerror(); }
PUBLIC void *fixture_open_address(void) { return (void *)dlopen; }
PUBLIC void *fixture_error_address(void) { return (void *)dlerror; }
