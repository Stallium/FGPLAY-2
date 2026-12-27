/* Image-local libc time boundary. Compile hidden, WITHOUT the Ruby allocator.
 * A successful owner-thread initialization is required before MRI startup.
 * All callers must be quiescent before owner-thread destruction/unload. */
#include "session-time.h"
#include "session-time-format.h"
#include "session-environment.h"
#include "session-locale.h"
#include <errno.h>
#include <pthread.h>
#include <stdlib.h>
#include <stdio.h>
#include <string.h>
#include <time.h>

#define PUBLIC __attribute__((visibility("default")))
#define PRIVATE __attribute__((visibility("hidden")))

static RPGMRTimeZone *sessionZone;
static RPGMRTimeFormat *sessionFormat;
static pthread_t owner;
static pthread_key_t calendarKey;
static int initialized, wasInitialized;
static pthread_mutex_t bufferLock = PTHREAD_MUTEX_INITIALIZER;

typedef struct CalendarBuffer {
    struct CalendarBuffer *next;
    struct tm calendar;
    char ascii[128];
} CalendarBuffer;
static CalendarBuffer *buffers;

static void releaseCalendarBuffer(void *value) {
    CalendarBuffer *buffer = value;
    if (!buffer) return;
    pthread_mutex_lock(&bufferLock);
    CalendarBuffer **cursor = &buffers;
    while (*cursor && *cursor != buffer) cursor = &(*cursor)->next;
    if (*cursor) *cursor = buffer->next;
    free(buffer);
    pthread_mutex_unlock(&bufferLock);
}

/* ENV get returns a thread-owned copy, stable until that thread's next get.
 * Explicit tzalloc conversions do not call getenv, so another thread changing
 * ENV cannot invalidate the name during conversion. A missing key is distinct
 * from uninitialized ENV or an allocation failure. */
static int privateZoneName(const char **name) {
    int saved = errno;
    errno = 0;
    *name = rpgmr_session_environment_get("TZ");
    if (!*name && errno) return -1;
    errno = saved;
    return 0;
}

PUBLIC unsigned rpgmr_session_time_abi(void) { return 1; }
PUBLIC int rpgmr_session_time_ready(void) { return initialized; }

PUBLIC int rpgmr_session_time_initialize(const char *defaultZone, const char *localeName) {
    if (wasInitialized) { errno = EALREADY; return -1; }
    const char *name;
    if (privateZoneName(&name)) return -1;
    RPGMRTimeZone *zone = rpgmr_time_zone_create(defaultZone);
    if (!zone) return -1;
    RPGMRTimeFormat *format = NULL;
    if (rpgmr_time_zone_select(zone, name)) goto failure;
    format = rpgmr_time_format_create(localeName);
    if (!format) goto failure;
    int error = pthread_key_create(&calendarKey, releaseCalendarBuffer);
    if (error) { errno = error; goto failure; }
    if (rpgmr_session_locale_initialize(localeName)) {
        int saved = errno;
        pthread_key_delete(calendarKey);
        errno = saved;
        goto failure;
    }
    owner = pthread_self();
    sessionZone = zone;
    sessionFormat = format;
    initialized = wasInitialized = 1;
    return 0;
failure: {
    int saved = errno;
    rpgmr_time_format_destroy(format);
    rpgmr_time_zone_destroy(zone);
    errno = saved;
    return -1;
}
}

PUBLIC size_t rpgmr_session_time_buffer_count(void) {
    pthread_mutex_lock(&bufferLock);
    size_t count = 0;
    for (CalendarBuffer *buffer = buffers; buffer; buffer = buffer->next) ++count;
    pthread_mutex_unlock(&bufferLock);
    return count;
}

PUBLIC int rpgmr_session_time_destroy(void) {
    if (!initialized) { errno = ENXIO; return -1; }
    if (!pthread_equal(owner, pthread_self())) { errno = EPERM; return -1; }
    CalendarBuffer *current = pthread_getspecific(calendarKey);
    pthread_mutex_lock(&bufferLock);
    int busy = 0;
    for (CalendarBuffer *buffer = buffers; buffer; buffer = buffer->next)
        if (buffer != current) { busy = 1; break; }
    pthread_mutex_unlock(&bufferLock);
    if (busy) { errno = EBUSY; return -1; }
    int saved = errno;
    int error = pthread_setspecific(calendarKey, NULL);
    if (error) { errno = error; return -1; }
    error = pthread_key_delete(calendarKey);
    if (error) {
        /* The key is still valid; retain ownership for a safe retry. */
        pthread_setspecific(calendarKey, current);
        errno = error;
        return -1;
    }
    releaseCalendarBuffer(current);
    initialized = 0;
    rpgmr_time_format_destroy(sessionFormat);
    rpgmr_time_zone_destroy(sessionZone);
    rpgmr_session_locale_destroy();
    sessionFormat = NULL;
    sessionZone = NULL;
    errno = saved;
    return 0;
}

static int requireInitialized(void) {
    if (initialized) return 0;
    errno = ENXIO;
    return -1;
}

static struct tm *threadCalendar(void) {
    if (requireInitialized()) return NULL;
    CalendarBuffer *buffer = pthread_getspecific(calendarKey);
    if (!buffer) {
        buffer = calloc(1, sizeof(*buffer));
        if (!buffer) return NULL;
        int error = pthread_setspecific(calendarKey, buffer);
        if (error) { free(buffer); errno = error; return NULL; }
        pthread_mutex_lock(&bufferLock);
        buffer->next = buffers;
        buffers = buffer;
        pthread_mutex_unlock(&bufferLock);
    }
    return &buffer->calendar;
}

PRIVATE struct tm *localtime_r(const time_t *value, struct tm *result) {
    const char *name;
    if (requireInitialized() || privateZoneName(&name)) return NULL;
    return rpgmr_time_zone_localtime(sessionZone, name, value, result);
}

PRIVATE struct tm *gmtime_r(const time_t *value, struct tm *result) {
    if (requireInitialized()) return NULL;
    return rpgmr_time_zone_gmtime(sessionZone, value, result);
}

PRIVATE struct tm *localtime(const time_t *value) {
    struct tm *result = threadCalendar();
    return result ? localtime_r(value, result) : NULL;
}

PRIVATE struct tm *gmtime(const time_t *value) {
    struct tm *result = threadCalendar();
    return result ? gmtime_r(value, result) : NULL;
}

PRIVATE time_t mktime(struct tm *value) {
    const char *name;
    if (requireInitialized() || privateZoneName(&name)) return (time_t)-1;
    return rpgmr_time_zone_mktime(sessionZone, name, value);
}

PRIVATE time_t timegm(struct tm *value) {
    if (requireInitialized()) return (time_t)-1;
    return rpgmr_time_zone_timegm(sessionZone, value);
}

PRIVATE void tzset(void) {
    const char *name;
    if (requireInitialized() || privateZoneName(&name)) return;
    (void)rpgmr_time_zone_select(sessionZone, name);
}

PRIVATE size_t strftime(char *output, size_t capacity, const char *pattern,
                        const struct tm *value) {
    const char *name;
    if (requireInitialized() || privateZoneName(&name)) return 0;
    return rpgmr_time_format(sessionFormat, sessionZone, name, output, capacity, pattern, value);
}

/* Darwin asctime uses constant English names and allows a larger internal
 * buffer than the caller-owned 26 bytes of asctime_r. Keep that distinction,
 * but make the internal buffer thread/session-owned. Calendar integers are
 * formatted into bounded temporary storage before writing any caller bytes.
 * Behaviour reference (public domain): Apple Libc c5a3293354e22262702a3add5b2dfc9bb0b93b85,
 * stdtime/FreeBSD/asctime.c. The adapted private formatter supplies %Y without
 * integer overflow or libc's implicit timezone access. */
static char *formatASCII(const struct tm *value, char *output, size_t capacity) {
    static const char *const weekdays[] = {"Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"};
    static const char *const months[] = {"Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"};
    if (requireInitialized()) return NULL;
    if (!value || !output) { errno = EINVAL; return NULL; }
    char year[32], result[128];
    if (!rpgmr_time_format(sessionFormat, sessionZone, NULL, year, sizeof(year), "%Y", value)) return NULL;
    const char *weekday = value->tm_wday >= 0 && value->tm_wday < 7 ? weekdays[value->tm_wday] : "???";
    const char *month = value->tm_mon >= 0 && value->tm_mon < 12 ? months[value->tm_mon] : "???";
    int length = snprintf(result, sizeof(result), strlen(year) <= 4 ?
        "%.3s %.3s%3d %2.2d:%2.2d:%2.2d %-4s\n" :
        "%.3s %.3s%3d %2.2d:%2.2d:%2.2d     %s\n",
        weekday, month, value->tm_mday, value->tm_hour, value->tm_min, value->tm_sec, year);
    if (length < 0 || (size_t)length >= sizeof(result) || (size_t)length >= capacity) {
        errno = EOVERFLOW; return NULL;
    }
    memcpy(output, result, (size_t)length + 1);
    return output;
}

PRIVATE char *asctime_r(const struct tm *value, char *output) {
    return formatASCII(value, output, 26);
}

PRIVATE char *asctime(const struct tm *value) {
    if (!threadCalendar()) return NULL;
    CalendarBuffer *buffer = pthread_getspecific(calendarKey);
    return formatASCII(value, buffer->ascii, sizeof(buffer->ascii));
}

PRIVATE char *ctime_r(const time_t *value, char *output) {
    struct tm converted;
    return localtime_r(value, &converted) ? asctime_r(&converted, output) : NULL;
}

PRIVATE char *ctime(const time_t *value) {
    struct tm *converted = localtime(value);
    return converted ? asctime(converted) : NULL;
}
