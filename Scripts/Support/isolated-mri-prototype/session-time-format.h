#ifndef RPGMR_SESSION_TIME_FORMAT_H
#define RPGMR_SESSION_TIME_FORMAT_H
#include "session-time-zone.h"
#include <stddef.h>
#ifdef __cplusplus
extern "C" {
#endif
typedef struct RPGMRTimeFormat RPGMRTimeFormat;
/* Captures one explicit locale. Never calls setlocale, uselocale or tzset.
 * Non-C locales require validated system LC_TIME data for the two Darwin
 * fields not exposed by nl_langinfo_l. Unsupported/mismatched data fails. */
RPGMRTimeFormat *rpgmr_time_format_create(const char *localeName);
void rpgmr_time_format_destroy(RPGMRTimeFormat *format);
size_t rpgmr_time_format(RPGMRTimeFormat *format, RPGMRTimeZone *zone,
                         const char *zoneName, char *output, size_t capacity,
                         const char *pattern, const struct tm *value);
#ifdef __cplusplus
}
#endif
#endif
