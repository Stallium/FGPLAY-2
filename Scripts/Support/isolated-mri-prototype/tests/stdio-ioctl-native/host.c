#include <sys/ioctl.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <dlfcn.h>
#include <fcntl.h>
#include <unistd.h>
#include <stdio.h>
#include <string.h>
#include <errno.h>

static int checks;
#define CHECK(x) do { ++checks; if (!(x)) { dprintf(2, "FAIL line=%d errno=%d\n", __LINE__, errno); return 1; } } while (0)
typedef struct Snapshot { int descriptorFlags, statusFlags; dev_t dev; ino_t ino; FILE file; } Snapshot;
static Snapshot before[2];
static void snapshot(int fd, FILE *stream, Snapshot *s) {
    struct stat st;
    fstat(fd, &st); s->dev = st.st_dev; s->ino = st.st_ino;
    s->descriptorFlags = fcntl(fd, F_GETFD); s->statusFlags = fcntl(fd, F_GETFL);
    memcpy(&s->file, stream, sizeof(FILE));
}
static int hostUnchanged(void) {
    FILE *streams[] = { stdout, stderr };
    for (int i = 0; i < 2; ++i) {
        struct stat st; int fd = i + 1;
        if (fstat(fd, &st) || st.st_dev != before[i].dev || st.st_ino != before[i].ino ||
            fcntl(fd, F_GETFD) != before[i].descriptorFlags ||
            fcntl(fd, F_GETFL) != before[i].statusFlags ||
            memcmp(streams[i], &before[i].file, sizeof(FILE))) return 0;
    }
    return 1;
}
int main(int argc, char **argv) {
    CHECK(argc == 2);
    void *image = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL); CHECK(image);
    int (*initialize)(const int *) = dlsym(image, "rpgmr_session_stdio_initialize");
    int (*destroy)(void) = dlsym(image, "rpgmr_session_stdio_destroy");
    int (*two)(int, unsigned long) = dlsym(image, "fixture_ioctl_two");
    int (*three)(int, unsigned long, void *) = dlsym(image, "fixture_ioctl_three");
    int (*imageClose)(int) = dlsym(image, "fixture_close");
    CHECK(initialize && destroy && two && three && imageClose);
    int pairs[3][2], privateFDs[3];
    for (int i = 0; i < 3; ++i) {
        CHECK(socketpair(AF_UNIX, SOCK_STREAM, 0, pairs[i]) == 0);
        CHECK(pairs[i][0] >= 3 && pairs[i][1] >= 3);
        privateFDs[i] = pairs[i][0];
    }
    CHECK(initialize(privateFDs) == 0);
    snapshot(1, stdout, &before[0]); snapshot(2, stderr, &before[1]);
    for (int logical = 1; logical <= 2; ++logical) {
        int actual = privateFDs[logical];
        CHECK(two(logical, FIOCLEX) == 0);
        CHECK((fcntl(actual, F_GETFD) & FD_CLOEXEC) != 0 && hostUnchanged());
        CHECK(two(logical, FIONCLEX) == 0);
        CHECK((fcntl(actual, F_GETFD) & FD_CLOEXEC) == 0 && hostUnchanged());
        int enabled = 1;
        CHECK(three(logical, FIONBIO, &enabled) == 0);
        CHECK((fcntl(actual, F_GETFL) & O_NONBLOCK) != 0 && hostUnchanged());
        enabled = 0;
        CHECK(three(logical, FIONBIO, &enabled) == 0);
        CHECK((fcntl(actual, F_GETFL) & O_NONBLOCK) == 0 && hostUnchanged());
        CHECK(write(pairs[logical][1], "private", 7) == 7);
        int available = -1;
        CHECK(three(logical, FIONREAD, &available) == 0 && available == 7);
        char data[7]; CHECK(read(actual, data, sizeof data) == 7 && !memcmp(data, "private", 7));
        CHECK(hostUnchanged());
    }
    int ordinary[2]; CHECK(socketpair(AF_UNIX, SOCK_STREAM, 0, ordinary) == 0);
    CHECK(ordinary[0] >= 3 && ordinary[1] >= 3);
    CHECK(two(ordinary[0], FIOCLEX) == 0 && (fcntl(ordinary[0], F_GETFD) & FD_CLOEXEC));
    CHECK(two(ordinary[0], FIONCLEX) == 0 && !(fcntl(ordinary[0], F_GETFD) & FD_CLOEXEC));
    int enabled = 1, available = -1;
    CHECK(three(ordinary[0], FIONBIO, &enabled) == 0 && (fcntl(ordinary[0], F_GETFL) & O_NONBLOCK));
    enabled = 0;
    CHECK(three(ordinary[0], FIONBIO, &enabled) == 0 && !(fcntl(ordinary[0], F_GETFL) & O_NONBLOCK));
    CHECK(write(ordinary[1], "ordinary", 8) == 8);
    CHECK(three(ordinary[0], FIONREAD, &available) == 0 && available == 8);
    CHECK(hostUnchanged());
    CHECK(close(ordinary[0]) == 0);
    errno = 0; CHECK(two(ordinary[0], FIOCLEX) == -1 && errno == EBADF);
    errno = 0; CHECK(two(ordinary[0], FIONCLEX) == -1 && errno == EBADF);
    CHECK(close(ordinary[1]) == 0);
    CHECK(imageClose(2) == 0);
    errno = 0; CHECK(two(2, FIOCLEX) == -1 && errno == EBADF);
    errno = 0; CHECK(two(2, FIONCLEX) == -1 && errno == EBADF);
    CHECK(hostUnchanged());
    CHECK(destroy() == 0 && hostUnchanged());
    for (int i = 0; i < 3; ++i) CHECK(close(pairs[i][1]) == 0);
    CHECK(dlclose(image) == 0 && hostUnchanged());
    dprintf(1, "IOCTL_RESULT PASS checks=%d logical12=1 ordinary=1 closedEBADF=1 threeArg=1 hostUnchanged=1\n", checks);
    return 0;
}
