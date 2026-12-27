#ifndef RPGMR_SESSION_TIME_ZONE_H
#define RPGMR_SESSION_TIME_ZONE_H
#include <time.h>
#ifdef __cplusplus
extern "C" {
#endif

typedef struct RPGMRTimeZone RPGMRTimeZone;
/* Explicit host-selected default: a zone name, TZif path or POSIX rule.
 * No implicit read of host ENV/TZ and no change to libc's timezone cache.
 * The adapter will pass the session's immutable TZ value (NULL = default).
 * The object serializes its conversions. Destroy only after all users join.
 * tm_zone strings remain valid until destroy, including across TZ changes.
 * This conversion component does not implement locale or strftime. */
RPGMRTimeZone *rpgmr_time_zone_create(const char *defaultZone);
void rpgmr_time_zone_destroy(RPGMRTimeZone *zone);
int rpgmr_time_zone_select(RPGMRTimeZone *zone, const char *name);
struct tm *rpgmr_time_zone_localtime(RPGMRTimeZone *zone, const char *name,
                                    const time_t *value, struct tm *result);
time_t rpgmr_time_zone_mktime(RPGMRTimeZone *zone, const char *name, struct tm *value);
struct tm *rpgmr_time_zone_gmtime(RPGMRTimeZone *zone, const time_t *value, struct tm *result);
time_t rpgmr_time_zone_timegm(RPGMRTimeZone *zone, struct tm *value);

#ifdef __cplusplus
}
#endif
#endif
