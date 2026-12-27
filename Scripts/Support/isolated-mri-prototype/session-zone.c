#define RPGMR_ALLOCATOR_IMPL
#include "session-zone.h"
#include "session-environment.h"
#include <malloc/malloc.h>
#include <string.h>
#include <pthread.h>
#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <stdatomic.h>
static _Atomic int cleanupComplete;
int rpgmr_session_cleanup_result(int status) {
    atomic_store_explicit(&cleanupComplete, 1, memory_order_release);
    return status;
}
int rpgmr_session_cleanup_complete(void) {
    return atomic_load_explicit(&cleanupComplete, memory_order_acquire);
}
static malloc_zone_t *rpgmr_zone;
static pthread_once_t rpgmr_zone_once = PTHREAD_ONCE_INIT;
static void create_zone(void) {
    rpgmr_zone=malloc_create_zone(0,0);
    if (!rpgmr_zone) abort();
    malloc_set_zone_name(rpgmr_zone,"RPGMR Disposable MRI");
}
static malloc_zone_t *zone(void) {
    pthread_once(&rpgmr_zone_once,create_zone);
    if(!rpgmr_zone) abort();
    return rpgmr_zone;
}
void *rpgmr_session_malloc(size_t n) { return malloc_zone_malloc(zone(),n); }
void *rpgmr_session_calloc(size_t n,size_t s) {
    if(s && n > SIZE_MAX/s) { errno=ENOMEM; return NULL; }
    return malloc_zone_calloc(zone(),n,s);
}
// Asks only this zone whether it owns p. malloc_zone_from_ptr and libc free
// query every registered zone in order, and the audio stack's allocator zones
// answer with a skiplist search: that walk was 70 % of a Ruby 1.8 collection
// and half of a Ruby 1.9 one.
static int owns(malloc_zone_t *z,const void *p) { return z->size(z,p)!=0; }
void *rpgmr_session_realloc(void *p,size_t n) {
    if(!p) return rpgmr_session_malloc(n);
    if(owns(zone(),p)) return malloc_zone_realloc(zone(),p,n);
    void *q=rpgmr_session_malloc(n);
    if(q) { size_t old=malloc_size(p); memcpy(q,p,old<n?old:n); free(p); }
    return q;
}
void rpgmr_session_free(void *p) {
    if(!p) return;
    malloc_zone_t *z=zone();
    // Pointers from libc or the host (getaddrinfo, realpath) keep libc free.
    if(owns(z,p)) malloc_zone_free(z,p); else free(p);
}
int rpgmr_session_posix_memalign(void **p,size_t a,size_t n) {
    if(a<sizeof(void*) || (a & (a-1)))return EINVAL;
    void *q=malloc_zone_memalign(zone(),a,n);
    if(!q)return ENOMEM;
    *p=q; return 0;
}
char *rpgmr_session_strndup(const char *s,size_t n) {
    size_t len=strnlen(s,n); char *p=rpgmr_session_malloc(len+1);
    if(p){memcpy(p,s,len);p[len]=0;} return p;
}
char *rpgmr_session_strdup(const char *s) { return rpgmr_session_strndup(s,strlen(s)); }
__attribute__((visibility("default"))) void rpgmr_session_zone_destroy(void) {
    // VM workers have already quiesced. Retire the private environment/TLS
    // before disposing the allocator or unmapping its key destructor code.
    rpgmr_session_environment_destroy();
    if(rpgmr_zone) {
        malloc_statistics_t stats; malloc_zone_statistics(rpgmr_zone,&stats);
        fprintf(stderr,"RPGMR_ZONE pending_blocks=%u pending_bytes=%zu\n",stats.blocks_in_use,stats.size_in_use);
        malloc_destroy_zone(rpgmr_zone); rpgmr_zone=NULL;
    }
}
