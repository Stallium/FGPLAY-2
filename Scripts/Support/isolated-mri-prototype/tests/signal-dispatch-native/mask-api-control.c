/* No broker, dispatch, handlers or actual signals: distinguish Darwin APIs. */
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
static int legacy;
static void *worker(void *unused) {
    (void)unused;sigset_t initial,local,target;
    if(pthread_sigmask(SIG_SETMASK,NULL,&initial))exit(2);
    sigemptyset(&local);sigaddset(&local,SIGUSR1);
    if(pthread_sigmask(SIG_BLOCK,&local,NULL)||pthread_sigmask(SIG_SETMASK,NULL,&local))exit(2);
    target=local;sigaddset(&target,SIGVTALRM);
    int a=legacy?sigprocmask(SIG_SETMASK,&target,NULL):pthread_sigmask(SIG_SETMASK,&target,NULL);
    int b=legacy?sigprocmask(SIG_SETMASK,&local,NULL):pthread_sigmask(SIG_SETMASK,&local,NULL);
    if(a||b||pthread_sigmask(SIG_SETMASK,&initial,NULL))exit(2);
    return NULL;
}
int main(int argc,char **argv) {
    if(argc!=2)return 2;legacy=!strcmp(argv[1],"sigprocmask");
    sigset_t before,after;if(pthread_sigmask(SIG_SETMASK,NULL,&before))return 2;
    pthread_t t;if(pthread_create(&t,NULL,worker,NULL)||pthread_join(t,NULL)||pthread_sigmask(SIG_SETMASK,NULL,&after))return 2;
    int differences=0;for(int s=1;s<NSIG;++s)if(sigismember(&before,s)!=sigismember(&after,s)){++differences;printf("MASK_CONTROL_DIFFERENCE api=%s signal=%d before=%d after=%d\n",argv[1],s,sigismember(&before,s),sigismember(&after,s));}
    printf("MASK_CONTROL api=%s mainDifferences=%d\n",argv[1],differences);
    return 0;
}
