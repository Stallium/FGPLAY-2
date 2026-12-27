/* Ordinary Darwin caller, separate translation unit; no namespace macros. */
#include "caller-api.h"
#include <fcntl.h>
#include <unistd.h>
extern FILE *base_fopen(const char *,const char *) __asm__("_fopen");
extern FILE *extended_fopen(const char *,const char *) __asm__("_fopen$DARWIN_EXTSN");
static int call_open2(const char *p,int f) { return open(p,f); }
static int call_open3(const char *p,int f,int m) { return open(p,f,m); }
static int call_openat2(int d,const char *p,int f) { return openat(d,p,f); }
static int call_openat3(int d,const char *p,int f,int m) { return openat(d,p,f,m); }
static int call_getfd(int f) { return fcntl(f,F_GETFD); }
static int call_getfl(int f) { return fcntl(f,F_GETFL); }
static FILE *call_fopen(const char *p,const char *m,int e) { return e?extended_fopen(p,m):base_fopen(p,m); }
__attribute__((visibility("default"))) const struct fixture_api *fixture_api(void) {
 static const struct fixture_api api={call_open2,call_open3,call_openat2,call_openat3,pipe,socket,accept,close,dup2,call_getfd,call_getfl,read,write,call_fopen,freopen,fclose,fflush,fileno}; return &api;
}
