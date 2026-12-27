/* Disposable pure-MRI test. No restoration of process STDIO or ENV. */
#include <stdio.h>
#include <stdarg.h>
#include <unistd.h>
static int reporter = -1;
static int report_printf(const char *format, ...) {
    va_list ap;va_start(ap,format);int n=vdprintf(reporter,format,ap);va_end(ap);return n;
}
/* Reuse the REAL helper unchanged, routing diagnostics away from host FILEs. */
#define printf report_printf
#define main unused_legacy_fixture_main
#include "mri-fixture-host.c"
#undef main
#undef printf

#define REQUIRE(c) do {if(!(c)){report_printf("STDIO_HOST_FAILURE line=%d errno=%d\n",__LINE__,errno);_exit(126);}}while(0)
typedef struct StreamBaseline {
    FILE *stream;FILE bytes;struct stat info;off_t offset;int descriptorFlags,statusFlags;
    unsigned char contents[256];ssize_t length;
} StreamBaseline;
static StreamBaseline baselineStreams[3];
static char buffers[3][256];
static FILE *hostStreams[3];
static int laterFD;
static struct stat laterInfo;
static int laterFlags,laterDescriptorFlags;
static off_t laterOffset;

static void captureStream(int fd,FILE *stream,StreamBaseline *b) {
    b->stream=stream;memcpy(&b->bytes,stream,sizeof(FILE));REQUIRE(!fstat(fd,&b->info));
    b->offset=lseek(fd,0,SEEK_CUR);b->descriptorFlags=fcntl(fd,F_GETFD);b->statusFlags=fcntl(fd,F_GETFL);
    b->length=pread(fd,b->contents,sizeof b->contents,0);REQUIRE(b->length>=0);
}
static int streamUnchanged(int fd,FILE *stream,const StreamBaseline *b) {
    struct stat now;unsigned char contents[256];ssize_t length=pread(fd,contents,sizeof contents,0);
    return stream==b->stream && !memcmp(stream,&b->bytes,sizeof(FILE)) && !fstat(fd,&now) &&
      now.st_dev==b->info.st_dev && now.st_ino==b->info.st_ino && now.st_size==b->info.st_size &&
      lseek(fd,0,SEEK_CUR)==b->offset && fcntl(fd,F_GETFD)==b->descriptorFlags &&
      fcntl(fd,F_GETFL)==b->statusFlags && length==b->length && length>=0 && !memcmp(contents,b->contents,(size_t)length);
}
static int hostGate(const char *stage) {
    int clean=1;for(int i=0;i<3;++i)clean=clean&&streamUnchanged(i,hostStreams[i],&baselineStreams[i]);
    if(laterFD>=0) {
        struct stat now;char bytes[10];
        clean=clean&&!fstat(laterFD,&now)&&now.st_dev==laterInfo.st_dev&&now.st_ino==laterInfo.st_ino&&now.st_size==10&&
          lseek(laterFD,0,SEEK_CUR)==laterOffset&&fcntl(laterFD,F_GETFL)==laterFlags&&
          fcntl(laterFD,F_GETFD)==laterDescriptorFlags&&pread(laterFD,bytes,10,0)==10&&!memcmp(bytes,"HOST_LATER",10);
    }
    const char *sentinel=getenv("RPGMR_STDIO_HOST_SENTINEL");clean=clean&&sentinel&&!strcmp(sentinel,"HOST-UNMODIFIED");
    report_printf("HOST_STDIO_GATE stage=%s clean=%d FILE_bytes_inode_bytes_offset_flags=1 restore_calls=0\n",stage,clean);
    return clean;
}
static int initializeEnvironment(void *image) {
    int(*init)(const char *const *,size_t)=dlsym(image,"rpgmr_session_environment_initialize");REQUIRE(init);
    size_t count=0;while(environ[count])++count;
    char **copy=calloc(count+1,sizeof(char *));REQUIRE(copy);
    for(size_t i=0;i<count;++i){copy[i]=strdup(environ[i]);REQUIRE(copy[i]);}
    int result=init((const char *const *)copy,count);
    for(size_t i=0;i<count;++i){memset(copy[i],'!',strlen(copy[i]));free(copy[i]);}free(copy);
    report_printf("PRIVATE_ENV_INIT result=%d callerCopyReleased=1\n",result);return result==0;
}
static int evalStep(API *api,const char *code,const char *stage) {
    int state=0;api->eval(code,&state);report_printf("STDIO_EVAL stage=%s state=%d\n",stage,state);
    return !state&&hostGate(stage);
}
int main(int argc,char **argv) {
    reporter=dup(1);REQUIRE(reporter>=3);REQUIRE(argc==4);
    const char *library=argv[1],*root=argv[2];REQUIRE(!chdir(root));
    threadDumpEnabled=0;laterFD=-1;
    char *fixture=source(argv[3],0);REQUIRE(fixture);
    const char *paths[]={"host-in","host-out","host-err"};const char *contents[]={"HOST_INPUT","HOST_OUT_BASE","HOST_ERR_BASE"};
    for(int i=0;i<3;++i) {
        int fd=open(paths[i],O_CREAT|O_TRUNC|O_RDWR,0600);REQUIRE(fd>=3);
        REQUIRE(write(fd,contents[i],strlen(contents[i]))==(ssize_t)strlen(contents[i]));
        REQUIRE(dup2(fd,i)==i&&!close(fd));REQUIRE(lseek(i,2+i,SEEK_SET)==2+i);
        REQUIRE(!fcntl(i,F_SETFD,FD_CLOEXEC)&&!fcntl(i,F_SETFL,O_APPEND|O_NONBLOCK));
    }
    hostStreams[0]=stdin;hostStreams[1]=stdout;hostStreams[2]=stderr;
    for(int i=0;i<3;++i)REQUIRE(!setvbuf(hostStreams[i],buffers[i],_IOFBF,sizeof buffers[i]));
    REQUIRE(fputs("HOST_PENDING_OUT",stdout)>=0&&fputs("HOST_PENDING_ERR",stderr)>=0);
    for(int i=0;i<3;++i)captureStream(i,hostStreams[i],&baselineStreams[i]);
    REQUIRE(!setenv("RPGMR_STDIO_HOST_SENTINEL","HOST-UNMODIFIED",1));
    HostScope scope;REQUIRE(snapshot(&scope));
    /* The later host open is created after image load, but preopened here for
     * resource-baseline accounting; reopened after load with identical flags. */
    laterFD=open("host-open-during",O_CREAT|O_TRUNC|O_RDWR,0600);REQUIRE(laterFD>=3);
    REQUIRE(write(laterFD,"HOST_LATER",10)==10);REQUIRE(!fstat(laterFD,&laterInfo));
    laterOffset=lseek(laterFD,0,SEEK_CUR);laterFlags=fcntl(laterFD,F_GETFL);laterDescriptorFlags=fcntl(laterFD,F_GETFD);
    REQUIRE(dlopen("/usr/lib/libz.1.dylib",RTLD_NOW|RTLD_GLOBAL));
    baselineResource=metrics("host-baseline",0);
    int failed=0;volatile uintptr_t stackStart=0;
    const char *steps[]={"fresh","input","output","dup","fcntl","reopen-path","reopen-existing","reopen-io","gc","close"};
    for(int cycle=0;cycle<2&&!failed;++cycle) {
        char session[8192];snprintf(session,sizeof session,"%s/%c",root,'A'+cycle);REQUIRE(!mkdir(session,0700));
        REQUIRE(!setenv("RPGMR_STDIO_ROOT",session,1));
        void *image=dlopen(library,RTLD_NOW|RTLD_LOCAL);REQUIRE(image);
        /* A real new host opening while this image exists. It is immediately
         * closed, and the independently retained host file stays pinned. */
        int newHost=open("host-open-live-image",O_CREAT|O_TRUNC|O_RDWR,0600);REQUIRE(newHost>=3);
        REQUIRE(write(newHost,"LIVE",4)==4&&!close(newHost));
        API api;REQUIRE(bindAPI(image,&api));
        int(*stdioInit)(const int *)=dlsym(image,"rpgmr_session_stdio_initialize");
        int(*stdioDestroy)(void)=dlsym(image,"rpgmr_session_stdio_destroy");
        FILE*(*stdioStream)(int)=dlsym(image,"rpgmr_session_stdio_stream");REQUIRE(stdioInit&&stdioDestroy&&stdioStream);
        int descriptors[3];const char *names[]={"session-in","session-out","session-err"};
        for(int i=0;i<3;++i){char path[8192];snprintf(path,sizeof path,"%s/%s",session,names[i]);descriptors[i]=open(path,O_CREAT|O_TRUNC|O_RDWR,0600);REQUIRE(descriptors[i]>=3);}
        const char *input="alpha\nbeta\nRAW-TAIL\n";REQUIRE(write(descriptors[0],input,strlen(input))==(ssize_t)strlen(input));REQUIRE(lseek(descriptors[0],0,SEEK_SET)==0);
        REQUIRE(initializeEnvironment(image));int initResult=stdioInit(descriptors);
        report_printf("PRIVATE_STDIO_INIT cycle=%d result=%d beforeRubyInit=1 fdFresh=1\n",cycle,initResult);REQUIRE(!initResult);
        for(int i=0;i<3;++i)REQUIRE(stdioStream(i)&&stdioStream(i)!=hostStreams[i]);
        REQUIRE(initialize(&api,&stackStart));if(!hostGate("after-Ruby-init"))failed=1;
        if(!failed&&!evalStep(&api,fixture,"fixture-loaded"))failed=1;
        for(size_t i=0;!failed&&i<sizeof steps/sizeof steps[0];++i){char code[128];snprintf(code,sizeof code,"RPGMRStdioFixture.run('%s')",steps[i]);if(!evalStep(&api,code,steps[i]))failed=1;}
        if(!hostGate("before-cleanup"))failed=1;
        int cleanupResult=cleanupSession(&api,&scope,0,0);
        report_printf("STDIO_CLEANUP cycle=%d result=%d restoreHost=0\n",cycle,cleanupResult);
        if(cleanupResult||!hostGate("after-zone-dispose"))failed=1;
        int destroyed=stdioDestroy();report_printf("PRIVATE_STDIO_DESTROY cycle=%d result=%d afterZoneDispose=1\n",cycle,destroyed);
        if(destroyed||!hostGate("after-stdio-destroy"))failed=1;
        int unloaded=unload(image,library,0,cycle);if(unloaded)_exit(unloaded);
        if(!hostGate("after-unload"))failed=1;
    }
    report_printf("STDIO_RESULT %s pid=%d restoreStdioCalls=0 restoreEnvironmentCalls=0\n",failed?"FAIL":"PASS",getpid());
    /* _exit intentionally prevents libc from flushing pending HOST buffers. */
    _exit(failed?1:0);
}
