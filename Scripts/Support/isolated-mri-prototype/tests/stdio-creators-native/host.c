#include "caller-api.h"
#include <arpa/inet.h>
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <unistd.h>
extern FILE *native_base_fopen(const char *,const char *) __asm__("_fopen");
extern FILE *native_extended_fopen(const char *,const char *) __asm__("_fopen$DARWIN_EXTSN");
static int reporter, checks, mask, saved[3], hostflags[3], privatefds[3];
static const struct fixture_api *api;
#define CHECK(x) do { ++checks; if (!(x)) { dprintf(reporter,"FAIL line=%d check=%s errno=%d mask=%d\n",__LINE__,#x,errno,mask); _exit(86); } } while(0)
static int countfd(void) { struct rlimit lim; CHECK(getrlimit(RLIMIT_NOFILE,&lim)==0); int n=0; for(int i=0;i<(int)lim.rlim_cur;++i) { if(fcntl(i,F_GETFD)!=-1) ++n; } return n; }
static void slots(void) { for(int i=0;i<3;++i) { errno=0;int f=fcntl(i,F_GETFD); if(mask&(1<<i)) CHECK(f==-1&&errno==EBADF); else CHECK(f==hostflags[i]); } }
static void setupslots(void) { for(int i=0;i<3;++i) { if(mask&(1<<i)) { if(fcntl(i,F_GETFD)!=-1) CHECK(close(i)==0); } else { CHECK(dup2(saved[i],i)==i); CHECK(fcntl(i,F_SETFD,hostflags[i])==0); } } slots(); }
static void path(char out[PATH_MAX],const char *root,const char *suffix) { CHECK(snprintf(out,PATH_MAX,"%s/%d-%s",root,mask,suffix)<PATH_MAX); }
static void seed(const char *p,const char *s) { int f=open(p,O_CREAT|O_TRUNC|O_WRONLY,0600); CHECK(f>=0); CHECK(write(f,s,strlen(s))==(ssize_t)strlen(s)); CHECK(close(f)==0); }
static void bytes(const char *p,const char *s) { /* use guest creator, not host FD0 while closed */
 int f=api->open2(p,O_RDONLY);CHECK(f>=3);slots();char b[128]={0};ssize_t n=api->read(f,b,sizeof(b));CHECK(n==(ssize_t)strlen(s));CHECK(memcmp(b,s,(size_t)n)==0);CHECK(api->close(f)==0);slots();
}
static void basic(const char *root,int dir) {
 int before=countfd();char p[PATH_MAX],q[PATH_MAX];path(p,root,"exclusive");path(q,root,"relative");
 int f=api->open3(p,O_CREAT|O_EXCL|O_RDWR|O_CLOEXEC,0600);CHECK(f>=3);slots();CHECK(api->getfd(f)&FD_CLOEXEC);CHECK(api->write(f,"guest",5)==5);CHECK(api->close(f)==0);slots();
 errno=0;CHECK(api->open3(p,O_CREAT|O_EXCL|O_RDWR,0600)==-1&&errno==EEXIST);slots();bytes(p,"guest");
 f=api->open2(p,O_RDONLY);CHECK(f>=3);CHECK(!(api->getfd(f)&FD_CLOEXEC));slots();CHECK(api->close(f)==0);
 f=api->openat2(AT_FDCWD,p,O_RDONLY|O_CLOEXEC);CHECK(f>=3);CHECK(api->getfd(f)&FD_CLOEXEC);slots();CHECK(api->close(f)==0);
 const char *relative=strrchr(q,'/')+1;f=api->openat3(dir,relative,O_CREAT|O_EXCL|O_RDWR,0600);CHECK(f>=3);CHECK(api->write(f,"relative",8)==8);slots();CHECK(api->close(f)==0);
 CHECK(api->dup2(dir,0)==0);f=api->openat2(0,relative,O_RDONLY);CHECK(f>=3);slots();char b[9]={0};CHECK(api->read(f,b,8)==8&&!strcmp(b,"relative"));CHECK(api->close(f)==0);CHECK(api->dup2(privatefds[0],0)==0);slots();
 int pp[2]={-90,-91};CHECK(api->pipe(pp)==0);CHECK(pp[0]>=3&&pp[1]>=3&&pp[0]!=pp[1]);CHECK(!(api->getfd(pp[0])&FD_CLOEXEC)&&!(api->getfd(pp[1])&FD_CLOEXEC));slots();CHECK(api->write(pp[1],"pipe",4)==4);CHECK(api->read(pp[0],b,4)==4&&!memcmp(b,"pipe",4));CHECK(api->close(pp[0])==0&&api->close(pp[1])==0);slots();
 int listener=api->socket(AF_INET,SOCK_STREAM,0);CHECK(listener>=3);CHECK(!(api->getfd(listener)&FD_CLOEXEC));slots();struct sockaddr_in addr={0};addr.sin_len=sizeof(addr);addr.sin_family=AF_INET;addr.sin_addr.s_addr=htonl(INADDR_LOOPBACK);addr.sin_port=0;
 CHECK(bind(listener,(struct sockaddr *)&addr,sizeof(addr))==0);socklen_t length=sizeof(addr);CHECK(getsockname(listener,(struct sockaddr *)&addr,&length)==0);CHECK(listen(listener,1)==0);
 int peer=api->socket(AF_INET,SOCK_STREAM,0);CHECK(peer>=3);slots();CHECK(connect(peer,(struct sockaddr *)&addr,sizeof(addr))==0);int accepted=api->accept(listener,NULL,NULL);CHECK(accepted>=3);slots();CHECK(!(api->getfd(accepted)&FD_CLOEXEC));CHECK(api->write(peer,"socket",6)==6);CHECK(api->read(accepted,b,6)==6&&!memcmp(b,"socket",6));CHECK(api->close(accepted)==0&&api->close(peer)==0&&api->close(listener)==0);slots();
 CHECK(lseek(privatefds[0],0,SEEK_SET)==0);char input[6]={0};CHECK(api->read(0,input,5)==5&&!strcmp(input,"stdin"));CHECK(api->write(1,"private\n",8)==8);slots();CHECK(countfd()==before);
}
static void files(const char *root) {
 const char *modes[]={"r","w","a","r+","w+","a+","we","wx"};
 for(int extended=0;extended<2;++extended) for(int j=0;j<8;++j) {
  char p[PATH_MAX],suffix[48];CHECK(snprintf(suffix,sizeof(suffix),"file-%d-%d",extended,j)>0);path(p,root,suffix);
  /* Oracle: native libc in executable, all host std slots restored. Same
   * mode+alias, independently created file and identical caller operations. */
  for(int i=0;i<3;++i) CHECK(dup2(saved[i],i)==i);
  char oracle[PATH_MAX];CHECK(snprintf(oracle,sizeof(oracle),"%s-oracle",p)<PATH_MAX);
  if(j!=7) {seed(p,"seed");seed(oracle,"seed");}
  FILE *nf=(extended?native_extended_fopen:native_base_fopen)(oracle,modes[j]);CHECK(nf);
  int expectedFD=fcntl(fileno(nf),F_GETFD),expectedFL=fcntl(fileno(nf),F_GETFL);long expectedPosition=ftell(nf);CHECK(expectedFD>=0&&expectedFL>=0&&expectedPosition>=0);
  if(j==0||j==3) {char b[5]={0};CHECK(fread(b,1,4,nf)==4&&!strcmp(b,"seed"));}
  if(j!=0) {if(j==3) CHECK(fseek(nf,0,SEEK_SET)==0);CHECK(fwrite("X",1,1,nf)==1);CHECK(fflush(nf)==0);}
  CHECK(fclose(nf)==0);char expected[128]={0};int of=open(oracle,O_RDONLY);CHECK(of>=3);ssize_t olen=read(of,expected,sizeof(expected)-1);CHECK(olen>=0);CHECK(close(of)==0);
  int nativeExclusive=-1,nativeExclusiveErrno=0;char afterExclusive[128]={0};
  if(j==7) {errno=0;nf=(extended?native_extended_fopen:native_base_fopen)(oracle,"wx");nativeExclusive=nf!=NULL;nativeExclusiveErrno=errno;if(nf) CHECK(fclose(nf)==0);of=open(oracle,O_RDONLY);CHECK(of>=3);CHECK(read(of,afterExclusive,sizeof(afterExclusive)-1)>=0);CHECK(close(of)==0);}
  setupslots();int before=countfd();FILE *f=api->fopen(p,modes[j],extended);CHECK(f!=NULL);int fd=api->fileno(f);CHECK(fd>=3);slots();
  CHECK((api->getfl(fd)&(O_ACCMODE|O_APPEND))==(expectedFL&(O_ACCMODE|O_APPEND)));CHECK((api->getfd(fd)&FD_CLOEXEC)==(expectedFD&FD_CLOEXEC));CHECK(ftell(f)==expectedPosition);
  if(j==0||j==3) {char b[5]={0};CHECK(fread(b,1,4,f)==4&&!strcmp(b,"seed"));}
  if(j!=0) {if(j==3) CHECK(fseek(f,0,SEEK_SET)==0);CHECK(fwrite("X",1,1,f)==1);CHECK(api->fflush(f)==0);}
  CHECK(api->fclose(f)==0);slots();CHECK(countfd()==before);bytes(p,expected);
  if(j==7) {errno=0;f=api->fopen(p,"wx",extended);int error=errno;CHECK((f!=NULL)==nativeExclusive);if(f) {CHECK(api->fileno(f)>=3);CHECK(api->fclose(f)==0);}else CHECK(error==nativeExclusiveErrno);slots();CHECK(countfd()==before);bytes(p,afterExclusive);}
  dprintf(reporter,"FOPEN mask=%d alias=%d mode=%s nativeFD=%d nativeFL=%d initialPosition=%ld PASS\n",mask,extended,modes[j],expectedFD,expectedFL,expectedPosition);
 }
 char p[PATH_MAX],q[PATH_MAX];path(p,root,"reopen-source");path(q,root,"reopen-dest");int before=countfd();FILE *f=api->fopen(p,"w+",0);CHECK(f&&api->fileno(f)>=3);slots();errno=0;FILE *again=api->freopen(q,"w+",f);int e=errno;
 if(again) {CHECK(again==f);CHECK(api->fileno(again)>=3);CHECK(fwrite("reopened",1,8,again)==8);CHECK(api->fclose(again)==0);bytes(q,"reopened");} else CHECK(e==ENOTSUP);slots();CHECK(countfd()==before);
}
static void pipefailure(void) {
 /* Child-only temporary resource limit; hold all slots for deterministic EMFILE. */
 for(int i=0;i<3;++i) CHECK(dup2(saved[i],i)==i);
 struct rlimit old,small;CHECK(getrlimit(RLIMIT_NOFILE,&old)==0);small=old;small.rlim_cur=64;CHECK(setrlimit(RLIMIT_NOFILE,&small)==0);int held[64],n=0,f;while((f=open("/dev/null",O_RDONLY))!=-1) {CHECK(n<64);held[n++]=f;}CHECK(errno==EMFILE);
 int pair[2]={0x1357,0x2468};errno=0;CHECK(api->pipe(pair)==-1&&errno==EMFILE);CHECK(pair[0]==0x1357&&pair[1]==0x2468);
 int previousMask=mask;mask=7;for(int i=0;i<3;++i) CHECK(close(i)==0);slots();pair[0]=0x1357;pair[1]=0x2468;errno=0;CHECK(api->pipe(pair)==-1&&errno==EMFILE);CHECK(pair[0]==0x1357&&pair[1]==0x2468);slots();mask=previousMask;
 for(int i=0;i<n;++i) CHECK(close(held[i])==0);CHECK(setrlimit(RLIMIT_NOFILE,&old)==0);setupslots();
}
int main(int argc,char **argv) {
 if(argc!=3)return 2;reporter=fcntl(STDOUT_FILENO,F_DUPFD_CLOEXEC,3);if(reporter<3)return 3;
 for(int i=0;i<3;++i) {hostflags[i]=fcntl(i,F_GETFD);CHECK(hostflags[i]>=0);saved[i]=fcntl(i,F_DUPFD_CLOEXEC,3);CHECK(saved[i]>=3);}
 char p[PATH_MAX];for(int i=0;i<3;++i) {CHECK(snprintf(p,sizeof(p),"%s/private%d",argv[2],i)>0);privatefds[i]=open(p,O_CREAT|O_RDWR|O_TRUNC,0600);CHECK(privatefds[i]>=3);}CHECK(write(privatefds[0],"stdin",5)==5);CHECK(lseek(privatefds[0],0,SEEK_SET)==0);
 int initial[3];for(int i=0;i<3;++i) {initial[i]=fcntl(privatefds[i],F_DUPFD_CLOEXEC,3);CHECK(initial[i]>=3);}
 int dir=open(argv[2],O_RDONLY|O_DIRECTORY);CHECK(dir>=3);void *dso=dlopen(argv[1],RTLD_NOW|RTLD_LOCAL);CHECK(dso);int(*init)(const int *)=dlsym(dso,"rpgmr_session_stdio_initialize");int(*destroy)(void)=dlsym(dso,"rpgmr_session_stdio_destroy");const struct fixture_api *(*get)(void)=dlsym(dso,"fixture_api");CHECK(init&&destroy&&get);api=get();CHECK(init(initial)==0);
 int baseline=countfd();const int masks[]={0,1,2,4,7};for(unsigned i=0;i<sizeof(masks)/sizeof(*masks);++i) {mask=masks[i];setupslots();int n=countfd();basic(argv[2],dir);files(argv[2]);pipefailure();CHECK(countfd()==n);dprintf(reporter,"SCENARIO mask=%d PASS checks=%d\n",mask,checks);}
 mask=0;setupslots();CHECK(countfd()==baseline);CHECK(lseek(privatefds[1],0,SEEK_SET)==0);char output[41]={0};CHECK(read(privatefds[1],output,40)==40);CHECK(!strcmp(output,"private\nprivate\nprivate\nprivate\nprivate\n"));CHECK(destroy()==0);CHECK(dlclose(dso)==0);CHECK(close(dir)==0);for(int i=0;i<3;++i) {CHECK(close(privatefds[i])==0);CHECK(close(saved[i])==0);}dprintf(reporter,"CREATORS_RESULT PASS checks=%d\n",checks);CHECK(close(reporter)==0);return 0;
}
