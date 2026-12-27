#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <fcntl.h>
#include <errno.h>
#include <pthread.h>
#include <sys/stat.h>
#include <libproc.h>
#include <sys/proc_info.h>

static int checks;
#define CHECK(x) do { ++checks; if (!(x)) { dprintf(2, "FAIL line=%d errno=%d checks=%d\n", __LINE__, errno, checks); return 1; } } while (0)
static FILE *(*guestOpen)(const char *, const char *, int);
static FILE *(*guestFDOpen)(int, const char *, int);
static FILE *(*guestReopen)(const char *, const char *, FILE *);
static int (*guestClose)(FILE *), (*guestFlush)(FILE *);
static size_t (*guestWrite)(const char *, size_t, FILE *);
static int (*initialize)(const int *), (*destroy)(void);
static FILE *hostFile;
static FILE hostFileSnapshot;
static char hostPath[4096], rootPath[4096];

static int fdCount(void) {
    struct proc_fdinfo entries[2048];
    int size = proc_pidinfo(getpid(), PROC_PIDLISTFDS, 0, entries, sizeof(entries));
    if (size < 0 || size >= (int)sizeof(entries)) return -1;
    return size / (int)sizeof(entries[0]);
}
static void path(char *out, const char *name) {
    snprintf(out, 4096, "%s/%s", rootPath, name);
}
static int bytes(const char *name, const char *expected) {
    char p[4096], data[1024]; path(p, name);
    int fd = open(p, O_RDONLY); if (fd < 0) return 0;
    ssize_t size = read(fd, data, sizeof(data)); int closed = close(fd);
    return closed == 0 && size == (ssize_t)strlen(expected) && !memcmp(data, expected, (size_t)size);
}
static int hostUnchanged(void) {
    struct stat st;
    return fstat(fileno(hostFile), &st) == 0 && st.st_size == 0 &&
        !memcmp(hostFile, &hostFileSnapshot, sizeof(FILE));
}
static int buffered(FILE *file, const char *text) {
    return setvbuf(file, NULL, _IOFBF, 4096) == 0 &&
        guestWrite(text, strlen(text), file) == strlen(text);
}

/* Explicit barrier while the host holds the ordinary FILE lock. Both clients
 * announce an attempt before the host releases that lock. Scheduling of the
 * internal pin itself is deliberately not assumed or instrumented. */
typedef struct Race {
    pthread_mutex_t lock;
    pthread_cond_t changed;
    FILE *file;
    int ready, go, attempting, flushResult, closeResult;
} Race;
typedef struct Worker { Race *race; int close; } Worker;
static void *raceWorker(void *context) {
    Worker *worker = context; Race *r = worker->race;
    pthread_mutex_lock(&r->lock);
    ++r->ready; pthread_cond_broadcast(&r->changed);
    while (!r->go) pthread_cond_wait(&r->changed, &r->lock);
    ++r->attempting; pthread_cond_broadcast(&r->changed);
    pthread_mutex_unlock(&r->lock);
    int result = worker->close ? guestClose(r->file) : guestFlush(NULL);
    pthread_mutex_lock(&r->lock);
    if (worker->close) r->closeResult = result; else r->flushResult = result;
    pthread_mutex_unlock(&r->lock);
    return NULL;
}
static int concurrentFlushClose(int iteration, int baseline) {
    char name[64], p[4096]; snprintf(name, sizeof(name), "race-%d", iteration); path(p, name);
    FILE *file = guestOpen(p, "w", iteration & 1); CHECK(file && buffered(file, "race-content"));
    CHECK(fdCount() == baseline + 1);
    Race r = { .lock=PTHREAD_MUTEX_INITIALIZER, .changed=PTHREAD_COND_INITIALIZER,
               .file=file, .flushResult=-999, .closeResult=-999 };
    Worker workers[2] = {{&r, 0}, {&r, 1}}; pthread_t threads[2];
    flockfile(file);
    CHECK(!pthread_create(&threads[0], NULL, raceWorker, &workers[0]));
    CHECK(!pthread_create(&threads[1], NULL, raceWorker, &workers[1]));
    pthread_mutex_lock(&r.lock);
    while (r.ready != 2) pthread_cond_wait(&r.changed, &r.lock);
    r.go = 1; pthread_cond_broadcast(&r.changed);
    while (r.attempting != 2) pthread_cond_wait(&r.changed, &r.lock);
    pthread_mutex_unlock(&r.lock);
    funlockfile(file);
    CHECK(!pthread_join(threads[0], NULL) && !pthread_join(threads[1], NULL));
    CHECK(r.flushResult == 0 && r.closeResult == 0);
    CHECK(bytes(name, "race-content") && hostUnchanged() && fdCount() == baseline);
    CHECK(!pthread_cond_destroy(&r.changed) && !pthread_mutex_destroy(&r.lock));
    return 0;
}

int main(int argc, char **argv) {
    CHECK(argc == 3 || argc == 4);
    CHECK(strlen(argv[2]) < sizeof(rootPath) - 50); strcpy(rootPath, argv[2]);
    void *image = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL); CHECK(image);
    initialize = dlsym(image, "rpgmr_session_stdio_initialize");
    destroy = dlsym(image, "rpgmr_session_stdio_destroy");
    guestOpen = dlsym(image, "fixture_open"); guestFDOpen = dlsym(image, "fixture_fdopen");
    guestReopen = dlsym(image, "fixture_reopen"); guestClose = dlsym(image, "fixture_close_file");
    guestFlush = dlsym(image, "fixture_flush"); guestWrite = dlsym(image, "fixture_write");
    CHECK(initialize && destroy && guestOpen && guestFDOpen && guestReopen && guestClose && guestFlush && guestWrite);
    int startCount = fdCount(), privateFDs[3]; CHECK(startCount >= 3);
    for (int i = 0; i < 3; ++i) { privateFDs[i] = open("/dev/null", O_RDWR); CHECK(privateFDs[i] >= 3); }
    CHECK(initialize(privateFDs) == 0 && fdCount() == startCount + 3);
    path(hostPath, "host-buffered"); hostFile = fopen(hostPath, "w"); CHECK(hostFile);
    CHECK(setvbuf(hostFile, NULL, _IOFBF, 4096) == 0);
    CHECK(fwrite("HOST_PENDING", 1, 12, hostFile) == 12);
    memcpy(&hostFileSnapshot, hostFile, sizeof(FILE)); CHECK(hostUnchanged());
    int baseline = fdCount(); CHECK(baseline == startCount + 4);

    if (argc == 4) {
        char p[4096]; path(p, "negative-fdopen"); int fd = open(p, O_CREAT|O_TRUNC|O_WRONLY, 0600); CHECK(fd >= 3);
        FILE *file = guestFDOpen(fd, "w", 0); CHECK(file && buffered(file, "guest-pending"));
        CHECK(bytes("negative-fdopen", "")); CHECK(guestFlush(NULL) == 0 && hostUnchanged());
        int missing = bytes("negative-fdopen", "");
        CHECK(guestClose(file) == 0 && bytes("negative-fdopen", "guest-pending"));
        CHECK(destroy() == 0 && hostUnchanged() && fdCount() == baseline - 3);
        CHECK(fclose(hostFile) == 0 && dlclose(image) == 0);
        if (missing) { dprintf(1, "NEGATIVE_CONTROL_REPRODUCED regular_fdopen_not_flushed=1 checks=%d\n", checks); return 86; }
        dprintf(2, "NEGATIVE_CONTROL_DID_NOT_REPRODUCE\n"); return 1;
    }

    FILE *owned[4]; char names[4][64]; int ordinaryFDs[4];
    for (int i = 0; i < 4; ++i) {
        snprintf(names[i], sizeof(names[i]), "owned-%d", i); char p[4096]; path(p, names[i]);
        if (i < 2) owned[i] = guestOpen(p, "w", i & 1);
        else { int fd = open(p, O_CREAT|O_TRUNC|O_WRONLY, 0600); CHECK(fd >= 3); owned[i] = guestFDOpen(fd, "w", i & 1); }
        CHECK(owned[i]); ordinaryFDs[i] = fileno(owned[i]); CHECK(ordinaryFDs[i] >= 3);
        CHECK(buffered(owned[i], "managed-pending") && bytes(names[i], ""));
        CHECK(fdCount() == baseline + i + 1);
    }
    CHECK(guestFlush(NULL) == 0 && hostUnchanged());
    for (int i = 0; i < 4; ++i) CHECK(bytes(names[i], "managed-pending"));
    for (int i = 0; i < 4; ++i) {
        CHECK(guestClose(owned[i]) == 0); errno = 0;
        CHECK(fcntl(ordinaryFDs[i], F_GETFD) == -1 && errno == EBADF);
        CHECK(fdCount() == baseline + 3 - i);
    }
    CHECK(guestFlush(NULL) == 0 && hostUnchanged());

    for (int ext = 0; ext < 2; ++ext) {
        char p[4096], name[64]; snprintf(name, sizeof(name), "failed-fdopen-%d", ext); path(p, name);
        int fd = open(p, O_CREAT|O_TRUNC|O_WRONLY, 0600); CHECK(fd >= 3); errno = 0;
        CHECK(!guestFDOpen(fd, "INVALID", ext) && errno == EINVAL);
        CHECK(fcntl(fd, F_GETFD) >= 0 && write(fd, "caller-retained", 15) == 15);
        CHECK(close(fd) == 0 && bytes(name, "caller-retained") && fdCount() == baseline);
        path(p, "missing-parent/failed-fopen"); errno = 0;
        CHECK(!guestOpen(p, "w", ext) && errno == ENOENT);
        CHECK(fdCount() == baseline && guestFlush(NULL) == 0 && hostUnchanged());
    }
    for (int ext = 0; ext < 2; ++ext) {
        char name[64], destination[64], p[4096], target[4096];
        snprintf(name, sizeof(name), "reopen-source-%d", ext); snprintf(destination, sizeof(destination), "reopen-destination-%d", ext);
        path(p, name); path(target, destination); FILE *file = guestOpen(p, "w", ext);
        CHECK(file && buffered(file, "before-reopen"));
        FILE *replacement = guestReopen(target, "w", file); CHECK(replacement);
        CHECK(bytes(name, "before-reopen") && fdCount() == baseline + 1);
        CHECK(buffered(replacement, "after-reopen") && bytes(destination, ""));
        CHECK(guestFlush(NULL) == 0 && bytes(destination, "after-reopen") && hostUnchanged());
        CHECK(guestClose(replacement) == 0 && fdCount() == baseline);
        snprintf(name, sizeof(name), "reopen-fail-source-%d", ext); path(p, name);
        file = guestOpen(p, "w", ext); CHECK(file && buffered(file, "failure-flush"));
        int fd = fileno(file); path(target, "missing-parent/reopen-failed"); errno = 0;
        CHECK(!guestReopen(target, "w", file) && errno == ENOENT);
        errno = 0; CHECK(fcntl(fd, F_GETFD) == -1 && errno == EBADF);
        CHECK(bytes(name, "failure-flush") && fdCount() == baseline);
        /* Failed freopen closes the FILE under libc; never reuse that pointer. */
        CHECK(guestFlush(NULL) == 0 && hostUnchanged());
    }
    for (int i = 0; i < 32; ++i) CHECK(concurrentFlushClose(i, baseline) == 0);

    int leftovers[4];
    for (int i = 0; i < 4; ++i) {
        char name[64], p[4096]; snprintf(name, sizeof(name), "leftover-%d", i); path(p, name);
        FILE *file;
        if (i < 2) file = guestOpen(p, "w", i & 1);
        else { int fd = open(p, O_CREAT|O_TRUNC|O_WRONLY, 0600); CHECK(fd >= 3); file = guestFDOpen(fd, "w", i & 1); }
        CHECK(file && buffered(file, "teardown-flush")); leftovers[i] = fileno(file);
        CHECK(bytes(name, "") && fdCount() == baseline + i + 1);
    }
    CHECK(destroy() == 0 && hostUnchanged() && fdCount() == baseline - 3);
    for (int i = 0; i < 4; ++i) {
        char name[64]; snprintf(name, sizeof(name), "leftover-%d", i); CHECK(bytes(name, "teardown-flush"));
        errno = 0; CHECK(fcntl(leftovers[i], F_GETFD) == -1 && errno == EBADF);
    }
    CHECK(dlclose(image) == 0 && hostUnchanged() && fdCount() == baseline - 3);
    CHECK(fclose(hostFile) == 0 && bytes("host-buffered", "HOST_PENDING"));
    CHECK(fdCount() == startCount);
    dprintf(1, "FILE_RESULT PASS checks=%d baseAndAlias=1 flushAllOwnedOnly=1 reopen=1 failedFDOpenRetains=1 teardown=1 fdCountExact=1 raceIterations=32\n", checks);
    return 0;
}
