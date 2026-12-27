/* Candidate locale/charmap boundary, not a general libc locale interposer.
 * Compile without the MRI allocator; lifetime includes Ruby cleanup. */
#include "session-locale.h"
#include <xlocale.h>
#include <errno.h>
#include <stdlib.h>
#include <string.h>

static locale_t sessionLocale;
static char *sessionCodeset;
static int localeWasInitialized;

int rpgmr_session_locale_initialize(const char *name) {
    if (localeWasInitialized) { errno = EALREADY; return -1; }
    if (!name || !*name) { errno = EINVAL; return -1; }
    locale_t candidate = newlocale(LC_ALL_MASK, name, NULL);
    if (!candidate) return -1;
    const char *codeset = nl_langinfo_l(CODESET, candidate);
    char *copy = codeset ? strdup(codeset) : NULL;
    if (!copy) {
        freelocale(candidate);
        errno = ENOMEM;
        return -1;
    }
    sessionLocale = candidate;
    sessionCodeset = copy;
    localeWasInitialized = 1;
    return 0;
}

char *rpgmr_session_locale_information(nl_item item) {
    static char unavailable[] = "";
    if (!sessionLocale) { errno = ENXIO; return unavailable; }
    /* MRI19/31 and NKF retain/read CODESET independently of host locale changes.
     * Other items are backed by the owned immutable locale_t until teardown. */
    return item == CODESET ? sessionCodeset : nl_langinfo_l(item, sessionLocale);
}

int rpgmr_session_locale_destroy(void) {
    if (!sessionLocale) { errno = ENXIO; return -1; }
    int saved = errno;
    freelocale(sessionLocale);
    free(sessionCodeset);
    sessionLocale = NULL;
    sessionCodeset = NULL;
    errno = saved;
    return 0;
}

/* Only linked when the explicit locale initialization ABI is adopted. */
__attribute__((visibility("hidden"))) char *nl_langinfo(nl_item item) {
    return rpgmr_session_locale_information(item);
}
