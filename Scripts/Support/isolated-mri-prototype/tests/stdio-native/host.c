/* Real module, same translation unit only to observe borrow admission under
 * its existing mutex. No hooks, wrappers, fake syscalls or module edits. */
#include "../../session-stdio.c"
#include <dirent.h>
#include <sched.h>
#include <limits.h>

static int reporter;
static const char *root;
static struct stat hostInfo[3];
static off_t hostOffset[3];
static int hostFlags[3], hostFDFlags[3];
static char hostBytes[3][128];
static ssize_t hostSizes[3];
#define CHECK(x) do { if (!(x)) { int e = errno; dprintf(reporter, "FAIL line=%d expression=%s errno=%d\n", __LINE__, #x, e); exit(1); } } while (0)

static void pathFor(char *path, const char *name) {
    CHECK(snprintf(path, PATH_MAX, "%s/%s", root, name) < PATH_MAX);
}
static int file(const char *name, const char *bytes, int flags) {
    char path[PATH_MAX]; pathFor(path, name);
    int seed = open(path, O_CREAT | O_TRUNC | O_RDWR | O_CLOEXEC, 0600);
    CHECK(seed >= 3);
    if (bytes) CHECK(write(seed, bytes, strlen(bytes)) == (ssize_t)strlen(bytes));
    CHECK(close(seed) == 0);
    int fd = open(path, flags | O_CLOEXEC);
    CHECK(fd >= 3);
    return fd;
}
static int fdCount(void) {
    int count = 0;
    for (int fd = 0; fd < 4096; ++fd) if (fcntl(fd, F_GETFD) >= 0) ++count;
    return count;
}
static void captureHost(void) {
    for (int fd = 0; fd < 3; ++fd) {
        CHECK(fstat(fd, &hostInfo[fd]) == 0);
        CHECK((hostOffset[fd] = lseek(fd, 0, SEEK_CUR)) >= 0);
        CHECK((hostFlags[fd] = fcntl(fd, F_GETFL)) >= 0);
        CHECK((hostFDFlags[fd] = fcntl(fd, F_GETFD)) >= 0);
        CHECK((hostSizes[fd] = pread(fd, hostBytes[fd], sizeof(hostBytes[fd]), 0)) >= 0);
    }
}
static void hostUnchanged(void) {
    for (int fd = 0; fd < 3; ++fd) {
        struct stat info; char bytes[128];
        CHECK(fstat(fd, &info) == 0);
        CHECK(info.st_dev == hostInfo[fd].st_dev && info.st_ino == hostInfo[fd].st_ino);
        CHECK(lseek(fd, 0, SEEK_CUR) == hostOffset[fd]);
        CHECK(fcntl(fd, F_GETFL) == hostFlags[fd]);
        CHECK(fcntl(fd, F_GETFD) == hostFDFlags[fd]);
        ssize_t size = pread(fd, bytes, sizeof(bytes), 0);
        CHECK(size == hostSizes[fd] && !memcmp(bytes, hostBytes[fd], (size_t)size));
    }
}
static void seedHost(void) {
    reporter = fcntl(STDOUT_FILENO, F_DUPFD_CLOEXEC, 3);
    if (reporter < 3) exit(125);
    for (int logical = 0; logical < 3; ++logical) {
        char name[32]; snprintf(name, sizeof(name), "host-%d", logical);
        int fd = file(name, "HOST-UNCHANGED-0123456789", O_RDWR);
        CHECK(dup2(fd, logical) == logical); CHECK(close(fd) == 0);
        CHECK(lseek(logical, 4 + logical, SEEK_SET) == 4 + logical);
        if (logical == 0) CHECK(fcntl(logical, F_SETFL, O_NONBLOCK) == 0);
        if (logical == 1) CHECK(fcntl(logical, F_SETFL, O_APPEND) == 0);
    }
    captureHost();
}
static void sessionFiles(int fds[3]) {
    fds[0] = file("session-input", "SESSION-INPUT", O_RDWR);
    fds[1] = file("session-output", "", O_RDWR);
    fds[2] = file("session-error", "", O_RDWR);
}
static void bytesAt(int fd, const char *expected) {
    char bytes[128]; ssize_t size = pread(fd, bytes, sizeof(bytes), 0);
    CHECK(size == (ssize_t)strlen(expected)); CHECK(!memcmp(bytes, expected, (size_t)size));
}

static void streamsCase(void) {
    int fds[3]; sessionFiles(fds); CHECK(rpgmr_session_stdio_initialize(fds) == 0);
    for (int i = 0; i < 3; ++i) {
        FILE *s = rpgmr_session_stdio_stream(i); CHECK(s != NULL);
        CHECK(rpgmr_session_stdio_fileno(s) == i);
        CHECK(fileno(s) == -1); /* libc must never see host logical fd. */
    }
    CHECK(fgetc(rpgmr_session_stdio_stream(0)) == 'S');
    CHECK(fputs("OUTPUT", rpgmr_session_stdio_stream(1)) >= 0);
    CHECK(fputs("ERROR", rpgmr_session_stdio_stream(2)) >= 0);
    CHECK(rpgmr_session_stdio_fflush(NULL) == 0);
    bytesAt(fds[1], "OUTPUT"); bytesAt(fds[2], "ERROR"); hostUnchanged();
    CHECK(rpgmr_session_stdio_destroy() == 0); hostUnchanged();
}
static void aliasCase(void) {
    int fds[3]; sessionFiles(fds); CHECK(rpgmr_session_stdio_initialize(fds) == 0);
    FILE *standard = rpgmr_session_stdio_stream(1);
    FILE *alias = rpgmr_session_stdio_fdopen(1, "w"); CHECK(alias != NULL);
    CHECK(rpgmr_session_stdio_fileno(alias) == 1); CHECK(fileno(alias) == -1);
    CHECK(fputs("ALIAS", alias) >= 0); CHECK(rpgmr_session_stdio_fflush(alias) == 0);
    bytesAt(fds[1], "ALIAS"); CHECK(rpgmr_session_stdio_fclose(alias) == 0);
    errno = 0; CHECK(rpgmr_session_stdio_write(1, "X", 1) == -1 && errno == EBADF);
    CHECK(rpgmr_session_stdio_stream(1) == standard); hostUnchanged();
    CHECK(rpgmr_session_stdio_destroy() == 0);
}
static void closeCase(void) {
    int fds[3]; sessionFiles(fds); CHECK(rpgmr_session_stdio_initialize(fds) == 0);
    CHECK(rpgmr_session_stdio_close(0) == 0);
    char byte; errno = 0; CHECK(rpgmr_session_stdio_read(0, &byte, 1) == -1 && errno == EBADF);
    errno = 0; CHECK(rpgmr_session_stdio_close(0) == -1 && errno == EBADF);
    FILE *s = rpgmr_session_stdio_stream(1); CHECK(rpgmr_session_stdio_fclose(s) == 0);
    CHECK(rpgmr_session_stdio_stream(1) == s);
    errno = 0; CHECK(rpgmr_session_stdio_write(1, "X", 1) == -1 && errno == EBADF);
    hostUnchanged(); CHECK(rpgmr_session_stdio_destroy() == 0);
}
static void reopenCase(void) {
    int fds[3]; sessionFiles(fds); CHECK(rpgmr_session_stdio_initialize(fds) == 0);
    int fresh = file("reopened-output", "", O_RDWR); char path[PATH_MAX]; pathFor(path, "reopened-output");
    FILE *s = rpgmr_session_stdio_stream(1);
    CHECK(rpgmr_session_stdio_freopen(path, "w+", s) == s);
    CHECK(rpgmr_session_stdio_fileno(s) == 1); CHECK(fputs("REOPEN", s) >= 0);
    CHECK(rpgmr_session_stdio_fflush(s) == 0); bytesAt(fresh, "REOPEN");
    CHECK(rpgmr_session_stdio_dup2(1, 2) == 2); CHECK(rpgmr_session_stdio_dup2(1, 1) == 1);
    CHECK(rpgmr_session_stdio_write(2, "+ERR", 4) == 4); bytesAt(fresh, "REOPEN+ERR");
    CHECK(rpgmr_session_stdio_lseek(1, 0, SEEK_CUR) == 10);
    CHECK(close(fresh) == 0); hostUnchanged(); CHECK(rpgmr_session_stdio_destroy() == 0);
}
static void flushAllCase(void) {
    int fds[3]; sessionFiles(fds); CHECK(rpgmr_session_stdio_initialize(fds) == 0);
    char managedBuffer[1024], hostBuffer[1024];
    FILE *alias = rpgmr_session_stdio_fdopen(1, "w"); CHECK(alias != NULL);
    CHECK(setvbuf(alias, managedBuffer, _IOFBF, sizeof(managedBuffer)) == 0);
    int hostDup = fcntl(1, F_DUPFD_CLOEXEC, 3); CHECK(hostDup >= 3);
    FILE *hostAlias = fdopen(hostDup, "w"); CHECK(hostAlias != NULL);
    CHECK(setvbuf(hostAlias, hostBuffer, _IOFBF, sizeof(hostBuffer)) == 0);
    CHECK(fwrite("PENDING-HOST", 1, 12, hostAlias) == 12);
    CHECK(fwrite("BUFFERED", 1, 8, alias) == 8);
    bytesAt(fds[1], ""); hostUnchanged();
    CHECK(rpgmr_session_stdio_fflush(NULL) == 0);
    bytesAt(fds[1], "BUFFERED"); hostUnchanged();
    /* Discard fixture-owned pending host bytes before native fclose. */
    fpurge(hostAlias); CHECK(fclose(hostAlias) == 0);
    CHECK(rpgmr_session_stdio_fclose(alias) == 0); hostUnchanged();
    CHECK(rpgmr_session_stdio_destroy() == 0);
}
static void dupCase(void) {
    int fds[3]; sessionFiles(fds); CHECK(rpgmr_session_stdio_initialize(fds) == 0);
    int savedHost = fcntl(0, F_DUPFD_CLOEXEC, 3); CHECK(savedHost >= 3);
    CHECK(close(0) == 0); /* fixture-only hole, restored by fixture below */
    int duplicate = rpgmr_session_stdio_dup(1); CHECK(duplicate >= 3);
    errno = 0; CHECK(fcntl(0, F_GETFD) == -1 && errno == EBADF);
    CHECK(write(duplicate, "DUP", 3) == 3); CHECK(close(duplicate) == 0);
    duplicate = rpgmr_session_stdio_fcntl(1, F_DUPFD, 0); CHECK(duplicate >= 3);
    CHECK(close(duplicate) == 0); CHECK(dup2(savedHost, 0) == 0); CHECK(close(savedHost) == 0);
    CHECK(fcntl(0, F_SETFD, hostFDFlags[0]) == 0); bytesAt(fds[1], "DUP");
    hostUnchanged(); CHECK(rpgmr_session_stdio_destroy() == 0);
}
static void flagsCase(void) {
    int fds[3]; sessionFiles(fds); CHECK(rpgmr_session_stdio_initialize(fds) == 0);
    int flags = rpgmr_session_stdio_fcntl(1, F_GETFL); CHECK(flags >= 0);
    CHECK(rpgmr_session_stdio_fcntl(1, F_SETFL, flags | O_NONBLOCK | O_APPEND) == 0);
    CHECK((rpgmr_session_stdio_fcntl(1, F_GETFL) & (O_NONBLOCK | O_APPEND)) == (O_NONBLOCK | O_APPEND));
    CHECK(rpgmr_session_stdio_fcntl(1, F_SETFD, 0) == 0);
    CHECK(rpgmr_session_stdio_fcntl(1, F_GETFD) == 0);
    CHECK(rpgmr_session_stdio_lseek(0, 2, SEEK_SET) == 2);
    CHECK(rpgmr_session_stdio_lseek(0, 0, SEEK_CUR) == 2);
    hostUnchanged(); CHECK(rpgmr_session_stdio_destroy() == 0);
}
static void selectPollCase(void) {
    int fds[3], pipefds[2]; sessionFiles(fds); CHECK(pipe(pipefds) == 0);
    CHECK(close(fds[0]) == 0); fds[0] = pipefds[0];
    CHECK(rpgmr_session_stdio_initialize(fds) == 0);
    fd_set reads, writes; FD_ZERO(&reads); FD_ZERO(&writes); FD_SET(0, &reads); FD_SET(1, &writes);
    struct timeval timeout = {0, 0};
    /* Host stdin is a ready regular file, private stdin an empty pipe. */
    CHECK(rpgmr_session_stdio_select(3, &reads, &writes, NULL, &timeout) == 1);
    CHECK(!FD_ISSET(0, &reads) && FD_ISSET(1, &writes));
    struct pollfd empty[] = {{0, POLLIN, 0}, {1, POLLOUT, 0}};
    CHECK(rpgmr_session_stdio_poll(empty, 2, 0) == 1);
    CHECK(!empty[0].revents && (empty[1].revents & POLLOUT));
    CHECK(write(pipefds[1], "P", 1) == 1);
    FD_ZERO(&reads); FD_ZERO(&writes); FD_SET(0, &reads); FD_SET(1, &writes);
    timeout.tv_sec = timeout.tv_usec = 0;
    CHECK(rpgmr_session_stdio_select(3, &reads, &writes, NULL, &timeout) == 2);
    CHECK(FD_ISSET(0, &reads) && !FD_ISSET(1, &reads) && FD_ISSET(1, &writes));
    struct pollfd basic[] = {{0, POLLIN, 0}, {1, POLLOUT, 0}, {-1, POLLIN, 0}};
    CHECK(rpgmr_session_stdio_poll(basic, 3, 0) == 2);
    CHECK((basic[0].revents & POLLIN) && (basic[1].revents & POLLOUT) && !basic[2].revents);
    /* Darwin may report duplicate physical fd readiness in only the last
     * occurrence. Compare against libc instead of inventing a readiness rule. */
    struct pollfd pollfds[] = {{0, POLLIN, 0}, {1, POLLOUT, 0}, {-1, POLLIN, 0}, {0, POLLIN, 0}};
    int pollResult = rpgmr_session_stdio_poll(pollfds, 4, 0);
    struct pollfd control[] = {{fds[0], POLLIN, 0}, {fds[1], POLLOUT, 0}, {-1, POLLIN, 0}, {fds[0], POLLIN, 0}};
    int controlResult = poll(control, 4, 0);
    dprintf(reporter, "POLL_DETAIL module=%d events=%d,%d,%d,%d native=%d events=%d,%d,%d,%d\n", pollResult,
        pollfds[0].revents, pollfds[1].revents, pollfds[2].revents, pollfds[3].revents,
        controlResult, control[0].revents, control[1].revents, control[2].revents, control[3].revents);
    CHECK(pollResult == controlResult && pollResult > 0);
    for (int i = 0; i < 4; ++i) CHECK(pollfds[i].revents == control[i].revents);
    char byte; CHECK(rpgmr_session_stdio_read(0, &byte, 1) == 1 && byte == 'P');
    CHECK(rpgmr_session_stdio_close(0) == 0);
    struct pollfd missing = {0, POLLIN, 0}; CHECK(rpgmr_session_stdio_poll(&missing, 1, 1000) == 1);
    CHECK(missing.revents == POLLNVAL);
    FD_ZERO(&reads); FD_SET(0, &reads); timeout.tv_sec = timeout.tv_usec = 0;
    errno = 0; CHECK(rpgmr_session_stdio_select(1, &reads, NULL, NULL, &timeout) == -1 && errno == EBADF);
    CHECK(close(pipefds[1]) == 0); hostUnchanged(); CHECK(rpgmr_session_stdio_destroy() == 0);
}
static void cyclesCase(void) {
    for (int cycle = 0; cycle < 100; ++cycle) {
        int before = fdCount(), fds[3]; sessionFiles(fds);
        CHECK(rpgmr_session_stdio_initialize(fds) == 0);
        CHECK(rpgmr_session_stdio_write(1, "X", 1) == 1);
        CHECK(rpgmr_session_stdio_destroy() == 0); CHECK(fdCount() == before); hostUnchanged();
    }
    errno = 0; CHECK(rpgmr_session_stdio_destroy() == -1 && errno == ENXIO);
}
static void initFailureCase(void) {
    int fds[3]; sessionFiles(fds); int validOutput = fds[1];
    int readOnly = file("read-only-output", "", O_RDONLY); fds[1] = readOnly;
    int before = fdCount(); errno = 0;
    CHECK(rpgmr_session_stdio_initialize(fds) == -1 && errno == EBADF);
    CHECK(fdCount() == before);
    for (int i = 0; i < 3; ++i) CHECK(fcntl(fds[i], F_GETFD) >= 0);
    CHECK(close(readOnly) == 0); fds[1] = validOutput;
    int duplicate[] = {fds[0], fds[0], fds[2]}; errno = 0;
    CHECK(rpgmr_session_stdio_initialize(duplicate) == -1 && errno == EINVAL);
    for (int i = 0; i < 3; ++i) CHECK(fcntl(fds[i], F_GETFD) >= 0);
    CHECK(rpgmr_session_stdio_initialize(fds) == 0);
    int other[3]; sessionFiles(other); errno = 0;
    CHECK(rpgmr_session_stdio_initialize(other) == -1 && errno == EALREADY);
    for (int i = 0; i < 3; ++i) { CHECK(fcntl(other[i], F_GETFD) >= 0); CHECK(close(other[i]) == 0); }
    hostUnchanged(); CHECK(rpgmr_session_stdio_destroy() == 0);
}

typedef struct { char byte; ssize_t result; int error; } Reader;
static void *blockedReader(void *context) {
    Reader *reader = context;
    reader->result = rpgmr_session_stdio_read(0, &reader->byte, 1); reader->error = errno;
    return NULL;
}
static void awaitBorrow(void) {
    for (;;) {
        pthread_mutex_lock(&descriptorLock);
        unsigned count = activeBorrows;
        pthread_mutex_unlock(&descriptorLock);
        if (count == 1) return;
        CHECK(count == 0); sched_yield();
    }
}
static void concurrentCase(int explicitlyClose) {
    int pipefds[2]; CHECK(pipe(pipefds) == 0); CHECK(pipefds[0] >= 3 && pipefds[1] >= 3);
    int fds[3]; sessionFiles(fds); CHECK(close(fds[0]) == 0); fds[0] = pipefds[0];
    CHECK(rpgmr_session_stdio_initialize(fds) == 0);
    Reader reader = {0, -9, 0}; pthread_t worker; CHECK(pthread_create(&worker, NULL, blockedReader, &reader) == 0);
    awaitBorrow(); /* real borrow admitted; empty pipe keeps it outstanding */
    if (explicitlyClose) CHECK(rpgmr_session_stdio_close(0) == 0);
    int fresh = file("fresh-input", "NEW", O_RDONLY); char path[PATH_MAX]; pathFor(path, "fresh-input");
    CHECK(rpgmr_session_stdio_freopen(path, "r", rpgmr_session_stdio_stream(0)) != NULL);
    CHECK(fcntl(pipefds[0], F_GETFD) >= 0); /* retired OS fd is still pinned */
    errno = 0; CHECK(rpgmr_session_stdio_destroy() == -1 && errno == EBUSY);
    CHECK(write(pipefds[1], "O", 1) == 1); CHECK(pthread_join(worker, NULL) == 0);
    CHECK(reader.result == 1 && reader.byte == 'O');
    errno = 0; CHECK(fcntl(pipefds[0], F_GETFD) == -1 && errno == EBADF);
    char byte; CHECK(rpgmr_session_stdio_read(0, &byte, 1) == 1 && byte == 'N');
    CHECK(close(pipefds[1]) == 0); CHECK(close(fresh) == 0);
    hostUnchanged(); CHECK(rpgmr_session_stdio_destroy() == 0);
}

int main(int argc, char **argv) {
    if (argc != 3) return 2;
    root = argv[2]; seedHost(); int before = fdCount();
    const char *test = argv[1];
    if (!strcmp(test, "streams")) streamsCase();
    else if (!strcmp(test, "aliases")) aliasCase();
    else if (!strcmp(test, "close")) closeCase();
    else if (!strcmp(test, "reopen-dup2")) reopenCase();
    else if (!strcmp(test, "flush-all")) flushAllCase();
    else if (!strcmp(test, "dup-floor")) dupCase();
    else if (!strcmp(test, "flags-offset")) flagsCase();
    else if (!strcmp(test, "select-poll")) selectPollCase();
    else if (!strcmp(test, "cycles")) cyclesCase();
    else if (!strcmp(test, "init-failure")) initFailureCase();
    else if (!strcmp(test, "concurrent-close-reopen")) concurrentCase(1);
    else if (!strcmp(test, "concurrent-reopen")) concurrentCase(0);
    else { dprintf(reporter, "UNKNOWN %s\n", test); return 2; }
    hostUnchanged(); int after = fdCount(); CHECK(after == before);
    dprintf(reporter, "STDIO_CASE %s PASS fdsBefore=%d fdsAfter=%d hostUnchanged=1\n", test, before, after);
    close(reporter); return 0;
}
