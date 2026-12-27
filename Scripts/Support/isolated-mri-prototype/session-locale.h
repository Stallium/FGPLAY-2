#ifndef RPGMR_SESSION_LOCALE_H
#define RPGMR_SESSION_LOCALE_H
#include <langinfo.h>
#ifdef __cplusplus
extern "C" {
#endif
/* Explicit immutable locale for this disposable image. Initialize before any
 * MRI/extension caller, destroy after all have joined. Empty names are rejected
 * because libc interprets them using the process environment. No setlocale or
 * uselocale call and no mutation of the host/thread locale. */
int rpgmr_session_locale_initialize(const char *name);
int rpgmr_session_locale_destroy(void);
char *rpgmr_session_locale_information(nl_item item);
#ifdef __cplusplus
}
#endif
#endif
