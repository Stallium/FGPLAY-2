/* Conversion-only candidate. Compile hidden and without the Ruby allocator.
 * All upstream entrypoints are image-local/prefixed, even unused ones. */
#define tzset rpgmr_iana_tzset
#define localtime rpgmr_iana_localtime
#define localtime_r rpgmr_iana_localtime_r
#define gmtime rpgmr_iana_gmtime
#define gmtime_r rpgmr_iana_gmtime_r
#define mktime rpgmr_iana_mktime
#define timegm rpgmr_iana_timegm
#define timelocal rpgmr_iana_timelocal
#define ctime rpgmr_iana_ctime
#define ctime_r rpgmr_iana_ctime_r
#define tzname rpgmr_iana_tzname
#define timezone rpgmr_iana_timezone
#define daylight rpgmr_iana_daylight
#define tzalloc rpgmr_iana_tzalloc
#define tzfree rpgmr_iana_tzfree
#define localtime_rz rpgmr_iana_localtime_rz
#define mktime_z rpgmr_iana_mktime_z
#define tz_private_timeoff rpgmr_iana_timeoff
#define THREAD_SAFE 1
#define THREAD_TM_MULTI 0
#define ALL_STATE 0
#define NETBSD_INSPIRED 1
#define HAVE_TZNAME 2
#define USG_COMPAT 2
#pragma GCC visibility push(hidden)
#include "vendor/tzcode2026e/localtime.c"
#pragma GCC visibility pop
#undef tzset
#undef localtime
#undef localtime_r
#undef gmtime
#undef gmtime_r
#undef mktime
#undef timegm
#undef timelocal
#undef ctime
#undef ctime_r
#undef tzname
#undef timezone
#undef daylight

#include "session-time-zone.h"

typedef struct ZoneName {
    struct ZoneName *next;
    char bytes[];
} ZoneName;

struct RPGMRTimeZone {
    pthread_mutex_t lock;
    timezone_t local, utc;
    char *defaultName, *currentName;
    ZoneName *names;
};

static int selectZoneLocked(RPGMRTimeZone *zone, const char *name) {
    if (!name) name = zone->defaultName;
    if (zone->currentName && !strcmp(name, zone->currentName)) return 0;
    char *copy = strdup(name);
    if (!copy) { errno = ENOMEM; return -1; }
    /* tzalloc(name) is an explicit context, not tzset/getenv/global lclptr.
     * A failed change leaves the prior context owned but does not use it for
     * the failing request. No silent fallback to the host's zone or UTC. */
    timezone_t replacement = tzalloc(copy);
    if (!replacement) { int saved = errno; free(copy); errno = saved; return -1; }
    tzfree(zone->local);
    free(zone->currentName);
    zone->local = replacement;
    zone->currentName = copy;
    return 0;
}

/* tzcode stores abbreviations inside each context; copied tm values can
 * outlive that context after ENV['TZ'] changes. Intern strings per session
 * so later conversions never turn a previous tm_zone into a dangling ptr. */
static int retainZoneName(RPGMRTimeZone *zone, struct tm *value) {
    const char *name = value->tm_zone ? value->tm_zone : "";
    for (ZoneName *entry = zone->names; entry; entry = entry->next) {
        if (!strcmp(entry->bytes, name)) { value->tm_zone = entry->bytes; return 0; }
    }
    size_t length = strlen(name), size;
    if (__builtin_add_overflow(sizeof(ZoneName), length + 1, &size)) { errno = ENOMEM; return -1; }
    ZoneName *entry = malloc(size);
    if (!entry) { errno = ENOMEM; return -1; }
    memcpy(entry->bytes, name, length + 1);
    entry->next = zone->names;
    zone->names = entry;
    value->tm_zone = entry->bytes;
    return 0;
}

RPGMRTimeZone *rpgmr_time_zone_create(const char *defaultZone) {
    if (!defaultZone) { errno = EINVAL; return NULL; }
    RPGMRTimeZone *zone = calloc(1, sizeof(*zone));
    if (!zone) return NULL;
    int error = pthread_mutex_init(&zone->lock, NULL);
    if (error) { free(zone); errno = error; return NULL; }
    zone->defaultName = strdup(defaultZone);
    if (!zone->defaultName) goto failure;
    zone->utc = tzalloc("UTC0");
    if (!zone->utc || selectZoneLocked(zone, NULL)) goto failure;
    return zone;
failure: {
    int saved = errno;
    rpgmr_time_zone_destroy(zone);
    errno = saved;
    return NULL;
}
}

void rpgmr_time_zone_destroy(RPGMRTimeZone *zone) {
    if (!zone) return;
    int saved = errno;
    tzfree(zone->local);
    tzfree(zone->utc);
    free(zone->defaultName);
    free(zone->currentName);
    while (zone->names) {
        ZoneName *next = zone->names->next;
        free(zone->names);
        zone->names = next;
    }
    pthread_mutex_destroy(&zone->lock);
    free(zone);
    errno = saved;
}

int rpgmr_time_zone_select(RPGMRTimeZone *zone, const char *name) {
    if (!zone) { errno = EINVAL; return -1; }
    pthread_mutex_lock(&zone->lock);
    int result = selectZoneLocked(zone, name), saved = errno;
    pthread_mutex_unlock(&zone->lock);
    errno = saved;
    return result;
}

static struct tm *convertTime(RPGMRTimeZone *zone, const char *name, const time_t *value,
                              struct tm *result, int utc) {
    if (!zone || !value || !result) { errno = EINVAL; return NULL; }
    pthread_mutex_lock(&zone->lock);
    struct tm converted, *ok = NULL;
    if (utc || !selectZoneLocked(zone, name)) {
        ok = localtime_rz(utc ? zone->utc : zone->local, value, &converted);
        if (ok && retainZoneName(zone, &converted)) ok = NULL;
        if (ok) *result = converted;
    }
    int saved = errno;
    pthread_mutex_unlock(&zone->lock);
    errno = saved;
    return ok ? result : NULL;
}

static time_t convertCalendar(RPGMRTimeZone *zone, const char *name, struct tm *value, int utc) {
    if (!zone || !value) { errno = EINVAL; return (time_t)-1; }
    pthread_mutex_lock(&zone->lock);
    time_t result = (time_t)-1;
    if (utc || !selectZoneLocked(zone, name)) {
        struct tm converted = *value;
        if (utc) converted.tm_isdst = 0;
        /* -1 is also a valid epoch. tm_wday stays negative on failure. */
        converted.tm_wday = -1;
        result = mktime_z(utc ? zone->utc : zone->local, &converted);
        if (converted.tm_wday >= 0) {
            if (retainZoneName(zone, &converted)) result = (time_t)-1;
            else *value = converted;
        }
    }
    int saved = errno;
    pthread_mutex_unlock(&zone->lock);
    errno = saved;
    return result;
}

struct tm *rpgmr_time_zone_localtime(RPGMRTimeZone *zone, const char *name,
                                    const time_t *value, struct tm *result) {
    return convertTime(zone, name, value, result, 0);
}
struct tm *rpgmr_time_zone_gmtime(RPGMRTimeZone *zone, const time_t *value, struct tm *result) {
    return convertTime(zone, NULL, value, result, 1);
}
time_t rpgmr_time_zone_mktime(RPGMRTimeZone *zone, const char *name, struct tm *value) {
    return convertCalendar(zone, name, value, 0);
}
time_t rpgmr_time_zone_timegm(RPGMRTimeZone *zone, struct tm *value) {
    return convertCalendar(zone, NULL, value, 1);
}
