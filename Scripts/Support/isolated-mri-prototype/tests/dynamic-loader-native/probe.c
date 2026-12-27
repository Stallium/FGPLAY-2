#include <fcntl.h>
#include <stdlib.h>
#include <unistd.h>
__attribute__((constructor)) static void loaded(void) {
    const char *path=getenv("RPGMR_OWNED_LOADER_MARKER");
    if(path) { int fd=open(path,O_CREAT|O_EXCL|O_WRONLY,0600); if(fd>=0) { (void)write(fd,"HOST",4);close(fd); } }
}
__attribute__((visibility("default"))) int owned_probe(void) { return 77; }
