/* Compiled separately with libc declarations, no environment module header. */
#include <stdlib.h>
#include <crt_externs.h>
extern char **environ;
__attribute__((visibility("default"))) char *fixture_get(const char *name) { return getenv(name); }
__attribute__((visibility("default"))) int fixture_set(const char *name,const char *value,int overwrite) { return setenv(name,value,overwrite); }
__attribute__((visibility("default"))) int fixture_unset(const char *name) { return unsetenv(name); }
__attribute__((visibility("default"))) int fixture_put(char *value) { return putenv(value); }
__attribute__((visibility("default"))) char **fixture_entries(void) { return *_NSGetEnviron(); }
__attribute__((visibility("default"))) char **fixture_direct_entries(void) { return environ; }
