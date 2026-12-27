/* System libplatform oracle, no broker/dispatcher/handlers/signals emitted. */
#include <pthread.h>
#include <signal.h>
#include <setjmp.h>
#include <stdio.h>
#include <stdlib.h>
static int saveMask;
static sigjmp_buf destination;
static void *worker(void *unused) {
    (void)unused;sigset_t initial,saved,changed,after;
    if(pthread_sigmask(SIG_SETMASK,NULL,&initial))exit(2);
    saved=initial;sigaddset(&saved,SIGUSR1);if(pthread_sigmask(SIG_SETMASK,&saved,NULL))exit(2);
    int resumed=sigsetjmp(destination,saveMask);
    if(!resumed) {
        changed=initial;sigaddset(&changed,SIGUSR2);if(pthread_sigmask(SIG_SETMASK,&changed,NULL))exit(2);
        siglongjmp(destination,9);
    }
    if(resumed!=9||pthread_sigmask(SIG_SETMASK,NULL,&after))exit(2);
    printf("JUMP_WORKER savemask=%d afterUSR1=%d afterUSR2=%d\n",saveMask,sigismember(&after,SIGUSR1),sigismember(&after,SIGUSR2));
    if(sigismember(&after,SIGUSR1)!=(saveMask?1:0)||sigismember(&after,SIGUSR2)!=(saveMask?0:1))exit(3);
    if(pthread_sigmask(SIG_SETMASK,&initial,NULL))exit(2);return NULL;
}
int main(int argc,char **argv) {
    if(argc!=2)return 2;saveMask=atoi(argv[1]);sigset_t before,after;
    if(pthread_sigmask(SIG_SETMASK,NULL,&before))return 2;
    pthread_t t;if(pthread_create(&t,NULL,worker,NULL)||pthread_join(t,NULL)||pthread_sigmask(SIG_SETMASK,NULL,&after))return 2;
    int differences=0;for(int s=1;s<NSIG;++s)if(sigismember(&before,s)!=sigismember(&after,s)) {
        ++differences;printf("JUMP_MAIN_DIFFERENCE savemask=%d signal=%d before=%d after=%d\n",saveMask,s,sigismember(&before,s),sigismember(&after,s));
    }
    printf("JUMP_CONTROL savemask=%d mainDifferences=%d\n",saveMask,differences);return 0;
}
