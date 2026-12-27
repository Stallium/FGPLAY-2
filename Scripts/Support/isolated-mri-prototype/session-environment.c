// Linked into ONE disposable image. Hidden libc symbols bind that image's
// core, static extensions and binding objects locally, never the permanent
// host or another dylib. Verify the Mach-O bind/export tables when linking.
#include "session-environment.h"
#include <errno.h>
#include <pthread.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#define PUBLIC __attribute__((visibility("default")))
#define PRIVATE __attribute__((visibility("hidden")))

static pthread_mutex_t env_lock = PTHREAD_MUTEX_INITIALIZER;
static char *empty_environment[1];
PRIVATE char **environ = empty_environment;
static unsigned char *owned;
static size_t count, capacity;
static int initialized, disposed;
static pthread_key_t value_key;
static int key_created;

typedef struct ValueBuffer {
    char *bytes;
    size_t capacity;
    struct ValueBuffer *next;
} ValueBuffer;
static ValueBuffer *buffers;

struct RPGMREnvironmentRead {
    struct RPGMREnvironmentRead *chain, *previous, *next;
    char **entries;
    size_t count;
};
static RPGMREnvironmentRead *reads;

static int failure(int error) { errno = error; return -1; }
static int valid_name(const char *name) {
    return name && *name && !strchr(name, '=');
}
static size_t find_name(const char *name, size_t length) {
    size_t i;
    for (i = 0; i < count; ++i)
        if (!strncmp(environ[i], name, length) && environ[i][length] == '=')
            break;
    return i;
}
static int reserve(size_t needed) {
    if (needed <= capacity) return 0;
    if (needed > (SIZE_MAX / sizeof(char *)) - 1) return failure(ENOMEM);
    size_t next = capacity ? capacity : 16;
    while (next < needed) {
        if (next > ((SIZE_MAX / sizeof(char *)) - 1) / 2) { next = needed; break; }
        next *= 2;
    }
    char **table = calloc(next + 1, sizeof(char *));
    unsigned char *flags = calloc(next, 1);
    if (!table || !flags) { free(table); free(flags); return failure(ENOMEM); }
    if (count) {
        memcpy(table, environ, count * sizeof(char *));
        memcpy(flags, owned, count);
    }
    if (environ != empty_environment) free(environ);
    free(owned);
    environ = table; owned = flags; capacity = next;
    return 0;
}
static void clear_entries(void) {
    for (size_t i = 0; i < count; ++i) if (owned[i]) free(environ[i]);
    if (environ != empty_environment) free(environ);
    free(owned);
    environ = empty_environment; owned = NULL; count = capacity = 0;
}
static int assign_entry(char *entry, int owns_entry) {
    const char *equals = strchr(entry, '=');
    size_t index = find_name(entry, (size_t)(equals - entry));
    if (index == count) {
        if (reserve(count + 1)) return -1;
        ++count;
        environ[count] = NULL;
    } else if (environ[index] == entry) {
        return 0;
    } else if (owned[index]) {
        free(environ[index]);
    }
    environ[index] = entry; owned[index] = owns_entry != 0;
    return 0;
}
static void release_value_buffer(void *value) {
    ValueBuffer *buffer = value;
    if (!buffer) return;
    pthread_mutex_lock(&env_lock);
    ValueBuffer **cursor = &buffers;
    while (*cursor && *cursor != buffer) cursor = &(*cursor)->next;
    if (*cursor) *cursor = buffer->next;
    free(buffer->bytes); free(buffer);
    pthread_mutex_unlock(&env_lock);
}

PUBLIC int rpgmr_session_environment_initialize(const char *const *entries, size_t length) {
    if (length && !entries) return failure(EINVAL);
    // Validate before making any changes. Counted input avoids reading a host
    // environ array while another component might replace that global array.
    for (size_t i = 0; i < length; ++i) {
        const char *equals = entries[i] ? strchr(entries[i], '=') : NULL;
        if (!equals || equals == entries[i]) return failure(EINVAL);
    }
    pthread_mutex_lock(&env_lock);
    if (initialized || disposed) {
        pthread_mutex_unlock(&env_lock); return failure(EALREADY);
    }
    int error = 0;
    for (size_t i = 0; i < length; ++i) {
        char *copy = strdup(entries[i]);
        if (!copy) { error = ENOMEM; break; }
        if (assign_entry(copy, 1)) { error = errno; free(copy); break; }
    }
    if (!error) {
        error = pthread_key_create(&value_key, release_value_buffer);
        if (!error) key_created = 1;
    }
    if (error) clear_entries();
    else initialized = 1;
    pthread_mutex_unlock(&env_lock);
    return error ? failure(error) : 0;
}

PUBLIC char *rpgmr_session_environment_get(const char *name) {
    if (!valid_name(name)) { errno = EINVAL; return NULL; }
    pthread_mutex_lock(&env_lock);
    if (!initialized) { pthread_mutex_unlock(&env_lock); errno = EINVAL; return NULL; }
    size_t index = find_name(name, strlen(name));
    if (index == count) { pthread_mutex_unlock(&env_lock); return NULL; }
    const char *value = strchr(environ[index], '=') + 1;
    size_t length = strlen(value) + 1;
    ValueBuffer *buffer = pthread_getspecific(value_key);
    if (!buffer) {
        buffer = calloc(1, sizeof(*buffer));
        if (!buffer) { pthread_mutex_unlock(&env_lock); errno = ENOMEM; return NULL; }
        int error = pthread_setspecific(value_key, buffer);
        if (error) { free(buffer); pthread_mutex_unlock(&env_lock); errno = error; return NULL; }
        buffer->next = buffers; buffers = buffer;
    }
    if (length > buffer->capacity) {
        char *bytes = realloc(buffer->bytes, length);
        if (!bytes) { pthread_mutex_unlock(&env_lock); errno = ENOMEM; return NULL; }
        buffer->bytes = bytes; buffer->capacity = length;
    }
    memcpy(buffer->bytes, value, length);
    pthread_mutex_unlock(&env_lock);
    return buffer->bytes;
}

PUBLIC int rpgmr_session_environment_set(const char *name, const char *value, int overwrite) {
    if (!valid_name(name) || !value) return failure(EINVAL);
    size_t n = strlen(name), v = strlen(value);
    if (n > SIZE_MAX - 2 || v > SIZE_MAX - n - 2) return failure(ENOMEM);
    pthread_mutex_lock(&env_lock);
    if (!initialized) { pthread_mutex_unlock(&env_lock); return failure(EINVAL); }
    size_t index = find_name(name, n);
    if (index < count && (!overwrite || !strcmp(environ[index] + n + 1, value))) {
        pthread_mutex_unlock(&env_lock); return 0;
    }
    char *entry = malloc(n + v + 2);
    if (!entry) { pthread_mutex_unlock(&env_lock); return failure(ENOMEM); }
    memcpy(entry, name, n); entry[n] = '='; memcpy(entry + n + 1, value, v + 1);
    int result = assign_entry(entry, 1), error = errno;
    if (result) free(entry);
    pthread_mutex_unlock(&env_lock);
    return result ? failure(error) : 0;
}

PUBLIC int rpgmr_session_environment_unset(const char *name) {
    if (!valid_name(name)) return failure(EINVAL);
    pthread_mutex_lock(&env_lock);
    if (!initialized) { pthread_mutex_unlock(&env_lock); return failure(EINVAL); }
    size_t index = find_name(name, strlen(name));
    if (index < count) {
        if (owned[index]) free(environ[index]);
        memmove(environ + index, environ + index + 1, (count - index) * sizeof(char *));
        memmove(owned + index, owned + index + 1, count - index - 1);
        --count;
    }
    pthread_mutex_unlock(&env_lock);
    return 0;
}

PUBLIC int rpgmr_session_environment_put(char *entry) {
    if (!entry || !*entry || *entry == '=') return failure(EINVAL);
    if (!strchr(entry, '=')) return rpgmr_session_environment_unset(entry);
    pthread_mutex_lock(&env_lock);
    if (!initialized) { pthread_mutex_unlock(&env_lock); return failure(EINVAL); }
    // POSIX putenv adopts the caller's mutable string without freeing it.
    int result = assign_entry(entry, 0), error = errno;
    pthread_mutex_unlock(&env_lock);
    return result ? failure(error) : 0;
}

static void free_read(RPGMREnvironmentRead *read) {
    for (size_t i = 0; i < read->count; ++i) free(read->entries[i]);
    free(read->entries); free(read);
}

PUBLIC RPGMREnvironmentRead *rpgmr_session_environment_read(
        RPGMREnvironmentRead *previous, const char *name) {
    pthread_mutex_lock(&env_lock);
    if (!initialized) { pthread_mutex_unlock(&env_lock); errno = EINVAL; return NULL; }
    size_t first = name ? find_name(name, strlen(name)) : 0;
    size_t length = name ? (first < count ? 1 : 0) : count;
    RPGMREnvironmentRead *read = calloc(1, sizeof(*read));
    if (read) read->entries = calloc(length + 1, sizeof(char *));
    if (!read || !read->entries) {
        free(read); pthread_mutex_unlock(&env_lock); errno = ENOMEM; return NULL;
    }
    for (size_t i = 0; i < length; ++i) {
        const char *entry = environ[first + i];
        // A named read returns only the value; enumeration returns name=value.
        if (name) entry = strchr(entry, '=') + 1;
        read->entries[i] = strdup(entry);
        if (!read->entries[i]) {
            free_read(read); pthread_mutex_unlock(&env_lock); errno = ENOMEM; return NULL;
        }
        ++read->count;
    }
    read->chain = previous;
    read->next = reads;
    if (reads) reads->previous = read;
    reads = read;
    pthread_mutex_unlock(&env_lock);
    return read;
}

PUBLIC char **rpgmr_session_environment_read_entries(RPGMREnvironmentRead *read) {
    return read->entries;
}

PUBLIC void rpgmr_session_environment_read_release(void *value) {
    pthread_mutex_lock(&env_lock);
    RPGMREnvironmentRead *read = value;
    while (read) {
        RPGMREnvironmentRead *chain = read->chain;
        if (read->previous) read->previous->next = read->next;
        else reads = read->next;
        if (read->next) read->next->previous = read->previous;
        free_read(read); read = chain;
    }
    pthread_mutex_unlock(&env_lock);
}

PUBLIC size_t rpgmr_session_environment_read_count(void) {
    pthread_mutex_lock(&env_lock);
    size_t length = 0;
    for (RPGMREnvironmentRead *read = reads; read; read = read->next) ++length;
    pthread_mutex_unlock(&env_lock);
    return length;
}

PUBLIC void rpgmr_session_environment_destroy(void) {
    pthread_mutex_lock(&env_lock);
    if (key_created) { pthread_key_delete(value_key); key_created = 0; }
    while (buffers) {
        ValueBuffer *next = buffers->next;
        free(buffers->bytes); free(buffers); buffers = next;
    }
    while (reads) {
        RPGMREnvironmentRead *next = reads->next;
        free_read(reads); reads = next;
    }
    clear_entries(); initialized = 0; disposed = 1;
    pthread_mutex_unlock(&env_lock);
}

// Private-external Mach-O definitions resolve undefined references from cached
// static extensions too. They are absent from the image's exported symbol trie.
PRIVATE char *getenv(const char *name) { return rpgmr_session_environment_get(name); }
PRIVATE int setenv(const char *name, const char *value, int overwrite) {
    return rpgmr_session_environment_set(name, value, overwrite);
}
PRIVATE int unsetenv(const char *name) { return rpgmr_session_environment_unset(name); }
PRIVATE int putenv(char *entry) { return rpgmr_session_environment_put(entry); }
PRIVATE char ***_NSGetEnviron(void) { return &environ; }
