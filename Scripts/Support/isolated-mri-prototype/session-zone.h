#ifndef RPGMR_SESSION_ZONE_H
#define RPGMR_SESSION_ZONE_H
#include <stdlib.h>
#ifndef RPGMR_RUBY18_ZONE
#include <string.h>
#endif
void *rpgmr_session_malloc(size_t);
void *rpgmr_session_calloc(size_t,size_t);
void *rpgmr_session_realloc(void *,size_t);
void rpgmr_session_free(void *);
int rpgmr_session_posix_memalign(void **,size_t,size_t);
char *rpgmr_session_strdup(const char *);
char *rpgmr_session_strndup(const char *,size_t);
void rpgmr_session_zone_destroy(void);
/* A Ruby exception exit status is independent of native cleanup completion.
 * Only patched core return paths after finalizers/joins/destruction publish
 * this receipt. The loader must require it before bulk disposal. */
__attribute__((visibility("hidden"))) int rpgmr_session_cleanup_result(int);
__attribute__((visibility("default"))) int rpgmr_session_cleanup_complete(void);
#ifndef RPGMR_ALLOCATOR_IMPL
#define malloc rpgmr_session_malloc
#define calloc rpgmr_session_calloc
#define realloc rpgmr_session_realloc
#define posix_memalign rpgmr_session_posix_memalign
#define strdup rpgmr_session_strdup
#define strndup rpgmr_session_strndup
#ifdef RPGMR_SESSION_DIRECT_FREE
/* Ruby 1.8 and 1.9 free every dead string/array/hash buffer through free()
 * while the game is stopped for a collection; route it to this zone directly. */
#define free rpgmr_session_free
#endif
#endif
#endif
