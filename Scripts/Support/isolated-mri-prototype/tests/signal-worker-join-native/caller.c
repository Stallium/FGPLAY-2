/* PREPARATION ONLY: separate image caller, ordinary pthread declarations.
 * Link to the real domain module after root finalizes the join contract.
 * No runtime implementation copied here. Not compiled or executed yet. */
#include <pthread.h>
#define EXPORT __attribute__((visibility("default")))
EXPORT int fixture_image_create(pthread_t *thread, const pthread_attr_t *attributes,
                                void *(*start)(void *), void *context) {
    return pthread_create(thread, attributes, start, context);
}
EXPORT int fixture_image_join(pthread_t thread, void **result) {
    return pthread_join(thread, result);
}
