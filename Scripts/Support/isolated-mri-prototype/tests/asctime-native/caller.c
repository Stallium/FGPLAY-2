/* Independent caller TU: ordinary public libc headers and imports. */
#include <time.h>
#define EXPORT __attribute__((visibility("default")))
EXPORT char *test_asctime(const struct tm *t) {return asctime(t);}
EXPORT char *test_asctime_r(const struct tm *t,char *b) {return asctime_r(t,b);}
EXPORT char *test_ctime(const time_t *t) {return ctime(t);}
EXPORT char *test_ctime_r(const time_t *t,char *b) {return ctime_r(t,b);}
EXPORT struct tm *test_localtime(const time_t *t) {return localtime(t);}
