/* Darwin-format compatibility with session-owned time/locale contexts.
 * The adapted upstream file retains its original license and provenance. */
#include "session-time-format-internal.h"
#include <errno.h>
#include <fcntl.h>
#include <langinfo.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

/* LC_TIME has exactly58 string fields in the pinned Darwin source. The two
 * fields absent from the public API are date_fmt and alt_month[12]. Validate
 * every other field against the locale_t we actually created before using
 * those13 strings. No fallback to guessed locale formatting. */
static int loadLocaleExtras(const char *name, const char *publicValues[58],
                             char **storage, char *values[58]) {
    for (const unsigned char *p = (const unsigned char *)name; *p; ++p) {
        if (!((*p >= 'A' && *p <= 'Z') || (*p >= 'a' && *p <= 'z') ||
              (*p >= '0' && *p <= '9') || *p == '_' || *p == '-' || *p == '.' || *p == '@')) {
            errno = EINVAL; return -1;
        }
    }
    size_t size = strlen(name) + sizeof("/usr/share/locale//LC_TIME");
    char *path = malloc(size);
    if (!path) return -1;
    snprintf(path, size, "/usr/share/locale/%s/LC_TIME", name);
    int fd = open(path, O_RDONLY | O_CLOEXEC), saved = errno;
    free(path);
    if (fd < 0) { errno = saved; return -1; }
    struct stat status;
    if (fstat(fd, &status)) { saved = errno; close(fd); errno = saved; return -1; }
    if (!S_ISREG(status.st_mode) || status.st_size <= 0 || status.st_size > 65536) {
        close(fd); errno = EINVAL; return -1;
    }
    size_t length = (size_t)status.st_size, used = 0;
    char *bytes = malloc(length + 1);
    if (!bytes) { saved = errno; close(fd); errno = saved; return -1; }
    while (used < length) {
        ssize_t count = read(fd, bytes + used, length - used);
        if (count < 0 && errno == EINTR) continue;
        if (count <= 0) { saved = count < 0 ? errno : EIO; close(fd); free(bytes); errno = saved; return -1; }
        used += (size_t)count;
    }
    char tail;
    ssize_t extra;
    do { extra = read(fd, &tail, 1); } while (extra < 0 && errno == EINTR);
    saved = errno;
    close(fd);
    if (extra != 0 || memchr(bytes, '\0', length)) {
        free(bytes); errno = extra < 0 ? saved : EINVAL; return -1;
    }
    bytes[length] = '\0';
    size_t field = 0;
    char *next = bytes;
    while (next < bytes + length && field < 58) {
        values[field++] = next;
        char *newline = strchr(next, '\n');
        if (!newline) { next = bytes + length; break; }
        *newline = '\0';
        next = newline + 1;
    }
    if (field != 58 || next < bytes + length) { free(bytes); errno = EINVAL; return -1; }
    for (size_t i = 0; i < 58; ++i) {
        if (publicValues[i] && strcmp(publicValues[i], values[i])) {
            free(bytes); errno = EINVAL; return -1;
        }
    }
    *storage = bytes;
    return 0;
}

RPGMRTimeFormat *rpgmr_time_format_create(const char *localeName) {
    if (!localeName || !*localeName) { errno = EINVAL; return NULL; }
    RPGMRTimeFormat *result = calloc(1, sizeof(*result));
    if (!result) return NULL;
    result->locale = newlocale(LC_ALL_MASK, localeName, NULL);
    if (!result->locale) { free(result); return NULL; }
    const char *values[58] = {0};
    for (int i = 0; i < 12; ++i) {
        values[i] = nl_langinfo_l(ABMON_1 + i, result->locale);
        values[12 + i] = nl_langinfo_l(MON_1 + i, result->locale);
    }
    for (int i = 0; i < 7; ++i) {
        values[24 + i] = nl_langinfo_l(ABDAY_1 + i, result->locale);
        values[31 + i] = nl_langinfo_l(DAY_1 + i, result->locale);
    }
    values[38] = nl_langinfo_l(T_FMT, result->locale);
    values[39] = nl_langinfo_l(D_FMT, result->locale);
    values[40] = nl_langinfo_l(D_T_FMT, result->locale);
    values[41] = nl_langinfo_l(AM_STR, result->locale);
    values[42] = nl_langinfo_l(PM_STR, result->locale);
    values[56] = nl_langinfo_l(D_MD_ORDER, result->locale);
    values[57] = nl_langinfo_l(T_FMT_AMPM, result->locale);
    char *storage = NULL, *fileValues[58];
    if (!strcmp(localeName, "C") || !strcmp(localeName, "POSIX")) {
        values[43] = "%a %b %e %H:%M:%S %Z %Y";
        for (int i = 0; i < 12; ++i) values[44 + i] = values[12 + i];
    } else {
        if (loadLocaleExtras(localeName, values, &storage, fileValues)) goto failure;
        values[43] = fileValues[43];
        for (int i = 0; i < 12; ++i) values[44 + i] = fileValues[44 + i];
    }
    for (int i = 0; i < 58; ++i) {
        result->owned[i] = strdup(values[i]);
        if (!result->owned[i]) { int saved = errno; free(storage); errno = saved; goto failure; }
    }
    free(storage);
    for (int i = 0; i < 12; ++i) {
        result->time.mon[i] = result->owned[i];
        result->time.month[i] = result->owned[12 + i];
        result->time.alt_month[i] = result->owned[44 + i];
    }
    for (int i = 0; i < 7; ++i) {
        result->time.wday[i] = result->owned[24 + i];
        result->time.weekday[i] = result->owned[31 + i];
    }
    result->time.X_fmt = result->owned[38];
    result->time.x_fmt = result->owned[39];
    result->time.c_fmt = result->owned[40];
    result->time.am = result->owned[41];
    result->time.pm = result->owned[42];
    result->time.date_fmt = result->owned[43];
    result->time.md_order = result->owned[56];
    result->time.ampm_fmt = result->owned[57];
    return result;
failure: {
    int saved = errno;
    rpgmr_time_format_destroy(result);
    errno = saved;
    return NULL;
}
}

void rpgmr_time_format_destroy(RPGMRTimeFormat *format) {
    if (!format) return;
    int saved = errno;
    for (int i = 0; i < 58; ++i) free(format->owned[i]);
    if (format->locale) freelocale(format->locale);
    free(format);
    errno = saved;
}

#include "vendor/darwin-strftime/strftime-private.c"

size_t rpgmr_time_format(RPGMRTimeFormat *format, RPGMRTimeZone *zone,
                         const char *zoneName, char *output, size_t capacity,
                         const char *pattern, const struct tm *value) {
    if (!format || !zone || !value || (!output && capacity)) { errno = EINVAL; return 0; }
    if (!capacity) return 0;
    struct FormatterCall call = {format->locale, &format->time, zone, zoneName};
    return rpgmr_darwin_strftime(output, capacity, pattern, value, &call);
}
