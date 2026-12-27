/* A real loadable fixture with no Ruby/dependency references. Not user code. */
#include <fcntl.h>
#include <unistd.h>
__attribute__((constructor)) static void marker(void) {
    int fd=open("native-constructor-marker",O_CREAT|O_EXCL|O_WRONLY,0600);
    if(fd>=0){(void)write(fd,"CONSTRUCTOR",11);(void)close(fd);}
}
__attribute__((visibility("default"))) void Init_harmless_fixture(void) {}
