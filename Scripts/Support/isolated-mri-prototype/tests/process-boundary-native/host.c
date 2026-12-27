#include <sys/stat.h>
#include <sys/wait.h>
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
#include <signal.h>
static char reportBytes[4096];static size_t reportSize;
static void report(const char*fmt,...){va_list args;va_start(args,fmt);int n=vsnprintf(reportBytes+reportSize,sizeof(reportBytes)-reportSize,fmt,args);va_end(args);if(n<0||(size_t)n>=sizeof(reportBytes)-reportSize)_exit(126);reportSize+=(size_t)n;}
static void flushReport(void){size_t n=0;while(n<reportSize){ssize_t w=write(1,reportBytes+n,reportSize-n);if(w<0&&errno==EINTR)continue;if(w<=0)_exit(126);n+=(size_t)w;}}
#define CHECK(x) do{if(!(x)){int e=errno;report("FAIL line=%d %s errno=%d\n",__LINE__,#x,e);flushReport();exit(1);}}while(0)
static int countFDs(void){int count=0;for(int i=0;i<512;i++)if(fcntl(i,F_GETFD)>=0)count++;return count;}
struct Descriptor{struct stat stat;int flags,fdflags,nosigpipe;off_t offset;};
static void snapshot(int fd,struct Descriptor*d){CHECK(!fstat(fd,&d->stat));d->flags=fcntl(fd,F_GETFL);d->fdflags=fcntl(fd,F_GETFD);d->nosigpipe=fcntl(fd,F_GETNOSIGPIPE);d->offset=lseek(fd,0,SEEK_CUR);}
static void preserved(int fd,const struct Descriptor*d){struct Descriptor now;snapshot(fd,&now);CHECK(now.stat.st_dev==d->stat.st_dev&&now.stat.st_ino==d->stat.st_ino);CHECK(now.flags==d->flags&&now.fdflags==d->fdflags&&now.nosigpipe==d->nosigpipe&&now.offset==d->offset);}
static int file(const char*root,const char*name){char p[PATH_MAX];CHECK(snprintf(p,sizeof p,"%s/%s",root,name)<(int)sizeof p);int fd=open(p,O_CREAT|O_EXCL|O_RDWR|O_CLOEXEC,0600);CHECK(fd>=3);return fd;}
int main(int argc,char**argv){if(argc!=3)return 125;
 struct Descriptor host[3];for(int i=0;i<3;i++)snapshot(i,&host[i]);int before=countFDs();
 void*image=dlopen(argv[1],RTLD_NOW|RTLD_LOCAL);CHECK(image);int(*initialize)(const int*),(*destroy)(void);int64_t(*probe)(int,const char*,const char*,FILE*);
#define LOAD(var,name) do{*(void**)(&var)=dlsym(image,name);CHECK(var);}while(0)
 LOAD(initialize,"rpgmr_session_stdio_initialize");LOAD(destroy,"rpgmr_session_stdio_destroy");LOAD(probe,"process_probe");
 int own[3]={file(argv[2],"session-in"),file(argv[2],"session-out"),file(argv[2],"session-err")};CHECK(!initialize(own));
 int target=file(argv[2],"owned-target");CHECK(write(target,"OWN-FIXTURE",11)==11&&lseek(target,2,SEEK_SET)==2);
 CHECK(!fcntl(target,F_SETFL,fcntl(target,F_GETFL)|O_APPEND|O_NONBLOCK));struct Descriptor saved;snapshot(target,&saved);FILE*stream=fdopen(target,"r+");CHECK(stream);
 char absent[PATH_MAX],marker[PATH_MAX],command[PATH_MAX+64];CHECK(snprintf(absent,sizeof absent,"%s/nonexistent-owned-executable",argv[2])<(int)sizeof absent);CHECK(snprintf(marker,sizeof marker,"%s/shell-marker",argv[2])<(int)sizeof marker);CHECK(snprintf(command,sizeof command,"printf RPGMR_OWNED > '%s'",marker)<(int)sizeof command);
 CHECK(access(absent,F_OK)==-1&&errno==ENOENT);CHECK(access(marker,F_OK)==-1&&errno==ENOENT);
 struct sigaction dispositions[NSIG];memset(dispositions,0,sizeof dispositions);for(int s=1;s<NSIG;s++){if(s==SIGKILL||s==SIGSTOP)continue;CHECK(!sigaction(s,NULL,&dispositions[s]));}
 int callsFD=countFDs();
 const char*names[]={"fork","execl","execle","execv","execve","popen-ordinary","popen-base","popen-DARWIN_EXTSN","pclose"};
 for(int which=0;which<9;which++) {
  errno=0;int64_t result=probe(which,absent,command,stream);int error=errno;report("PROCESS_API %s result=%"PRId64" errno=%d\n",names[which],result,error);
  CHECK(result==((which>=5&&which<=7)?0:-1)&&error==ENOTSUP);
  CHECK(access(marker,F_OK)==-1&&errno==ENOENT);CHECK(access(absent,F_OK)==-1&&errno==ENOENT);
  int status;errno=0;CHECK(waitpid(-1,&status,WNOHANG)==-1&&errno==ECHILD);CHECK(countFDs()==callsFD);preserved(target,&saved);
  char bytes[11];CHECK(pread(target,bytes,sizeof bytes,0)==11&&!memcmp(bytes,"OWN-FIXTURE",11));
  for(int s=1;s<NSIG;s++){if(s==SIGKILL||s==SIGSTOP)continue;struct sigaction now;memset(&now,0,sizeof now);CHECK(!sigaction(s,NULL,&now));CHECK(now.sa_handler==dispositions[s].sa_handler&&now.sa_flags==dispositions[s].sa_flags);for(int m=1;m<NSIG;m++)CHECK(sigismember(&now.sa_mask,m)==sigismember(&dispositions[s].sa_mask,m));}
  for(int i=0;i<3;i++)preserved(i,&host[i]);
 }
 CHECK(!ferror(stream));CHECK(!fclose(stream));CHECK(!destroy());CHECK(!dlclose(image));CHECK(!dlopen(argv[1],RTLD_NOW|RTLD_NOLOAD));CHECK(countFDs()==before);for(int i=0;i<3;i++)preserved(i,&host[i]);
 report("PROCESS_BOUNDARY PASS calls=9 markers=0 child=ECHILD dispositions=unchanged hostSTDIO=unchanged targetBytesFlagsOffset=preserved FD=%d NOLOAD=0\n",before);flushReport();return 0;
}
