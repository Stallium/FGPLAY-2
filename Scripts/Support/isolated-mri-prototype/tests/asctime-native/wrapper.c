#include "session-time.h"
#include "session-environment.h"
#define EXPORT __attribute__((visibility("default")))
EXPORT int test_initialize(const char *locale) {
    if(rpgmr_session_environment_initialize(NULL,0))return -1;
    return rpgmr_session_time_initialize("GMT-2",locale);
}
EXPORT int test_destroy(void) {
    int r=rpgmr_session_time_destroy();
    if(!r)rpgmr_session_environment_destroy();
    return r;
}
