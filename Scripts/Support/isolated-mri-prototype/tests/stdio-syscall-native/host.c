#include <sys/stat.h>
#include <sys/types.h>
#include <unistd.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <inttypes.h>
#include <limits.h>
#include <errno.h>
#include <dlfcn.h>
#include <string.h>
#include <stdarg.h>
static int reporter;
static char reportBytes[4096];
static size_t reportSize;
static void report(const char *format,...) {
    va_list args;va_start(args,format);int size=vsnprintf(reportBytes+reportSize,sizeof(reportBytes)-reportSize,format,args);va_end(args);
    if (size<0 || (size_t)size>=sizeof(reportBytes)-reportSize) _exit(126);
    reportSize+=(size_t)size;
}
static void flushReport(void) {
    size_t offset=0;while (offset<reportSize) { ssize_t size=write(reporter,reportBytes+offset,reportSize-offset);if (size<0 && errno==EINTR) continue;if (size<=0) _exit(126);offset+=(size_t)size; }
}
#define CHECK(x) do { if (!(x)) { int saved=errno;report("FAIL line=%d %s errno=%d\n",__LINE__,#x,saved);flushReport();exit(1); } } while (0)
typedef int64_t (*Close)(int);
typedef int64_t (*Pid)(void);
static int countFDs(void) { int count=0;for (int i=0;i<512;++i) if (fcntl(i,F_GETFD)>=0) ++count;return count; }
static int file(const char *root,const char *name) {
    char path[PATH_MAX];CHECK(snprintf(path,sizeof(path),"%s/%s",root,name)<(int)sizeof(path));
    int fd=open(path,O_CREAT|O_TRUNC|O_RDWR|O_CLOEXEC,0600);CHECK(fd>=3);return fd;
}
int main(int argc,char **argv) {
    if (argc!=4) return 125;reporter=1;
    struct stat hostBefore[3];int hostFlags[3],hostFDFlags[3];off_t hostOffsets[3];
    for (int i=0;i<3;++i) { CHECK(fstat(i,&hostBefore[i])==0);hostFlags[i]=fcntl(i,F_GETFL);hostFDFlags[i]=fcntl(i,F_GETFD);hostOffsets[i]=lseek(i,0,SEEK_CUR); }
    int before=countFDs();void *image=dlopen(argv[1],RTLD_NOW|RTLD_LOCAL);CHECK(image);
    int (*initialize)(const int *),(*destroy)(void);Close rawClose;Pid rawPid;
#define LOAD(var,name) do { *(void **)(&var)=dlsym(image,name);CHECK(var); } while (0)
    LOAD(initialize,"rpgmr_session_stdio_initialize");LOAD(destroy,"rpgmr_session_stdio_destroy");
    int wide=!strcmp(argv[2],"wide");CHECK(wide || !strcmp(argv[2],"int"));
    LOAD(rawClose,wide?"wide_syscall_probe_close":"syscall_probe_close");LOAD(rawPid,wide?"wide_syscall_probe_getpid":"syscall_probe_getpid");
    int own[3]={file(argv[3],"session-in"),file(argv[3],"session-out"),file(argv[3],"session-err")};CHECK(initialize(own)==0);
    int fd=file(argv[3],"host-owned-target");CHECK(write(fd,"OWN-FIXTURE",11)==11);CHECK(lseek(fd,2,SEEK_SET)==2);
    CHECK(fcntl(fd,F_SETFL,fcntl(fd,F_GETFL)|O_APPEND|O_NONBLOCK)==0);
    struct stat target;CHECK(fstat(fd,&target)==0);int flags=fcntl(fd,F_GETFL),fdflags=fcntl(fd,F_GETFD);off_t offset=lseek(fd,0,SEEK_CUR);
    errno=0;int64_t closeResult=rawClose(fd);int closeError=errno;
    int preserved=fcntl(fd,F_GETFD)>=0;int fdError=errno;
    errno=0;int64_t pidResult=rawPid();int pidError=errno;
    report("RAW_SYSCALL abi=%s close=%" PRId64 " closeErrno=%d fdPreserved=%d fdQueryErrno=%d getpid=%" PRId64 " getpidErrno=%d childPID=%d\n",argv[2],closeResult,closeError,preserved,fdError,pidResult,pidError,getpid());
    CHECK(closeResult==-1 && closeError==ENOTSUP && preserved);CHECK(pidResult==-1 && pidError==ENOTSUP);
    struct stat after;char bytes[11];CHECK(fstat(fd,&after)==0 && after.st_dev==target.st_dev && after.st_ino==target.st_ino);
    CHECK(fcntl(fd,F_GETFL)==flags && fcntl(fd,F_GETFD)==fdflags && lseek(fd,0,SEEK_CUR)==offset);
    CHECK(pread(fd,bytes,sizeof(bytes),0)==11 && !memcmp(bytes,"OWN-FIXTURE",11));
    CHECK(close(fd)==0 && destroy()==0 && dlclose(image)==0);CHECK(!dlopen(argv[1],RTLD_NOW|RTLD_NOLOAD));CHECK(countFDs()==before);
    for (int i=0;i<3;++i) {
        struct stat afterHost;CHECK(fstat(i,&afterHost)==0 && afterHost.st_dev==hostBefore[i].st_dev && afterHost.st_ino==hostBefore[i].st_ino);
        int nowFlags=fcntl(i,F_GETFL),nowFDFlags=fcntl(i,F_GETFD);off_t nowOffset=lseek(i,0,SEEK_CUR);
        report("HOST_CHECK fd=%d flags=%d/%d fdflags=%d/%d offset=%lld/%lld\n",i,hostFlags[i],nowFlags,hostFDFlags[i],nowFDFlags,(long long)hostOffsets[i],(long long)nowOffset);
        CHECK(nowFlags==hostFlags[i] && nowFDFlags==hostFDFlags[i] && nowOffset==hostOffsets[i]);
    }
    report("SYSCALL_CASE %s PASS hostTargetBytesFlagsOffset=preserved STDIO=unchanged FD=%d NOLOAD=0\n",argv[2],before);flushReport();return 0;
}
