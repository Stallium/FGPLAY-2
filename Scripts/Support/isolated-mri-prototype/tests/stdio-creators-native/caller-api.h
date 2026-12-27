#ifndef FIXTURE_CALLER_API_H
#define FIXTURE_CALLER_API_H
#include <stdio.h>
#include <sys/socket.h>
#include <sys/types.h>
struct fixture_api {
 int (*open2)(const char *,int); int (*open3)(const char *,int,int);
 int (*openat2)(int,const char *,int); int (*openat3)(int,const char *,int,int);
 int (*pipe)(int[2]); int (*socket)(int,int,int); int (*accept)(int,struct sockaddr *,socklen_t *);
 int (*close)(int); int (*dup2)(int,int); int (*getfd)(int); int (*getfl)(int);
 ssize_t (*read)(int,void *,size_t); ssize_t (*write)(int,const void *,size_t);
 FILE *(*fopen)(const char *,const char *,int); FILE *(*freopen)(const char *,const char *,FILE *);
 int (*fclose)(FILE *); int (*fflush)(FILE *); int (*fileno)(FILE *);
};
#endif
