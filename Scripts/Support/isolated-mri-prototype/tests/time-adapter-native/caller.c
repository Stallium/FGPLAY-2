/* Ordinary libc declarations in a TU independent from the interposer. */
#include <time.h>
#include <stdlib.h>
#include <langinfo.h>
#define EXPORT __attribute__((visibility("default")))
EXPORT struct tm *fixture_localtime(const time_t *value) { return localtime(value); }
EXPORT struct tm *fixture_gmtime(const time_t *value) { return gmtime(value); }
EXPORT struct tm *fixture_localtime_r(const time_t *value, struct tm *out) { return localtime_r(value, out); }
EXPORT struct tm *fixture_gmtime_r(const time_t *value, struct tm *out) { return gmtime_r(value, out); }
EXPORT time_t fixture_mktime(struct tm *value) { return mktime(value); }
EXPORT time_t fixture_timegm(struct tm *value) { return timegm(value); }
EXPORT void fixture_tzset(void) { tzset(); }
EXPORT size_t fixture_strftime(char *out, size_t size, const char *pattern, const struct tm *value) {
    return strftime(out, size, pattern, value);
}
EXPORT char *fixture_codeset(void) { return nl_langinfo(CODESET); }
EXPORT int fixture_set_tz(const char *value) { return value ? setenv("TZ", value, 1) : unsetenv("TZ"); }
EXPORT char *fixture_get_tz(void) { return getenv("TZ"); }
