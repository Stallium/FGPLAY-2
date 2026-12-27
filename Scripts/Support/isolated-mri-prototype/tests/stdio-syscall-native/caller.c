/* Ordinary declarations in a separate TU inside the private image. */
#include <sys/types.h>
#include <sys/syscall.h>
#include <unistd.h>
#include <stdint.h>
#define PUBLIC __attribute__((visibility("default")))
/* Darwin deliberately has no public prototype for this spelling; use the
 * same signed-64 ABI declaration as configured MRI19/31 io.c. */
extern off_t __syscall(quad_t number, ...);
_Static_assert(sizeof(quad_t)==8 && sizeof(off_t)==8,"Darwin signed-64 syscall ABI");
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
PUBLIC int64_t syscall_probe_close(int fd) { return syscall(SYS_close,fd); }
PUBLIC int64_t syscall_probe_getpid(void) { return syscall(SYS_getpid); }
#pragma clang diagnostic pop
PUBLIC int64_t wide_syscall_probe_close(int fd) { return __syscall((quad_t)SYS_close,fd); }
PUBLIC int64_t wide_syscall_probe_getpid(void) { return __syscall((quad_t)SYS_getpid); }
