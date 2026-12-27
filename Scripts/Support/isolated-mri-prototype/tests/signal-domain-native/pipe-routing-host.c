/* Real closed-pipe process SIGPIPE, not attribution from recipient TSD. */
#include "session-signal-domain.h"
#include "app/session-signal-broker.h"
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#define CHECK(x) do { if(!(x)){printf("FAIL line=%d expression=%s errno=%d\n",__LINE__,#x,errno);exit(1);} }while(0)
typedef struct API {
 int(*initialize)(const RPGMRSignalHostV1*),(*enter)(void),(*leave)(void),(*disarm)(void),(*finish)(void);
 int(*create)(pthread_t*,const pthread_attr_t*,void*(*)(void*),void*);
 int(*config)(int,int);unsigned(*hits)(void);ssize_t(*write)(int);
} API;
static API api;
typedef struct Gate {pthread_mutex_t lock;pthread_cond_t condition;int ready,go,done,result,error,fd;sigset_t mask;} Gate;
static void initGate(Gate*g){memset(g,0,sizeof(*g));CHECK(pthread_mutex_init(&g->lock,NULL)==0);CHECK(pthread_cond_init(&g->condition,NULL)==0);}
static void destroyGate(Gate*g){CHECK(pthread_cond_destroy(&g->condition)==0);CHECK(pthread_mutex_destroy(&g->lock)==0);}
static void waitFlag(Gate*g,int*flag){CHECK(pthread_mutex_lock(&g->lock)==0);while(!*flag)CHECK(pthread_cond_wait(&g->condition,&g->lock)==0);CHECK(pthread_mutex_unlock(&g->lock)==0);}
static void setFlag(Gate*g,int*flag){CHECK(pthread_mutex_lock(&g->lock)==0);*flag=1;CHECK(pthread_cond_broadcast(&g->condition)==0);CHECK(pthread_mutex_unlock(&g->lock)==0);}
static int fdCount(void){int n=0;for(int i=0;i<4096;i++)if(fcntl(i,F_GETFD)>=0)n++;return n;}
static void*peer(void*value){Gate*g=value;CHECK(pthread_sigmask(SIG_SETMASK,NULL,&g->mask)==0);CHECK(sigismember(&g->mask,SIGPIPE)==0);setFlag(g,&g->ready);waitFlag(g,&g->go);return NULL;}
static void*writer(void*value){Gate*g=value;CHECK(pthread_sigmask(SIG_SETMASK,NULL,&g->mask)==0);CHECK(sigismember(&g->mask,SIGPIPE)==1);CHECK(api.config(SIGPIPE,-1)==0);setFlag(g,&g->ready);waitFlag(g,&g->go);errno=ENOENT;g->result=(int)api.write(g->fd);g->error=errno;setFlag(g,&g->done);return NULL;}
static void load(void*image){
#define GET(field,name) do{api.field=dlsym(image,name);CHECK(api.field);}while(0)
 GET(initialize,"rpgmr_session_signals_initialize");GET(enter,"rpgmr_session_signals_enter");GET(leave,"rpgmr_session_signals_leave");GET(disarm,"rpgmr_session_signals_disarm");GET(finish,"rpgmr_session_signals_finish");GET(create,"probe_create");GET(config,"probe_signal_config");GET(hits,"probe_hits");GET(write,"probe_write");
}
static int closedPipe(void){int pair[2];CHECK(pipe(pair)==0);CHECK(close(pair[0])==0);return pair[1];}
static void unusedCustom(int sig){(void)sig;}
int main(int argc,char**argv){
 setbuf(stdout,NULL);CHECK(argc==3);const char*mode=argv[2];int fdBefore=fdCount();
 struct sigaction initial={0};initial.sa_handler=!strcmp(mode,"prior-ignore")?SIG_IGN:!strcmp(mode,"custom-reject")?unusedCustom:SIG_DFL;CHECK(sigaction(SIGPIPE,&initial,NULL)==0);
 struct sigaction before[NSIG];for(int i=1;i<NSIG;i++){if(i==SIGKILL||i==SIGSTOP)continue;CHECK(sigaction(i,NULL,&before[i])==0);}
 int installed=rpgmr_signal_broker_install();
 if(!strcmp(mode,"custom-reject")){CHECK(installed==-1 && errno==EBUSY);for(int i=1;i<NSIG;i++){if(i==SIGKILL||i==SIGSTOP)continue;struct sigaction now;CHECK(sigaction(i,NULL,&now)==0);CHECK(now.sa_handler==before[i].sa_handler&&now.sa_mask==before[i].sa_mask&&now.sa_flags==before[i].sa_flags);}CHECK(fdCount()==fdBefore);printf("PIPE_ROUTING custom-reject PASS preserved=1\n");return 0;}
 CHECK(installed==0);int signals[]={SIGVTALRM,SIGBUS,SIGSEGV,SIGILL,SIGFPE,SIGPIPE,SIGSYS};struct sigaction slots[7];for(int i=0;i<7;i++)CHECK(sigaction(signals[i],NULL,&slots[i])==0);
 int hostPair[2];CHECK(pipe(hostPair)==0);int hostFlags[2]={fcntl(hostPair[0],F_GETNOSIGPIPE),fcntl(hostPair[1],F_GETNOSIGPIPE)};CHECK(hostFlags[0]>=0&&hostFlags[1]>=0);
 sigset_t original,eligible;CHECK(pthread_sigmask(SIG_SETMASK,NULL,&original)==0);eligible=original;sigdelset(&eligible,SIGPIPE);CHECK(pthread_sigmask(SIG_SETMASK,&eligible,NULL)==0);
 for(int cycle=0;cycle<2;cycle++){
  uint64_t token=rpgmr_signal_broker_begin();CHECK(token);void*image=dlopen(argv[1],RTLD_NOW|RTLD_LOCAL);CHECK(image);load(image);RPGMRSignalHostV1 table={1,sizeof(table),token,rpgmr_signal_broker_bind,rpgmr_signal_broker_unbind,rpgmr_signal_broker_wake,rpgmr_signal_broker_current,rpgmr_signal_broker_lease_count,pthread_create};CHECK(api.initialize(&table)==0);CHECK(api.enter()==0);
  Gate remote,writing;initGate(&remote);initGate(&writing);pthread_t peerThread,writerThread;CHECK(pthread_create(&peerThread,NULL,peer,&remote)==0);waitFlag(&remote,&remote.ready);
  writing.fd=closedPipe();int ownFlag=fcntl(writing.fd,F_GETNOSIGPIPE);CHECK(ownFlag>=0);sigset_t blocked=eligible;sigaddset(&blocked,SIGPIPE);CHECK(pthread_sigmask(SIG_SETMASK,&blocked,NULL)==0);CHECK(api.create(&writerThread,NULL,writer,&writing)==0);waitFlag(&writing,&writing.ready);CHECK(rpgmr_signal_broker_lease_count(token)==2);
  /* Cycle0 makes the main thread a leased eligible recipient. Cycle1 makes
     every eligible recipient unbound. The reconstructed negative uses the
     latter immediately, so old DFL behavior must terminate SIGPIPE141. */
  int mainOwned=cycle==0 && strcmp(mode,"negative-default");if(!mainOwned)CHECK(api.leave()==0);CHECK(pthread_sigmask(SIG_SETMASK,&eligible,NULL)==0);
  printf("PIPE_WRITE_BEGIN cycle=%d mainOwned=%d writerBlocksPIPE=1 mainPeerEligible=1 ownNOSIGPIPE=%d\n",cycle,mainOwned,ownFlag);
  errno=EBUSY;setFlag(&writing,&writing.go);waitFlag(&writing,&writing.done);CHECK(errno==EBUSY);CHECK(pthread_join(writerThread,NULL)==0);CHECK(writing.result==-1 && writing.error==EPIPE);CHECK(api.hits()==0);CHECK(fcntl(writing.fd,F_GETNOSIGPIPE)==ownFlag);CHECK(close(writing.fd)==0);
  setFlag(&remote,&remote.go);CHECK(pthread_join(peerThread,NULL)==0);destroyGate(&remote);destroyGate(&writing);
  if(!mainOwned)CHECK(api.enter()==0);CHECK(rpgmr_signal_broker_lease_count(token)==1);
  errno=ENOENT;CHECK(pthread_kill(pthread_self(),SIGPIPE)==0 && errno==ENOENT);CHECK(api.hits()==0);CHECK(api.disarm()==0);CHECK(api.leave()==0);CHECK(api.finish()==0);CHECK(rpgmr_signal_broker_finish(token)==0);CHECK(dlclose(image)==0);CHECK(!dlopen(argv[1],RTLD_NOW|RTLD_NOLOAD));
  for(int i=0;i<7;i++){struct sigaction now;CHECK(sigaction(signals[i],NULL,&now)==0);CHECK(now.sa_handler==slots[i].sa_handler&&now.sa_mask==slots[i].sa_mask&&now.sa_flags==slots[i].sa_flags);}CHECK(fcntl(hostPair[0],F_GETNOSIGPIPE)==hostFlags[0]&&fcntl(hostPair[1],F_GETNOSIGPIPE)==hostFlags[1]);CHECK(rpgmr_signal_broker_validate()==0);
  printf("PIPE_SESSION cycle=%d PASS EPIPE=%d hostErrnoPreserved=1 privateTrapHits=0 NOSIGPIPEunchanged=1 slotsStable=7 cleanUnload=1\n",cycle,EPIPE);
 }
 CHECK(close(hostPair[0])==0&&close(hostPair[1])==0);CHECK(pthread_sigmask(SIG_SETMASK,&original,NULL)==0);CHECK(fdCount()==fdBefore);printf("PIPE_ROUTING %s PASS sessions=2 fdBefore=%d fdAfter=%d\n",mode,fdBefore,fdCount());return 0;
}
