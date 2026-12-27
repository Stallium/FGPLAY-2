#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <fcntl.h>
#include <unistd.h>
#include <sys/stat.h>
#include <dlfcn.h>
#include <errno.h>
#define CHECK(c,n) do { if(!(c)){dprintf(report,"FAIL code=%d line=%d errno=%d\n",(n),__LINE__,errno);_exit(n);} }while(0)
typedef struct Baseline { FILE *stream;FILE bytes;struct stat st;off_t offset;int fdflags,statusflags;char contents[256];ssize_t length; } Baseline;
static char inputBuffer[128],outBuffer[256],errBuffer[256];
static void capture(int fd,FILE*stream,Baseline*b){b->stream=stream;memcpy(&b->bytes,stream,sizeof(FILE));fstat(fd,&b->st);b->offset=lseek(fd,0,SEEK_CUR);b->fdflags=fcntl(fd,F_GETFD);b->statusflags=fcntl(fd,F_GETFL);b->length=pread(fd,b->contents,sizeof b->contents,0);}
static int unchanged(int fd,FILE*stream,Baseline*b){struct stat st;char contents[256];ssize_t n=pread(fd,contents,sizeof contents,0);return stream==b->stream && !memcmp(stream,&b->bytes,sizeof(FILE)) && !fstat(fd,&st) && st.st_dev==b->st.st_dev && st.st_ino==b->st.st_ino && st.st_size==b->st.st_size && lseek(fd,0,SEEK_CUR)==b->offset && fcntl(fd,F_GETFD)==b->fdflags && fcntl(fd,F_GETFL)==b->statusflags && n==b->length && !memcmp(contents,b->contents,n);}
int main(int argc,char**argv){int report=dup(1);CHECK(argc==3,2);CHECK(report>=3,3);CHECK(chdir(argv[2])==0,4);
 const char *hostPaths[]={"host-in","host-out","host-err"};const char*base[]={"HOST_INPUT","HOST_OUT_BASE","HOST_ERR_BASE"};
 for(int i=0;i<3;i++){int fd=open(hostPaths[i],O_CREAT|O_TRUNC|O_RDWR,0600);CHECK(fd>=3,5);CHECK(write(fd,base[i],strlen(base[i]))==(ssize_t)strlen(base[i]),6);CHECK(dup2(fd,i)==i && close(fd)==0,7);CHECK(lseek(i,2+i,SEEK_SET)==2+i,8);CHECK(fcntl(i,F_SETFD,FD_CLOEXEC)==0 && fcntl(i,F_SETFL,O_APPEND|O_NONBLOCK)==0,9);}
 CHECK(!setvbuf(stdin,inputBuffer,_IOFBF,sizeof inputBuffer) && !setvbuf(stdout,outBuffer,_IOFBF,sizeof outBuffer) && !setvbuf(stderr,errBuffer,_IOFBF,sizeof errBuffer),10);
 CHECK(fputs("HOST_PENDING_OUT",stdout)>=0 && fputs("HOST_PENDING_ERR",stderr)>=0,11);
 Baseline baselines[3];FILE*hostStreams[]={stdin,stdout,stderr};for(int i=0;i<3;i++)capture(i,hostStreams[i],&baselines[i]);
 void*image=dlopen(argv[1],RTLD_NOW|RTLD_LOCAL);CHECK(image,12);
 int(*init)(const int*)=dlsym(image,"rpgmr_session_stdio_initialize");FILE*(*stream)(int)=dlsym(image,"rpgmr_session_stdio_stream");int(*destroy)(void)=dlsym(image,"rpgmr_session_stdio_destroy");int(*probe)(int,const char*)=dlsym(image,"rpgmr_stdio_interpose_probe");CHECK(init&&stream&&destroy&&probe,13);
 const char*sessionPaths[]={"session-in","session-out","session-err"};int fds[3];for(int i=0;i<3;i++){fds[i]=open(sessionPaths[i],O_CREAT|O_TRUNC|O_RDWR,0600);CHECK(fds[i]>=3,14);}
 CHECK(write(fds[0],"G42 word\nRAWV",13)==13 && lseek(fds[0],0,SEEK_SET)==0,15);
 CHECK(init(fds)==0,16);for(int i=0;i<3;i++)CHECK(stream(i) && stream(i)!=hostStreams[i],17);
 int later=open("host-open-during",O_CREAT|O_TRUNC|O_RDWR,0600);CHECK(later>=3 && write(later,"HOST_LATER",10)==10,18);struct stat late;CHECK(!fstat(later,&late),19);off_t lateOffset=lseek(later,0,SEEK_CUR);int lateFlags=fcntl(later,F_GETFL);
 int status=probe(0,"session-out");CHECK(!status,40+status);for(int i=0;i<3;i++)CHECK(unchanged(i,hostStreams[i],&baselines[i]),80+i);dprintf(report,"GATE phase=io hostFILE_bytes_offsets_flags=clean privateIO=PASS\n");
 status=probe(1,"session-reopen");CHECK(!status,100+status);for(int i=0;i<3;i++)CHECK(unchanged(i,hostStreams[i],&baselines[i]),180+i);dprintf(report,"GATE phase=close-reopen-dup2 hostFILE_bytes_offsets_flags=clean privateIO=PASS\n");
 CHECK(destroy()==0,190);for(int i=0;i<3;i++)CHECK(unchanged(i,hostStreams[i],&baselines[i]),191+i);struct stat end;CHECK(!fstat(later,&end) && end.st_dev==late.st_dev && end.st_ino==late.st_ino && end.st_size==10 && lseek(later,0,SEEK_CUR)==lateOffset && fcntl(later,F_GETFL)==lateFlags,194);char text[10];CHECK(pread(later,text,10,0)==10&&!memcmp(text,"HOST_LATER",10),195);
 CHECK(dlclose(image)==0,196);void*remaining=dlopen(argv[1],RTLD_NOW|RTLD_NOLOAD);CHECK(!remaining,197);
 for(int i=0;i<3;i++)CHECK(unchanged(i,hostStreams[i],&baselines[i]),198+i);
 dprintf(report,"INTERPOSE_RESULT PASS hostFILE_unchanged=1 hostBytes_unchanged=1 hostOffsets_unchanged=1 hostFlags_unchanged=1 hostLaterOpen_unchanged=1 unload_noload=0\n");
 /* Deliberately retain pending host FILE buffers: no host flush at process exit. */
 _exit(0);
}
