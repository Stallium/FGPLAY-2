/* Ordinary Darwin headers; separate TU, no adapter macros. */
#include <sys/ioctl.h>
#include <unistd.h>

__attribute__((visibility("default")))
int fixture_ioctl_two(int fd, unsigned long request) {
    return ioctl(fd, request);
}
__attribute__((visibility("default")))
int fixture_ioctl_three(int fd, unsigned long request, void *argument) {
    return ioctl(fd, request, argument);
}
__attribute__((visibility("default")))
int fixture_close(int fd) { return close(fd); }
