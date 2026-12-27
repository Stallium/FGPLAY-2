/* Build as one object, with -fvisibility=hidden, in ONE disposable image.
 * This is local symbol binding, not DYLD_INTERPOSE or a process-wide hook.
 * The pure namespace module is included to share its borrowing discipline;
 * it must NOT also be linked as a separate object in this configuration.
 * Selected only by explicit private-stdio prototype profiles. */
#include <stdio.h>
#include <stdarg.h>
#include <sys/stat.h>
#include <sys/ioctl.h>
#include <sys/uio.h>
#include <sys/socket.h>
#include <termios.h>
#include <unistd.h>
#include <fcntl.h>
#include <errno.h>

#define PRIVATE __attribute__((visibility("hidden")))
#define PUBLIC __attribute__((visibility("default")))

PRIVATE FILE *__stdinp;
PRIVATE FILE *__stdoutp;
PRIVATE FILE *__stderrp;

#define rpgmr_session_stdio_initialize initializeNamespace
#define rpgmr_session_stdio_destroy destroyNamespace
#define rpgmr_session_stdio_stream namespaceStream
#define rpgmr_session_stdio_read read
#define rpgmr_session_stdio_write write
#define rpgmr_session_stdio_close close
#define rpgmr_session_stdio_dup dup
#define rpgmr_session_stdio_dup2 dup2
#define rpgmr_session_stdio_fcntl fcntl
#define rpgmr_session_stdio_lseek lseek
#define rpgmr_session_stdio_select select
#define rpgmr_session_stdio_pselect pselect
#define rpgmr_session_stdio_poll poll
#define rpgmr_session_stdio_fileno fileno
#define rpgmr_session_stdio_fopen fopen
#define rpgmr_session_stdio_fdopen fdopen
#define rpgmr_session_stdio_freopen freopen
#define rpgmr_session_stdio_fclose fclose
#define rpgmr_session_stdio_fflush fflush
#pragma GCC visibility push(hidden)
#include "session-stdio.c"
#pragma GCC visibility pop
#undef rpgmr_session_stdio_initialize
#undef rpgmr_session_stdio_destroy
#undef rpgmr_session_stdio_stream

static void *adapterLibc;
#define EXTRA(result, name, parameters) static result (*system_##name) parameters
EXTRA(int, fstat, (int, struct stat *));
EXTRA(int, fsync, (int));
EXTRA(int, ftruncate, (int, off_t));
EXTRA(int, isatty, (int));
EXTRA(int, ioctl, (int, unsigned long, ...));
EXTRA(ssize_t, readv, (int, const struct iovec *, int));
EXTRA(ssize_t, writev, (int, const struct iovec *, int));
EXTRA(ssize_t, pread, (int, void *, size_t, off_t));
EXTRA(ssize_t, pwrite, (int, const void *, size_t, off_t));
EXTRA(int, tcgetattr, (int, struct termios *));
EXTRA(int, tcsetattr, (int, int, const struct termios *));
EXTRA(int, open, (const char *, int, ...));
EXTRA(int, openat, (int, const char *, int, ...));
EXTRA(int, pipe, (int [2]));
EXTRA(int, socket, (int, int, int));
EXTRA(int, accept, (int, struct sockaddr *, socklen_t *));
#undef EXTRA

PUBLIC int rpgmr_session_stdio_initialize(const int descriptors[3]) {
    if (adapterLibc) { errno = EALREADY; return -1; }
    adapterLibc = dlopen("/usr/lib/libSystem.B.dylib", RTLD_NOW | RTLD_LOCAL);
    if (!adapterLibc) { errno = ENOSYS; return -1; }
#define LOAD_EXTRA(name) do { *(void **)(&system_##name) = dlsym(adapterLibc, #name); \
    if (!system_##name) { dlclose(adapterLibc); adapterLibc = NULL; errno = ENOSYS; return -1; } } while (0)
    LOAD_EXTRA(fstat); LOAD_EXTRA(fsync); LOAD_EXTRA(ftruncate); LOAD_EXTRA(isatty);
    LOAD_EXTRA(ioctl); LOAD_EXTRA(readv); LOAD_EXTRA(writev); LOAD_EXTRA(pread); LOAD_EXTRA(pwrite);
    LOAD_EXTRA(tcgetattr); LOAD_EXTRA(tcsetattr);
    LOAD_EXTRA(open); LOAD_EXTRA(openat); LOAD_EXTRA(pipe); LOAD_EXTRA(socket); LOAD_EXTRA(accept);
#undef LOAD_EXTRA
    if (initializeNamespace(descriptors)) {
        int saved = errno; dlclose(adapterLibc); adapterLibc = NULL; errno = saved; return -1;
    }
    __stdinp = namespaceStream(0);
    __stdoutp = namespaceStream(1);
    __stderrp = namespaceStream(2);
    return 0;
}

PUBLIC int rpgmr_session_stdio_destroy(void) {
    int result = destroyNamespace(), saved = errno;
    if (initialized) return result; /* EBUSY: no teardown or pointer invalidation. */
    __stdinp = __stdoutp = __stderrp = NULL;
    if (adapterLibc) dlclose(adapterLibc);
    adapterLibc = NULL;
    errno = saved;
    return result;
}

PUBLIC FILE *rpgmr_session_stdio_stream(int logical) { return namespaceStream(logical); }

/* Configured MRI sources use these SDK aliases while ordinary extension
 * objects may use the base names. Cover both, without exporting either. */
PRIVATE FILE *rpgmr_stdio_fdopen_extended(int fd, const char *mode) __asm__("_fdopen$DARWIN_EXTSN");
PRIVATE FILE *rpgmr_stdio_fdopen_extended(int fd, const char *mode) {
    return openDescriptorTracked(fd, mode, 1);
}
PRIVATE FILE *rpgmr_stdio_fopen_extended(const char *path, const char *mode) __asm__("_fopen$DARWIN_EXTSN");
PRIVATE FILE *rpgmr_stdio_fopen_extended(const char *path, const char *mode) {
    return openFileTracked(path, mode, 1);
}
PRIVATE int rpgmr_stdio_select_extended(int n, fd_set *r, fd_set *w, fd_set *e,
                                       struct timeval *timeout) __asm__("_select$DARWIN_EXTSN");
PRIVATE int rpgmr_stdio_select_extended(int n, fd_set *r, fd_set *w, fd_set *e, struct timeval *timeout) {
    return selectMapped(n, r, w, e, timeout, NULL, NULL, 0, 1);
}
PRIVATE int rpgmr_stdio_pselect_extended(int n, fd_set *r, fd_set *w, fd_set *e,
        const struct timespec *timeout, const sigset_t *mask) __asm__("_pselect$DARWIN_EXTSN");
PRIVATE int rpgmr_stdio_pselect_extended(int n, fd_set *r, fd_set *w, fd_set *e,
        const struct timespec *timeout, const sigset_t *mask) {
    return selectMapped(n, r, w, e, NULL, timeout, mask, 1, 1);
}

/* Every wrapper preserves errno from the actual operation through release.
 * Nonstandard descriptors pass through unchanged; arbitrary-FD sandboxing is
 * deliberately outside this boundary. */
#define WITH_FD(name, expression) \
    if (!system_##name) { errno = ENXIO; return -1; } \
    Descriptor *reference = logicalFD(fd) ? borrow(fd) : NULL; \
    if (logicalFD(fd) && !reference) return -1; \
    int actual = reference ? reference->fd : fd; \
    __typeof__(expression) result = (expression); \
    release(reference); \
    return result

PRIVATE int fstat(int fd, struct stat *status) { WITH_FD(fstat, system_fstat(actual, status)); }
PRIVATE int fsync(int fd) { WITH_FD(fsync, system_fsync(actual)); }
PRIVATE int ftruncate(int fd, off_t size) { WITH_FD(ftruncate, system_ftruncate(actual, size)); }
PRIVATE int isatty(int fd) { WITH_FD(isatty, system_isatty(actual)); }
PRIVATE ssize_t readv(int fd, const struct iovec *vectors, int count) {
    WITH_FD(readv, system_readv(actual, vectors, count));
}
PRIVATE ssize_t writev(int fd, const struct iovec *vectors, int count) {
    WITH_FD(writev, system_writev(actual, vectors, count));
}
PRIVATE ssize_t pread(int fd, void *bytes, size_t count, off_t offset) {
    WITH_FD(pread, system_pread(actual, bytes, count, offset));
}
PRIVATE ssize_t pwrite(int fd, const void *bytes, size_t count, off_t offset) {
    WITH_FD(pwrite, system_pwrite(actual, bytes, count, offset));
}
PRIVATE int tcgetattr(int fd, struct termios *attributes) {
    WITH_FD(tcgetattr, system_tcgetattr(actual, attributes));
}
PRIVATE int tcsetattr(int fd, int action, const struct termios *attributes) {
    WITH_FD(tcsetattr, system_tcsetattr(actual, action, attributes));
}
PRIVATE int ioctl(int fd, unsigned long request, ...) {
    /* These documented fd controls have no third argument. Reading va_arg
     * for a two-argument call is undefined even if the kernel would ignore the
     * resulting bits. Do not infer this for every IOC_VOID command: TIOCSIG,
     * for example, carries a value despite having a zero encoded data size. */
    if (request == FIOCLEX || request == FIONCLEX) {
        WITH_FD(ioctl, system_ioctl(actual, request));
    }
    /* Darwin ioctl's variadic parameter is a pointer-sized ioctl argument.
     * Core/bindings callers must be audited before selecting this adapter. */
    va_list arguments;
    va_start(arguments, request);
    void *argument = va_arg(arguments, void *);
    va_end(arguments);
    WITH_FD(ioctl, system_ioctl(actual, request, argument));
}
#undef WITH_FD

/* Covered descriptor creators never return logical0..2. They still use the
 * process descriptor table, so this is not a sandbox or an ownership registry
 * for arbitrary FDs. Kernel allocation itself is not atomic with promotion. */
PRIVATE int open(const char *path, int flags, ...) {
    if (!initialized || !system_open) { errno = ENXIO; return -1; }
    int result;
    if (flags & O_CREAT) {
        va_list arguments;
        va_start(arguments, flags);
        int mode = va_arg(arguments, int);
        va_end(arguments);
        result = system_open(path, flags, mode);
    } else result = system_open(path, flags);
    return promoteCreatedDescriptor(result);
}

PRIVATE int openat(int directory, const char *path, int flags, ...) {
    if (!initialized || !system_openat) { errno = ENXIO; return -1; }
    Descriptor *descriptor = logicalFD(directory) ? borrow(directory) : NULL;
    if (logicalFD(directory) && !descriptor) return -1;
    int actual = descriptor ? descriptor->fd : directory;
    int result;
    if (flags & O_CREAT) {
        va_list arguments;
        va_start(arguments, flags);
        int mode = va_arg(arguments, int);
        va_end(arguments);
        result = system_openat(actual, path, flags, mode);
    } else result = system_openat(actual, path, flags);
    release(descriptor);
    return promoteCreatedDescriptor(result);
}

PRIVATE int pipe(int descriptors[2]) {
    if (!initialized || !system_pipe) { errno = ENXIO; return -1; }
    if (!descriptors) { errno = EFAULT; return -1; }
    int pending[2];
    if (system_pipe(pending)) return -1;
    pending[0] = promoteCreatedDescriptor(pending[0]);
    if (pending[0] < 0) {
        int saved = errno; native_close(pending[1]); errno = saved; return -1;
    }
    pending[1] = promoteCreatedDescriptor(pending[1]);
    if (pending[1] < 0) {
        int saved = errno; native_close(pending[0]); errno = saved; return -1;
    }
    descriptors[0] = pending[0]; descriptors[1] = pending[1];
    return 0;
}

PRIVATE int socket(int domain, int type, int protocol) {
    if (!initialized || !system_socket) { errno = ENXIO; return -1; }
    return promoteCreatedDescriptor(system_socket(domain, type, protocol));
}

PRIVATE int accept(int listener, struct sockaddr *address, socklen_t *length) {
    if (!initialized || !system_accept) { errno = ENXIO; return -1; }
    Descriptor *descriptor = logicalFD(listener) ? borrow(listener) : NULL;
    if (logicalFD(listener) && !descriptor) return -1;
    int result = system_accept(descriptor ? descriptor->fd : listener, address, length);
    release(descriptor);
    return promoteCreatedDescriptor(result);
}

/* Embedded iOS sessions do not own the process image or its child-process
 * lifecycle. Reject before libc can fork, execute a shell or replace the app.
 * No varargs are consumed for an unsupported operation. */
PRIVATE pid_t fork(void) { errno = ENOTSUP; return (pid_t)-1; }
PRIVATE int execl(const char *path, const char *argument, ...) {
    (void)path; (void)argument; errno = ENOTSUP; return -1;
}
PRIVATE int execle(const char *path, const char *argument, ...) {
    (void)path; (void)argument; errno = ENOTSUP; return -1;
}
PRIVATE int execv(const char *path, char *const arguments[]) {
    (void)path; (void)arguments; errno = ENOTSUP; return -1;
}
PRIVATE int execve(const char *path, char *const arguments[], char *const environment[]) {
    (void)path; (void)arguments; (void)environment; errno = ENOTSUP; return -1;
}
PRIVATE FILE *popen(const char *command, const char *mode) {
    (void)command; (void)mode; errno = ENOTSUP; return NULL;
}
PRIVATE FILE *rpgmr_stdio_popen_extended(const char *, const char *) __asm__("_popen$DARWIN_EXTSN");
PRIVATE FILE *rpgmr_stdio_popen_extended(const char *command, const char *mode) {
    (void)command; (void)mode; errno = ENOTSUP; return NULL;
}
PRIVATE int pclose(FILE *stream) { (void)stream; errno = ENOTSUP; return -1; }

/* Raw numeric syscalls cannot be translated by this C stdio boundary. Ruby
 * 1.8 imports syscall; 1.9 imports Darwin's unprototyped 64-bit __syscall.
 * Fail before reading any variadic argument or issuing a kernel operation.
 * This is an explicit embedded-session capability limit, not an FD sandbox. */
PRIVATE int syscall(int number, ...) {
    (void)number;
    errno = ENOTSUP;
    return -1;
}
PRIVATE off_t __syscall(quad_t number, ...) {
    (void)number;
    errno = ENOTSUP;
    return (off_t)-1;
}

/* libc's own printf/puts/perror/scanf choose libc's FILE globals internally;
 * redirect these entrypoints explicitly, including common compiler folds. */
PRIVATE int vprintf(const char *format, va_list args) {
    if (!__stdoutp) { errno = ENXIO; return -1; }
    return vfprintf(__stdoutp, format, args);
}
PRIVATE int printf(const char *format, ...) {
    va_list args; va_start(args, format);
    int result = vprintf(format, args); va_end(args); return result;
}
PRIVATE int puts(const char *string) {
    if (!__stdoutp) { errno = ENXIO; return EOF; }
    flockfile(__stdoutp);
    int result = fputs(string, __stdoutp) < 0 ? EOF : fputc('\n', __stdoutp);
    funlockfile(__stdoutp);
    return result;
}
PRIVATE int putchar(int value) {
    if (!__stdoutp) { errno = ENXIO; return EOF; }
    return fputc(value, __stdoutp);
}
PRIVATE int getchar(void) {
    if (!__stdinp) { errno = ENXIO; return EOF; }
    return fgetc(__stdinp);
}
#undef getchar_unlocked
#undef putchar_unlocked
PRIVATE int getchar_unlocked(void) {
    if (!__stdinp) { errno = ENXIO; return EOF; }
    return getc_unlocked(__stdinp);
}
PRIVATE int putchar_unlocked(int value) {
    if (!__stdoutp) { errno = ENXIO; return EOF; }
    return putc_unlocked(value, __stdoutp);
}
PRIVATE void perror(const char *prefix) {
    int saved = errno;
    if (__stderrp) {
        char message[256];
        if (strerror_r(saved, message, sizeof(message))) snprintf(message, sizeof(message), "Error %d", saved);
        if (prefix && *prefix) fprintf(__stderrp, "%s: %s\n", prefix, message);
        else fprintf(__stderrp, "%s\n", message);
    }
    errno = saved;
}
PRIVATE int vscanf(const char *format, va_list args) {
    if (!__stdinp) { errno = ENXIO; return EOF; }
    return vfscanf(__stdinp, format, args);
}
PRIVATE int scanf(const char *format, ...) {
    va_list args; va_start(args, format);
    int result = vscanf(format, args); va_end(args); return result;
}
