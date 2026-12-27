#include "session-locale.h"
__attribute__((visibility("default"))) int test_initialize(const char *name){return rpgmr_session_locale_initialize(name);}
__attribute__((visibility("default"))) int test_destroy(void){return rpgmr_session_locale_destroy();}
