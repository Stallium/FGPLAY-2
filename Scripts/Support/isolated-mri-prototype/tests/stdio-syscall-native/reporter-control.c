/* Independent libc-only child: does dprintf itself change the output FD? */
#include <unistd.h>
#include <fcntl.h>
#include <stdio.h>
int main(void) {
    int before=fcntl(1,F_GETFL),pipeBefore=fcntl(1,F_GETNOSIGPIPE);
    if (dprintf(1,"LIBC_DPRINTF\n")<0) return 1;
    int after=fcntl(1,F_GETFL),pipeAfter=fcntl(1,F_GETNOSIGPIPE);
    char bytes[200];int length=snprintf(bytes,sizeof(bytes),"CONTROL flags=%d/%d NOSIGPIPE=%d/%d\n",before,after,pipeBefore,pipeAfter);
    if (write(1,bytes,(size_t)length)!=length) return 1;
    /* The first exploratory assertion incorrectly expected NOSIGPIPE to
     * change; the preserved observation was 0->0. This control identifies
     * the reporter's F_GETFL effect without inventing a name for that bit. */
    return before!=after && pipeBefore==pipeAfter?0:1;
}
