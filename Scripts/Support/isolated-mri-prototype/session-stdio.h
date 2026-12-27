#ifndef RPGMR_SESSION_STDIO_H
#define RPGMR_SESSION_STDIO_H
#include <stdio.h>
#include <sys/types.h>
#include <sys/select.h>
#include <poll.h>
#ifdef __cplusplus
extern "C" {
#endif

/* Experimental Darwin stdio namespace. Initialize before any image code that
 * uses stdio; dispose only after all VM/native users have quiesced. The three
 * descriptors must be distinct, >= 3, and freshly opened for this session,
 * NOT duplicates of the host's standard open file descriptions. Ownership
 * transfers only on success. No host descriptor or FILE is saved/restored.
 * This is a standard-stream boundary, not a sandbox for arbitrary host FDs. */
int rpgmr_session_stdio_initialize(const int descriptors[3]);
int rpgmr_session_stdio_destroy(void);
FILE *rpgmr_session_stdio_stream(int logical);
int rpgmr_session_stdio_fileno(FILE *stream);
FILE *rpgmr_session_stdio_fopen(const char *path, const char *mode);
FILE *rpgmr_session_stdio_fdopen(int fd, const char *mode);
FILE *rpgmr_session_stdio_freopen(const char *path, const char *mode, FILE *stream);
int rpgmr_session_stdio_fclose(FILE *stream);
int rpgmr_session_stdio_fflush(FILE *stream);
ssize_t rpgmr_session_stdio_read(int fd, void *buffer, size_t size);
ssize_t rpgmr_session_stdio_write(int fd, const void *buffer, size_t size);
int rpgmr_session_stdio_close(int fd);
int rpgmr_session_stdio_dup(int fd);
int rpgmr_session_stdio_dup2(int source, int destination);
int rpgmr_session_stdio_fcntl(int fd, int command, ...);
off_t rpgmr_session_stdio_lseek(int fd, off_t offset, int whence);
int rpgmr_session_stdio_select(int n, fd_set *readers, fd_set *writers,
                               fd_set *errors, struct timeval *timeout);
int rpgmr_session_stdio_pselect(int n, fd_set *readers, fd_set *writers,
                                fd_set *errors, const struct timespec *timeout,
                                const sigset_t *mask);
int rpgmr_session_stdio_poll(struct pollfd *fds, nfds_t count, int timeout);

#ifdef __cplusplus
}
#endif
#endif
