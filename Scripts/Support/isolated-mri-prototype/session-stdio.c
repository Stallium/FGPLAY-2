/* Experimental, image-local Darwin standard streams. Do not build with the
 * Ruby zone allocator header: these objects also survive Ruby cleanup. */
#include "session-stdio.h"
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/uio.h>
#include <unistd.h>

#if !defined(__APPLE__)
#error This prototype requires Darwin funopen and libc ABI verification.
#endif

typedef struct Descriptor {
    int fd;
    unsigned borrowers;
    int retired;
} Descriptor;

typedef struct Stream {
    FILE *file;
    int logical;
    int standard;
    int readable, writable;
    unsigned pins;
    int closing;
    struct Stream *next;
} Stream;

static pthread_mutex_t descriptorLock = PTHREAD_MUTEX_INITIALIZER;
static pthread_mutex_t streamLock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t streamUnpinned = PTHREAD_COND_INITIALIZER;
static unsigned activeBorrows;
static Descriptor *slots[3];
static Stream *streams;
static FILE *standardStreams[3];
static int initialized;
static void *libcHandle;

/* Resolve in libSystem explicitly. A local definition must never call itself
 * through dyld's normal lookup, nor interpose globally into the host. */
#define REAL(result, name, parameters) static result (*native_##name) parameters
REAL(ssize_t, read, (int, void *, size_t));
REAL(ssize_t, write, (int, const void *, size_t));
REAL(int, close, (int));
REAL(int, dup, (int));
REAL(int, dup2, (int, int));
REAL(int, fcntl, (int, int, ...));
REAL(off_t, lseek, (int, off_t, int));
REAL(int, select, (int, fd_set *, fd_set *, fd_set *, struct timeval *));
REAL(int, pselect, (int, fd_set *, fd_set *, fd_set *, const struct timespec *, const sigset_t *));
REAL(int, select_extended, (int, fd_set *, fd_set *, fd_set *, struct timeval *));
REAL(int, pselect_extended, (int, fd_set *, fd_set *, fd_set *, const struct timespec *, const sigset_t *));
REAL(int, poll, (struct pollfd *, nfds_t, int));
REAL(FILE *, fdopen, (int, const char *));
REAL(FILE *, fdopen_extended, (int, const char *));
REAL(FILE *, fopen, (const char *, const char *));
REAL(FILE *, fopen_extended, (const char *, const char *));
REAL(FILE *, freopen, (const char *, const char *, FILE *));
REAL(int, fclose, (FILE *));
REAL(int, fflush, (FILE *));
REAL(int, fileno, (FILE *));
#undef REAL

static int logicalFD(int fd) { return fd >= 0 && fd < 3; }

/* A creator can return OS fd0..2 when the host left that slot closed. Those
 * numbers denote private standard streams inside this image, so do not expose
 * a newly created resource with that number. Preserve FD_CLOEXEC on promotion.
 * This does not reserve process slots: allocation can briefly occupy an empty
 * OS slot. The host must not concurrently reuse/operate on a closed slot. */
static int duplicateCreatedDescriptor(int fd) {
    int flags = native_fcntl(fd, F_GETFD);
    if (flags < 0) return -1;
    return native_fcntl(fd, flags & FD_CLOEXEC ? F_DUPFD_CLOEXEC : F_DUPFD, 3);
}

static int promoteCreatedDescriptor(int fd) {
    if (!logicalFD(fd)) return fd;
    int previous = errno;
    int result = duplicateCreatedDescriptor(fd), saved = errno;
    native_close(fd);
    errno = result < 0 ? saved : previous;
    return result;
}

static int resolveLibc(void) {
    libcHandle = dlopen("/usr/lib/libSystem.B.dylib", RTLD_NOW | RTLD_LOCAL);
    if (!libcHandle) { errno = ENOSYS; return -1; }
#define LOAD(name) do { *(void **)(&native_##name) = dlsym(libcHandle, #name); \
    if (!native_##name) { dlclose(libcHandle); libcHandle = NULL; errno = ENOSYS; return -1; } } while (0)
    LOAD(read); LOAD(write); LOAD(close); LOAD(dup); LOAD(dup2); LOAD(fcntl);
    LOAD(lseek); LOAD(select); LOAD(pselect); LOAD(poll); LOAD(fdopen); LOAD(freopen);
    LOAD(fclose); LOAD(fflush); LOAD(fileno); LOAD(fopen);
#undef LOAD
    *(void **)(&native_select_extended) = dlsym(libcHandle, "select$DARWIN_EXTSN");
    *(void **)(&native_pselect_extended) = dlsym(libcHandle, "pselect$DARWIN_EXTSN");
    *(void **)(&native_fopen_extended) = dlsym(libcHandle, "fopen$DARWIN_EXTSN");
    *(void **)(&native_fdopen_extended) = dlsym(libcHandle, "fdopen$DARWIN_EXTSN");
    if (!native_select_extended || !native_pselect_extended || !native_fopen_extended || !native_fdopen_extended) {
        dlclose(libcHandle); libcHandle = NULL; errno = ENOSYS; return -1;
    }
    return 0;
}

/* Borrowing pins the open file description across a blocking call. A logical
 * close/reopen retires it, and its OS fd is closed by the last borrower. This
 * prevents an in-flight call from following an OS descriptor number reused
 * for an unrelated file. No mutex is held during read/write/select/poll. */
static Descriptor *borrow(int logical) {
    Descriptor *d;
    pthread_mutex_lock(&descriptorLock);
    d = initialized ? slots[logical] : NULL;
    if (d) { ++d->borrowers; ++activeBorrows; }
    pthread_mutex_unlock(&descriptorLock);
    if (!d) errno = EBADF;
    return d;
}

static void disposeDescriptor(Descriptor *d) {
    if (!d) return;
    int saved = errno;
    native_close(d->fd);
    free(d);
    errno = saved;
}

static void release(Descriptor *d) {
    if (!d) return;
    pthread_mutex_lock(&descriptorLock);
    --activeBorrows;
    int dispose = --d->borrowers == 0 && d->retired;
    pthread_mutex_unlock(&descriptorLock);
    if (dispose) disposeDescriptor(d);
}

static int replace(int logical, Descriptor *replacement) {
    pthread_mutex_lock(&descriptorLock);
    if (!initialized) {
        pthread_mutex_unlock(&descriptorLock);
        errno = ENXIO;
        return -1;
    }
    Descriptor *old = slots[logical];
    slots[logical] = replacement;
    int dispose = old && old->borrowers == 0;
    if (old) old->retired = 1;
    pthread_mutex_unlock(&descriptorLock);
    if (dispose) disposeDescriptor(old);
    return 0;
}

ssize_t rpgmr_session_stdio_read(int fd, void *buffer, size_t size) {
    if (!native_read) { errno = ENXIO; return -1; }
    if (!logicalFD(fd)) return native_read(fd, buffer, size);
    Descriptor *d = borrow(fd);
    if (!d) return -1;
    ssize_t result = native_read(d->fd, buffer, size);
    release(d);
    return result;
}

ssize_t rpgmr_session_stdio_write(int fd, const void *buffer, size_t size) {
    if (!native_write) { errno = ENXIO; return -1; }
    if (!logicalFD(fd)) return native_write(fd, buffer, size);
    Descriptor *d = borrow(fd);
    if (!d) return -1;
    ssize_t result = native_write(d->fd, buffer, size);
    release(d);
    return result;
}

int rpgmr_session_stdio_close(int fd) {
    if (!native_close) { errno = ENXIO; return -1; }
    if (!logicalFD(fd)) return native_close(fd);
    pthread_mutex_lock(&descriptorLock);
    Descriptor *d = initialized ? slots[fd] : NULL;
    if (d) { slots[fd] = NULL; d->retired = 1; }
    int dispose = d && d->borrowers == 0;
    pthread_mutex_unlock(&descriptorLock);
    if (!d) { errno = EBADF; return -1; }
    if (dispose) disposeDescriptor(d);
    return 0;
}

int rpgmr_session_stdio_dup(int fd) {
    if (!native_dup) { errno = ENXIO; return -1; }
    Descriptor *d = logicalFD(fd) ? borrow(fd) : NULL;
    if (logicalFD(fd) && !d) return -1;
    /* Keep results out of the logical namespace, even if the host has closed
     * one of its own standard descriptors after initialization. */
    int result = native_fcntl(d ? d->fd : fd, F_DUPFD, 3);
    release(d);
    return result;
}

int rpgmr_session_stdio_dup2(int source, int destination) {
    if (!native_dup2) { errno = ENXIO; return -1; }
    Descriptor *d = logicalFD(source) ? borrow(source) : NULL;
    if (logicalFD(source) && !d) return -1;
    int sourceFD = d ? d->fd : source;
    if (source == destination) {
        int result = native_fcntl(sourceFD, F_GETFD) < 0 ? -1 : destination;
        release(d);
        return result;
    }
    if (!logicalFD(destination)) {
        int result = native_dup2(sourceFD, destination);
        release(d);
        return result;
    }
    Descriptor *replacement = calloc(1, sizeof(*replacement));
    if (!replacement) { release(d); errno = ENOMEM; return -1; }
    replacement->fd = native_fcntl(sourceFD, F_DUPFD_CLOEXEC, 3);
    release(d);
    if (replacement->fd < 0) { free(replacement); return -1; }
    if (replace(destination, replacement) < 0) { disposeDescriptor(replacement); return -1; }
    return destination;
}

off_t rpgmr_session_stdio_lseek(int fd, off_t offset, int whence) {
    if (!native_lseek) { errno = ENXIO; return -1; }
    Descriptor *d = logicalFD(fd) ? borrow(fd) : NULL;
    if (logicalFD(fd) && !d) return -1;
    off_t result = native_lseek(d ? d->fd : fd, offset, whence);
    release(d);
    return result;
}

static int cookieRead(void *cookie, char *buffer, int size) {
    Stream *s = cookie;
    if (!s->readable) { errno = EBADF; return -1; }
    return (int)rpgmr_session_stdio_read(s->logical, buffer, (size_t)size);
}
static int cookieWrite(void *cookie, const char *buffer, int size) {
    Stream *s = cookie;
    if (!s->writable) { errno = EBADF; return -1; }
    return (int)rpgmr_session_stdio_write(s->logical, buffer, (size_t)size);
}
static fpos_t cookieSeek(void *cookie, fpos_t offset, int whence) {
    return (fpos_t)rpgmr_session_stdio_lseek(((Stream *)cookie)->logical, (off_t)offset, whence);
}
static int cookieClose(void *cookie) {
    Stream *stream = cookie;
    int result = rpgmr_session_stdio_close(stream->logical);
    if (result < 0 && errno == EBADF) result = 0;
    pthread_mutex_lock(&streamLock);
    Stream **link = &streams;
    while (*link && *link != stream) link = &(*link)->next;
    if (*link) *link = stream->next;
    pthread_mutex_unlock(&streamLock);
    free(stream);
    return result;
}

static FILE *makeStream(int logical, int standard, int readable, int writable) {
    Stream *s = calloc(1, sizeof(*s));
    if (!s) return NULL;
    s->logical = logical;
    s->standard = standard;
    s->readable = readable;
    s->writable = writable;
    s->file = funopen(s, cookieRead, cookieWrite, cookieSeek, cookieClose);
    if (!s->file) { free(s); return NULL; }
    /* Darwin FILE._file remains -1: setting it to 0/1/2 could let libc perform
     * internal operations on the host fd, bypassing the cookie callbacks. */
    setvbuf(s->file, NULL, _IONBF, 0);
    pthread_mutex_lock(&streamLock);
    s->next = streams;
    streams = s;
    pthread_mutex_unlock(&streamLock);
    return s->file;
}

static int streamLogical(FILE *file, int *standard) {
    int result = -1;
    pthread_mutex_lock(&streamLock);
    for (Stream *s = streams; s; s = s->next) {
        if (s->file == file) { result = s->logical; if (standard) *standard = s->standard; break; }
    }
    pthread_mutex_unlock(&streamLock);
    return result;
}

/* Regular FILEs created by this image belong to its flush-all and teardown,
 * too. They use libc's ordinary FILE representation, not logical-fd cookies.
 * Allocate bookkeeping before opening so ENOMEM never leaves an untracked
 * FILE, and a failed fdopen still leaves ownership with its caller. */
static FILE *trackRegular(Stream *record, FILE *file) {
    if (!file) { int saved = errno; free(record); errno = saved; return NULL; }
    record->file = file;
    record->logical = -1;
    pthread_mutex_lock(&streamLock);
    record->next = streams;
    streams = record;
    pthread_mutex_unlock(&streamLock);
    return file;
}

static FILE *openFileTracked(const char *path, const char *mode, int extended) {
    if (!initialized) { errno = ENXIO; return NULL; }
    Stream *record = calloc(1, sizeof(*record));
    if (!record) { errno = ENOMEM; return NULL; }
    FILE *file = (extended ? native_fopen_extended : native_fopen)(path, mode);
    if (file && logicalFD(native_fileno(file))) {
        /* Newly opened, unpublished FILE: no buffered data or caller aliases.
         * Use libc APIs to move its descriptor, without patching FILE internals
         * or reopening/truncating the path a second time. */
        int fd = duplicateCreatedDescriptor(native_fileno(file));
        FILE *replacement = fd < 0 ? NULL :
            (extended ? native_fdopen_extended : native_fdopen)(fd, mode);
        int saved = errno;
        if (fd >= 0 && !replacement) native_close(fd);
        int closed = native_fclose(file);
        if (closed && replacement) {
            saved = errno;
            native_fclose(replacement);
            replacement = NULL;
        }
        file = replacement;
        errno = saved;
    }
    return trackRegular(record, file);
}

FILE *rpgmr_session_stdio_fopen(const char *path, const char *mode) {
    return openFileTracked(path, mode, 0);
}

static void unlinkStream(Stream *record) {
    Stream **link = &streams;
    while (*link && *link != record) link = &(*link)->next;
    if (*link) *link = record->next;
}

/* Caller holds no libc FILE lock while waiting for a flush-all pin. Closing
 * the same FILE concurrently from two clients remains libc's undefined use. */
static Stream *beginStreamClose(FILE *file) {
    pthread_mutex_lock(&streamLock);
    Stream *record = streams;
    while (record && record->file != file) record = record->next;
    if (record) {
        record->closing = 1;
        while (record->pins) pthread_cond_wait(&streamUnpinned, &streamLock);
    }
    pthread_mutex_unlock(&streamLock);
    return record;
}

FILE *rpgmr_session_stdio_stream(int logical) {
    if (!logicalFD(logical) || !initialized) { errno = ENXIO; return NULL; }
    return standardStreams[logical];
}

int rpgmr_session_stdio_fileno(FILE *stream) {
    if (!stream || !native_fileno) { errno = EBADF; return -1; }
    int logical = streamLogical(stream, NULL);
    return logical >= 0 ? logical : native_fileno(stream);
}

static int modeFlags(const char *mode, int *readable, int *writable) {
    if (!mode || !*mode) { errno = EINVAL; return -1; }
    int plus = 0, exclusive = 0;
    for (const char *p = mode + 1; *p; ++p) {
        if (*p == '+') plus = 1;
        else if (*p == 'x') exclusive = 1;
        else if (*p != 'b' && *p != 'e') { errno = EINVAL; return -1; }
    }
    *readable = mode[0] == 'r' || plus;
    *writable = mode[0] != 'r' || plus;
    switch (mode[0]) {
        case 'r': return plus ? O_RDWR : O_RDONLY;
        case 'w': return (plus ? O_RDWR : O_WRONLY) | O_CREAT | O_TRUNC | (exclusive ? O_EXCL : 0);
        case 'a': return (plus ? O_RDWR : O_WRONLY) | O_CREAT | O_APPEND | (exclusive ? O_EXCL : 0);
        default: errno = EINVAL; return -1;
    }
}

static FILE *openDescriptorTracked(int fd, const char *mode, int extended) {
    if (!initialized) { errno = ENXIO; return NULL; }
    if (!logicalFD(fd)) {
        Stream *record = calloc(1, sizeof(*record));
        if (!record) { errno = ENOMEM; return NULL; }
        return trackRegular(record, (extended ? native_fdopen_extended : native_fdopen)(fd, mode));
    }
    int readable, writable;
    int flags = modeFlags(mode, &readable, &writable);
    if (flags < 0) return NULL;
    Descriptor *d = borrow(fd);
    if (!d) return NULL;
    int existing = native_fcntl(d->fd, F_GETFL);
    int access = existing & O_ACCMODE;
    if (existing < 0 || (readable && access == O_WRONLY) || (writable && access == O_RDONLY)) {
        release(d); errno = EINVAL; return NULL;
    }
    if ((flags & O_APPEND) && native_fcntl(d->fd, F_SETFL, existing | O_APPEND) < 0) {
        release(d); return NULL;
    }
    release(d);
    return makeStream(fd, 0, readable, writable);
}

FILE *rpgmr_session_stdio_fdopen(int fd, const char *mode) {
    return openDescriptorTracked(fd, mode, 0);
}

int rpgmr_session_stdio_fclose(FILE *stream) {
    if (!stream || !native_fclose) { errno = EBADF; return EOF; }
    int standard = 0;
    int logical = streamLogical(stream, &standard);
    if (!standard) {
        Stream *record = beginStreamClose(stream);
        int regular = record && record->logical < 0;
        if (regular) {
            pthread_mutex_lock(&streamLock);
            unlinkStream(record);
            pthread_mutex_unlock(&streamLock);
        }
        int result = native_fclose(stream), saved = errno;
        if (regular) free(record); /* Cookies unlink/free in their callback. */
        errno = saved;
        return result;
    }
    /* Keep the standard FILE address valid until image disposal. Ruby 1.8 may
     * fclose(STDOUT), then reopen it. The virtual fd closes immediately, so
     * subsequent native writes fail EBADF instead of touching reused host FDs. */
    int result = native_fflush(stream);
    int saved = errno;
    if (rpgmr_session_stdio_close(logical) < 0) return EOF;
    if (result) errno = saved;
    return result;
}

int rpgmr_session_stdio_fflush(FILE *stream) {
    if (!native_fflush) { errno = ENXIO; return EOF; }
    if (stream) return native_fflush(stream);
    /* No call to host fflush(NULL). Pin the managed FILEs; the list lock is
     * never held while libc takes a FILE lock or invokes a cookie callback. */
    pthread_mutex_lock(&streamLock);
    size_t count = 0;
    for (Stream *s = streams; s; s = s->next) if (!s->closing) ++count;
    Stream **snapshot = count ? calloc(count, sizeof(*snapshot)) : NULL;
    if (count && !snapshot) { pthread_mutex_unlock(&streamLock); errno = ENOMEM; return EOF; }
    size_t index = 0;
    for (Stream *s = streams; s; s = s->next) if (!s->closing) {
        ++s->pins; snapshot[index++] = s;
    }
    pthread_mutex_unlock(&streamLock);
    int result = 0, saved = 0;
    for (size_t i = 0; i < count; ++i) {
        if (native_fflush(snapshot[i]->file)) { result = EOF; saved = errno; }
        pthread_mutex_lock(&streamLock);
        --snapshot[i]->pins;
        pthread_cond_broadcast(&streamUnpinned);
        pthread_mutex_unlock(&streamLock);
    }
    free(snapshot);
    if (result) errno = saved;
    return result;
}

FILE *rpgmr_session_stdio_freopen(const char *path, const char *mode, FILE *stream) {
    if (!native_freopen || !stream) { errno = EBADF; return NULL; }
    int logical = streamLogical(stream, NULL);
    if (logical < 0) {
        Stream *record = beginStreamClose(stream);
        FILE *result = native_freopen(path, mode, stream);
        int saved = errno;
        if (result && logicalFD(native_fileno(result))) {
            /* Unlike a new fopen, a published FILE can have aliases. Do not
             * replace its address or mutate libc's private descriptor fields.
             * Treat this unsupported low-fd result as a failed reopen. */
            native_fclose(result);
            result = NULL;
            saved = ENOTSUP;
        }
        if (record) {
            pthread_mutex_lock(&streamLock);
            if (result) { record->file = result; record->closing = 0; }
            else unlinkStream(record); /* libc closes it even on failure. */
            pthread_mutex_unlock(&streamLock);
            if (!result) free(record);
        }
        errno = saved;
        return result;
    }
    int readable, writable;
    int flags = modeFlags(mode, &readable, &writable);
    if (flags < 0) return NULL;
    /* A NULL path requests libc-specific mode mutation. Reject explicitly;
     * it must not fall through to libc with a cookie FILE. */
    if (!path) { errno = ENOTSUP; return NULL; }
    flockfile(stream);
    native_fflush(stream);
    int fd = open(path, flags | O_CLOEXEC, 0666);
    if (fd < 0) {
        int saved = errno;
        rpgmr_session_stdio_close(logical);
        funlockfile(stream); errno = saved; return NULL;
    }
    fd = promoteCreatedDescriptor(fd);
    if (fd < 0) { funlockfile(stream); return NULL; }
    Descriptor *replacement = calloc(1, sizeof(*replacement));
    if (!replacement) { native_close(fd); funlockfile(stream); errno = ENOMEM; return NULL; }
    replacement->fd = fd;
    if (replace(logical, replacement) < 0) { disposeDescriptor(replacement); funlockfile(stream); return NULL; }
    fpurge(stream);
    clearerr(stream);
    pthread_mutex_lock(&streamLock);
    for (Stream *s = streams; s; s = s->next) if (s->file == stream) {
        s->readable = readable; s->writable = writable; break;
    }
    pthread_mutex_unlock(&streamLock);
    funlockfile(stream);
    return stream;
}

int rpgmr_session_stdio_initialize(const int descriptors[3]) {
    if (initialized || libcHandle) { errno = EALREADY; return -1; }
    if (!descriptors || descriptors[0] < 3 || descriptors[1] < 3 || descriptors[2] < 3 ||
        descriptors[0] == descriptors[1] || descriptors[0] == descriptors[2] || descriptors[1] == descriptors[2]) {
        errno = EINVAL; return -1;
    }
    if (resolveLibc()) return -1;
    Descriptor *pending[3] = {NULL, NULL, NULL};
    for (int i = 0; i < 3; ++i) {
        int flags = native_fcntl(descriptors[i], F_GETFL);
        if (flags < 0 || (i == 0 ? (flags & O_ACCMODE) == O_WRONLY : (flags & O_ACCMODE) == O_RDONLY)) {
            errno = EBADF; goto failure;
        }
        pending[i] = calloc(1, sizeof(*pending[i]));
        if (!pending[i]) { errno = ENOMEM; goto failure; }
        pending[i]->fd = descriptors[i];
        standardStreams[i] = makeStream(i, 1, 1, 1);
        if (!standardStreams[i]) goto failure;
    }
    for (int i = 0; i < 3; ++i) slots[i] = pending[i];
    initialized = 1;
    return 0;
failure: {
        int saved = errno;
        for (int i = 0; i < 3; ++i) {
            if (standardStreams[i]) native_fclose(standardStreams[i]);
            standardStreams[i] = NULL;
            free(pending[i]);
        }
        dlclose(libcHandle); libcHandle = NULL;
        errno = saved;
        return -1;
    }
}

int rpgmr_session_stdio_destroy(void) {
    if (!initialized) { errno = ENXIO; return -1; }
    pthread_mutex_lock(&descriptorLock);
    if (activeBorrows) {
        pthread_mutex_unlock(&descriptorLock); errno = EBUSY; return -1;
    }
    pthread_mutex_unlock(&descriptorLock);
    /* Contract: no concurrent users after this gate. fclose unlinks cookies.
     * The gate alone is not proof of VM/thread quiescence. */
    int result = rpgmr_session_stdio_fflush(NULL), saved = errno;
    while (streams) {
        int closed = streams->logical < 0 ? rpgmr_session_stdio_fclose(streams->file)
                                         : native_fclose(streams->file);
        if (closed != 0) { result = -1; saved = errno; }
    }
    for (int i = 0; i < 3; ++i) {
        if (slots[i]) rpgmr_session_stdio_close(i);
        standardStreams[i] = NULL;
    }
    initialized = 0;
    dlclose(libcHandle); libcHandle = NULL;
    if (result) errno = saved;
    return result;
}

int rpgmr_session_stdio_fcntl(int fd, int command, ...) {
    if (!native_fcntl) { errno = ENXIO; return -1; }
    Descriptor *d = logicalFD(fd) ? borrow(fd) : NULL;
    if (logicalFD(fd) && !d) return -1;
    int actual = d ? d->fd : fd;
    va_list args;
    va_start(args, command);
    int result;
    switch (command) {
        case F_GETFD: case F_GETFL: case F_GETOWN: case F_FULLFSYNC:
        case F_BARRIERFSYNC: case F_GETNOSIGPIPE: case F_GETPROTECTIONCLASS:
            result = native_fcntl(actual, command); break;
        case F_DUPFD: case F_DUPFD_CLOEXEC: case F_SETFD: case F_SETFL:
        case F_SETOWN: case F_NOCACHE: case F_RDAHEAD: case F_SETNOSIGPIPE:
        case F_SETPROTECTIONCLASS: {
            int value = va_arg(args, int);
            if ((command == F_DUPFD || command == F_DUPFD_CLOEXEC) && value >= 0 && value < 3) value = 3;
            result = native_fcntl(actual, command, value); break;
        }
        case F_GETLK: case F_SETLK: case F_SETLKW: case F_GETPATH:
        case F_PREALLOCATE: case F_RDADVISE: case F_LOG2PHYS: case F_LOG2PHYS_EXT:
            result = native_fcntl(actual, command, va_arg(args, void *)); break;
        default: errno = ENOTSUP; result = -1; break;
    }
    va_end(args);
    release(d);
    return result;
}

/* Darwin's unlimited-select ABI stores an array of 32-bit words, including
 * when the caller allocated more than sizeof(fd_set). Avoid the fixed-array
 * SDK inlines for those buffers and avoid aliasing/alignment assumptions. */
_Static_assert(sizeof(((fd_set *)0)->fds_bits[0]) == sizeof(uint32_t), "Darwin fd_set ABI");
static size_t selectBytes(int n) { return (((size_t)n + 31) / 32) * sizeof(uint32_t); }
static int selectBit(const void *set, int fd) {
    uint32_t word;
    memcpy(&word, (const char *)set + ((size_t)fd / 32) * sizeof(word), sizeof(word));
    return (word & (UINT32_C(1) << (fd % 32))) != 0;
}
static void selectAssign(void *set, int fd, int ready) {
    uint32_t word, bit = UINT32_C(1) << (fd % 32);
    char *location = (char *)set + ((size_t)fd / 32) * sizeof(word);
    memcpy(&word, location, sizeof(word));
    word = ready ? word | bit : word & ~bit;
    memcpy(location, &word, sizeof(word));
}

static int selectMapped(int n, fd_set *readers, fd_set *writers, fd_set *errors,
                        struct timeval *timeout, const struct timespec *preciseTimeout,
                        const sigset_t *mask, int precise, int extended) {
    if (!initialized) { errno = ENXIO; return -1; }
    if (n < 0 || (!extended && n > FD_SETSIZE)) { errno = EINVAL; return -1; }
    fd_set *original[3] = {readers, writers, errors};
    fd_set stack[3];
    void *copy[3] = {&stack[0], &stack[1], &stack[2]};
    void *allocated = NULL;
    Descriptor *refs[3] = {NULL, NULL, NULL};
    int actualN = n, result = -1;
    for (int fd = 0; fd < 3 && fd < n; ++fd) {
        int used = 0;
        for (int set = 0; set < 3; ++set) if (original[set] && selectBit(original[set], fd)) used = 1;
        if (!used) continue;
        refs[fd] = borrow(fd);
        if (!refs[fd]) goto end;
        int actual = refs[fd]->fd;
        if (actual >= actualN) actualN = actual + 1;
    }
    size_t bytes = actualN > FD_SETSIZE ? selectBytes(actualN) : sizeof(fd_set);
    if (actualN > FD_SETSIZE) {
        allocated = calloc(3, bytes);
        if (!allocated) { errno = ENOMEM; goto end; }
        for (int set = 0; set < 3; ++set) copy[set] = (char *)allocated + set * bytes;
    } else memset(stack, 0, sizeof(stack));
    for (int set = 0; set < 3; ++set) if (original[set]) {
        memcpy(copy[set], original[set], selectBytes(n));
        /* Ignore unused bits in the last input word before extending n. */
        for (size_t fd = (size_t)n; fd < (selectBytes(n) * 8); ++fd) selectAssign(copy[set], (int)fd, 0);
        for (int fd = 0; fd < 3 && fd < n; ++fd) {
            int requested = selectBit(original[set], fd);
            selectAssign(copy[set], fd, 0);
            if (requested) selectAssign(copy[set], refs[fd]->fd, 1);
        }
    }
    if (precise) {
        /* Delegate the atomic wait/mask operation to Darwin. Never emulate
         * pselect with a process-wide sigprocmask or a racy separate wait. */
        result = (extended || actualN > FD_SETSIZE ? native_pselect_extended : native_pselect)
            (actualN, readers ? copy[0] : NULL, writers ? copy[1] : NULL,
             errors ? copy[2] : NULL, preciseTimeout, mask);
    } else {
        result = (extended || actualN > FD_SETSIZE ? native_select_extended : native_select)
            (actualN, readers ? copy[0] : NULL, writers ? copy[1] : NULL,
             errors ? copy[2] : NULL, timeout);
    }
    if (result >= 0) {
        result = 0;
        for (int set = 0; set < 3; ++set) if (original[set]) {
            for (int fd = 0; fd < n; ++fd) {
                int actual = logicalFD(fd) && refs[fd] ? refs[fd]->fd : fd;
                int ready = selectBit(original[set], fd) && selectBit(copy[set], actual);
                selectAssign(original[set], fd, ready);
                if (ready) ++result; /* Count logical aliases, not native bits. */
            }
            size_t outputBytes = extended ? selectBytes(n) : sizeof(fd_set);
            for (size_t fd = (size_t)n; fd < outputBytes * 8; ++fd) selectAssign(original[set], (int)fd, 0);
        }
    }
end:;
    /* Errors leave caller sets unchanged. Keep errno across release/free. */
    int saved = errno;
    for (int fd = 0; fd < 3; ++fd) release(refs[fd]);
    free(allocated);
    errno = saved;
    return result;
}

int rpgmr_session_stdio_select(int n, fd_set *r, fd_set *w, fd_set *e, struct timeval *timeout) {
    return selectMapped(n, r, w, e, timeout, NULL, NULL, 0, 0);
}
int rpgmr_session_stdio_pselect(int n, fd_set *r, fd_set *w, fd_set *e,
                                const struct timespec *timeout, const sigset_t *mask) {
    return selectMapped(n, r, w, e, NULL, timeout, mask, 1, 0);
}

int rpgmr_session_stdio_poll(struct pollfd *fds, nfds_t count, int timeout) {
    if (!native_poll) { errno = ENXIO; return -1; }
    if (count && !fds) { errno = EFAULT; return -1; }
    size_t bytes;
    if (__builtin_mul_overflow((size_t)count, sizeof(*fds), &bytes)) { errno = EINVAL; return -1; }
    struct pollfd *copy = count ? malloc(bytes) : NULL;
    if (count && !copy) { errno = ENOMEM; return -1; }
    Descriptor *refs[3] = {NULL, NULL, NULL};
    int unavailable[3] = {0, 0, 0};
    int invalid = 0;
    for (nfds_t i = 0; i < count; ++i) {
        copy[i] = fds[i];
        int fd = fds[i].fd;
        if (!logicalFD(fd)) continue;
        if (!refs[fd] && !unavailable[fd]) {
            refs[fd] = borrow(fd);
            unavailable[fd] = refs[fd] == NULL;
        }
        if (unavailable[fd]) { copy[i].fd = -1; invalid = 1; }
        else copy[i].fd = refs[fd]->fd;
    }
    int result = native_poll(copy, count, invalid ? 0 : timeout);
    if (result >= 0) {
        result = 0;
        for (nfds_t i = 0; i < count; ++i) {
            fds[i].revents = logicalFD(fds[i].fd) && unavailable[fds[i].fd] ? POLLNVAL : copy[i].revents;
            if (fds[i].revents) ++result;
        }
    }
    for (int fd = 0; fd < 3; ++fd) release(refs[fd]);
    free(copy);
    return result;
}
