#ifndef RPGMR_SESSION_TIME_FORMAT_INTERNAL_H
#define RPGMR_SESSION_TIME_FORMAT_INTERNAL_H
#include "session-time-format.h"
#include <xlocale.h>
#include <limits.h>
#include <stdio.h>

/* Named fields retain the pinned Darwin lc_time_T order. No private libc
 * headers, symbols or structure pointers are used at runtime. */
struct lc_time_T {
    const char *mon[12], *month[12], *wday[7], *weekday[7];
    const char *X_fmt, *x_fmt, *c_fmt, *am, *pm, *date_fmt;
    const char *alt_month[12], *md_order, *ampm_fmt;
};
struct RPGMRTimeFormat {
    locale_t locale;
    struct lc_time_T time;
    char *owned[58];
};
struct FormatterCall {
    locale_t locale;
    struct lc_time_T *time;
    RPGMRTimeZone *zone;
    const char *zoneName;
};

#define DAYSPERWEEK 7
#define MONSPERYEAR 12
#define HOURSPERDAY 24
#define SECSPERMIN 60
#define MINSPERHOUR 60
#define DAYSPERNYEAR 365
#define DAYSPERLYEAR 366
#define TM_YEAR_BASE 1900
#define TM_JANUARY 0
#define TM_DECEMBER 11
#define TM_ZONE tm_zone
#define TM_GMTOFF tm_gmtoff
#define TYPE_SIGNED(type) (((type)-1) < 0)
#define INT_STRLEN_MAXIMUM(type) ((sizeof(type) * CHAR_BIT + 2) / 3 + 1)
#define isleap_sum(a, b) ((((a) % 4 + (b) % 4) % 4 == 0) && \
    ((((a) % 100 + (b) % 100) % 100 != 0) || (((a) % 400 + (b) % 400) % 400 == 0)))
#define NO_RUN_TIME_WARNINGS_ABOUT_YEAR_2000_PROBLEMS_THANK_YOU 1

static const char *formatZoneName(struct FormatterCall *call, const struct tm *value) {
    struct tm copy = *value;
    copy.tm_wday = -1;
    rpgmr_time_zone_mktime(call->zone, call->zoneName, &copy);
    return copy.tm_wday >= 0 && copy.tm_zone ? copy.tm_zone : "";
}
#endif
