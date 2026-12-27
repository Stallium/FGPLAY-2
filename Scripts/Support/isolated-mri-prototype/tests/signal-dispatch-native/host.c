#include "session-signal-dispatch.h"
#include "session-signal-actions.h"
#include "session-signal-broker.h"
#include <errno.h>
#include <fcntl.h>
#include <mach/mach.h>
#include <setjmp.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/time.h>
#include <sys/ucontext.h>
#include <unistd.h>

#define CHECK(x) do {if(!(x)){printf("FAIL line=%d expression=%s errno=%d\n",__LINE__,#x,errno);exit(1);}}while(0)
_Static_assert(ATOMIC_INT_LOCK_FREE==2,"handler counters must be lock free");
static const int reservedSignals[]={SIGVTALRM,SIGBUS,SIGSEGV,SIGILL};
static _Atomic int hits,depth,maxDepth,handlerErrors,replacementHits;
static int testMode; /* 1=deferred,2=nodefer,3=explicit mask wins */
static uintptr_t stackLow,stackHigh;
static sigjmp_buf jump;
static volatile sig_atomic_t jumpArmed;
static const char *selector;
static uint64_t token;
static struct sigaction installed[4];

static void handlerCheck(int good) {if(!good)atomic_fetch_add_explicit(&handlerErrors,1,memory_order_relaxed);}
static int maskEqual(const sigset_t *a,const sigset_t *b) {
    for(int s=1;s<NSIG;++s)if(sigismember(a,s)!=sigismember(b,s))return 0;return 1;
}
static void maskDifference(const char *stage,const sigset_t *expected) {
    sigset_t current;CHECK(!pthread_sigmask(SIG_SETMASK,NULL,&current));
    for(int s=1;s<NSIG;++s)if(sigismember(expected,s)!=sigismember(&current,s))
        printf("MASK_DIFFERENCE stage=%s signal=%d expected=%d current=%d\n",stage,s,sigismember(expected,s),sigismember(&current,s));
}
static void inHandlerMask(int signal,int blocked) {
    sigset_t mask;handlerCheck(!pthread_sigmask(SIG_SETMASK,NULL,&mask));
    handlerCheck(sigismember(&mask,SIGUSR1)==1);
    handlerCheck(sigismember(&mask,SIGUSR2)==1);
    handlerCheck(sigismember(&mask,signal)==blocked);
}
static void oneArgument(int signal) {
    handlerCheck(signal==SIGVTALRM);inHandlerMask(signal,1);
    atomic_fetch_add_explicit(&hits,1,memory_order_relaxed);errno=EDOM;
}
static void infoArgument(int signal,siginfo_t *info,void *context) {
    char onStack;handlerCheck(info&&info->si_signo==signal&&context);
    if(context) {ucontext_t *uc=context;handlerCheck(uc->uc_mcontext&&uc->uc_mcsize>0);handlerCheck(sigismember(&uc->uc_sigmask,SIGUSR1)==1);}
    inHandlerMask(signal,1);
    if(signal!=SIGVTALRM)handlerCheck((uintptr_t)&onStack>=stackLow&&(uintptr_t)&onStack<stackHigh);
    atomic_fetch_add_explicit(&hits,1,memory_order_relaxed);
}
static void recursive(int signal) {
    int d=atomic_fetch_add_explicit(&depth,1,memory_order_relaxed)+1;
    int maximum=atomic_load_explicit(&maxDepth,memory_order_relaxed);
    if(d>maximum)atomic_store_explicit(&maxDepth,d,memory_order_relaxed);
    int n=atomic_fetch_add_explicit(&hits,1,memory_order_relaxed)+1;
    inHandlerMask(signal,testMode==2?0:1);
    if(n==1) {
        handlerCheck(!raise(signal));
        handlerCheck(atomic_load_explicit(&hits,memory_order_relaxed)==(testMode==2?2:1));
    }
    atomic_fetch_sub_explicit(&depth,1,memory_order_relaxed);
}
static void replacement(int signal) {
    handlerCheck(signal==SIGVTALRM);inHandlerMask(signal,1);
    atomic_fetch_add_explicit(&replacementHits,1,memory_order_relaxed);
}
static void exchangeFromHandler(int signal,siginfo_t *info,void *context) {
    handlerCheck(info&&context);inHandlerMask(signal,1);
    struct sigaction swap;memset(&swap,0,sizeof swap);swap.sa_handler=replacement;sigemptyset(&swap.sa_mask);sigaddset(&swap.sa_mask,SIGUSR2);
    /* Same input/output struct intentionally, matching action exchange from
     * an interrupted GC handler. No allocation or reader pin crosses it. */
    handlerCheck(!rpgmr_session_signal_action(signal,&swap,&swap));
    handlerCheck((swap.sa_flags&SA_SIGINFO)&&swap.sa_sigaction==exchangeFromHandler);
    atomic_fetch_add_explicit(&hits,1,memory_order_relaxed);
}
static void resetHandler(int signal) {
    struct sigaction current;handlerCheck(!rpgmr_session_signal_action(signal,NULL,&current));
    handlerCheck(current.sa_handler==SIG_DFL&&sigismember(&current.sa_mask,SIGUSR2)==1&&!(current.sa_flags&(SA_RESETHAND|SA_SIGINFO)));inHandlerMask(signal,1);
    atomic_fetch_add_explicit(&hits,1,memory_order_relaxed);
}
static void jumping(int signal) {
    inHandlerMask(signal,1);atomic_fetch_add_explicit(&hits,1,memory_order_relaxed);
    if(jumpArmed)siglongjmp(jump,7);
}
static struct sigaction action(void (*handler)(int),int flags) {
    struct sigaction result;memset(&result,0,sizeof result);result.sa_handler=handler;
    result.sa_flags=flags;sigemptyset(&result.sa_mask);sigaddset(&result.sa_mask,SIGUSR2);return result;
}
static void publish(int signal,struct sigaction *a) {
    CHECK(!rpgmr_session_signal_native_action_supported(signal,a));
    CHECK(!rpgmr_session_signal_action(signal,a,NULL));
}
static void slotsUnchanged(void) {
    CHECK(!rpgmr_signal_broker_validate());
    for(int i=0;i<4;++i) {
        struct sigaction current;CHECK(!sigaction(reservedSignals[i],NULL,&current));
        CHECK(current.sa_sigaction==installed[i].sa_sigaction&&current.sa_flags==installed[i].sa_flags);
        CHECK(maskEqual(&current.sa_mask,&installed[i].sa_mask));
    }
}
static void wakeSelf(void) {CHECK(!rpgmr_signal_broker_wake(token,pthread_self()));}

static void cases(void) {
    struct sigaction a;
    if(!strcmp(selector,"one-arg-wake-self")) {
        a=action(oneArgument,0);publish(SIGVTALRM,&a);
        errno=E2BIG;wakeSelf();CHECK(errno==E2BIG);CHECK(atomic_load(&hits)==1);
        CHECK(!raise(SIGVTALRM));CHECK(atomic_load(&hits)==2);
    } else if(!strcmp(selector,"siginfo-altstack")) {
        a=action(NULL,SA_SIGINFO);a.sa_sigaction=infoArgument;
        for(int i=0;i<4;++i) {publish(reservedSignals[i],&a);CHECK(!raise(reservedSignals[i]));CHECK(atomic_load(&hits)==i+1);}
        puts("COVERAGE recoverable-raised-BUS-SEGV-ILL fixed-fatal-altstack-even-without-native-SA_ONSTACK");
    } else if(!strcmp(selector,"mask-deferred")||!strcmp(selector,"mask-nodefer")||!strcmp(selector,"mask-explicit-nodefer")) {
        testMode=!strcmp(selector,"mask-nodefer")?2:(!strcmp(selector,"mask-explicit-nodefer")?3:1);
        a=action(recursive,testMode==1?0:SA_NODEFER);if(testMode==3)sigaddset(&a.sa_mask,SIGVTALRM);publish(SIGVTALRM,&a);
        CHECK(!raise(SIGVTALRM));CHECK(atomic_load(&hits)==2);
        CHECK(atomic_load(&maxDepth)==(testMode==2?2:1));CHECK(atomic_load(&depth)==0);
    } else if(!strcmp(selector,"reentrant-action-exchange")) {
        a=action(NULL,SA_SIGINFO);a.sa_sigaction=exchangeFromHandler;publish(SIGVTALRM,&a);
        wakeSelf();wakeSelf();CHECK(atomic_load(&hits)==1&&atomic_load(&replacementHits)==1);
    } else if(!strcmp(selector,"reset-hand")) {
        a=action(resetHandler,SA_RESETHAND);publish(SIGVTALRM,&a);
        wakeSelf();wakeSelf();CHECK(atomic_load(&hits)==1);
        CHECK(!rpgmr_session_signal_action(SIGVTALRM,NULL,&a)&&a.sa_handler==SIG_DFL);
    } else if(!strcmp(selector,"longjmp-savemask")) {
        a=action(jumping,0);publish(SIGVTALRM,&a);sigset_t saved,after;CHECK(!pthread_sigmask(SIG_SETMASK,NULL,&saved));jumpArmed=1;
        int resumed=sigsetjmp(jump,1);
        if(!resumed){wakeSelf();CHECK(0);}CHECK(resumed==7);jumpArmed=0;
        CHECK(!pthread_sigmask(SIG_SETMASK,NULL,&after)&&maskEqual(&saved,&after));
        CHECK(rpgmr_signal_broker_lease_count(token)==1);
        a=action(oneArgument,0);publish(SIGVTALRM,&a);wakeSelf();CHECK(atomic_load(&hits)==2);
        puts("COVERAGE siglongjmp-savemask1 subsequent-wake-no-stranded-counter");
    } else if(!strcmp(selector,"unsupported-restart")||!strcmp(selector,"unsupported-vtalrm-onstack")) {
        a=action(oneArgument,!strcmp(selector,"unsupported-restart")?SA_RESTART:SA_ONSTACK);
        errno=0;CHECK(rpgmr_session_signal_native_action_supported(SIGVTALRM,&a)==-1&&errno==ENOTSUP);
        /* Deliberately bypass the validation seam to prove bad table entries
         * fail closed AND leave a sticky diagnostic. No kernel signal fired. */
        CHECK(!rpgmr_session_signal_action(SIGVTALRM,&a,NULL));errno=E2BIG;
        CHECK(!rpgmr_session_signal_dispatch(NULL,SIGVTALRM,NULL,NULL)&&errno==E2BIG);
        CHECK(rpgmr_session_signal_dispatch_error()==ENOTSUP&&atomic_load(&hits)==0);
        puts("COVERAGE unsupported-rejected-no-handler sticky-ENOTSUP");
    } else if(!strcmp(selector,"dfl-ign-direct")) {
        a=action(SIG_DFL,0);publish(SIGVTALRM,&a);CHECK(!rpgmr_session_signal_dispatch(NULL,SIGVTALRM,NULL,NULL));wakeSelf();
        a=action(SIG_IGN,0);publish(SIGVTALRM,&a);CHECK(rpgmr_session_signal_dispatch(NULL,SIGVTALRM,NULL,NULL)==1);wakeSelf();
        /* DFL on fatal signals tested ONLY by direct dispatcher invocation. */
        for(int i=1;i<4;++i){a=action(SIG_DFL,0);publish(reservedSignals[i],&a);CHECK(!rpgmr_session_signal_dispatch(NULL,reservedSignals[i],NULL,NULL));a=action(SIG_IGN,0);publish(reservedSignals[i],&a);CHECK(rpgmr_session_signal_dispatch(NULL,reservedSignals[i],NULL,NULL)==1);}
        CHECK(!atomic_load(&hits));
    } else if(!strcmp(selector,"invalid-signal")) {
        errno=E2BIG;CHECK(!rpgmr_session_signal_dispatch(NULL,SIGUSR2,NULL,NULL)&&errno==E2BIG);
        CHECK(rpgmr_session_signal_dispatch_error()==EINVAL);
    } else CHECK(0);
}
static void *worker(void *unused) {
    (void)unused;sigset_t initial,before,after,one;stack_t old,current;
    CHECK(!pthread_sigmask(SIG_SETMASK,NULL,&initial));sigemptyset(&one);sigaddset(&one,SIGUSR1);CHECK(!pthread_sigmask(SIG_BLOCK,&one,NULL));CHECK(!pthread_sigmask(SIG_SETMASK,NULL,&before));
    CHECK(!sigaltstack(NULL,&old));size_t size=(size_t)SIGSTKSZ*8;void *memory=malloc(size);CHECK(memory);
    stack_t privateStack={memory,size,0};CHECK(!sigaltstack(&privateStack,NULL));stackLow=(uintptr_t)memory;stackHigh=stackLow+size;
    CHECK(!rpgmr_signal_broker_bind(token,rpgmr_session_signal_dispatch,NULL));cases();
    CHECK(!atomic_load(&handlerErrors));
    CHECK(!pthread_sigmask(SIG_SETMASK,NULL,&after)&&maskEqual(&before,&after));
    CHECK(!sigaltstack(NULL,&current)&&current.ss_sp==privateStack.ss_sp&&current.ss_size==privateStack.ss_size&&!(current.ss_flags&SS_ONSTACK));
    CHECK(!rpgmr_signal_broker_unbind(token));CHECK(rpgmr_signal_broker_lease_count(token)==0);
    /* Darwin validates minimum size before honoring SS_DISABLE. A disabled
     * snapshot has no active pointer/extent, so compare its disabled state. */
    stack_t restored=old;if((restored.ss_flags&SS_DISABLE)&&restored.ss_size<MINSIGSTKSZ)restored.ss_size=MINSIGSTKSZ;
    CHECK(!sigaltstack(&restored,NULL));CHECK(!sigaltstack(NULL,&current));
    if(old.ss_flags&SS_DISABLE)CHECK((current.ss_flags&SS_DISABLE)&&!(current.ss_flags&SS_ONSTACK));
    else CHECK(current.ss_sp==old.ss_sp&&current.ss_size==old.ss_size&&current.ss_flags==old.ss_flags);
    CHECK(!pthread_sigmask(SIG_SETMASK,&initial,NULL));free(memory);
    puts("WORKER_GATE mask=preserved altstack=preserved leases=0");return NULL;
}
static int fdCount(void) {int n=0;for(int i=0;i<4096;++i)if(fcntl(i,F_GETFD)>=0)++n;return n;}
static int keyCount(void) {pthread_key_t keys[2048];int n=0;while(n<2048&&!pthread_key_create(&keys[n],NULL))++n;for(int i=0;i<n;++i)CHECK(!pthread_key_delete(keys[i]));CHECK(n<2048);return n;}
static unsigned threadCount(void) {thread_act_array_t list;mach_msg_type_number_t n;CHECK(task_threads(mach_task_self(),&list,&n)==KERN_SUCCESS);for(unsigned i=0;i<n;++i)mach_port_deallocate(mach_task_self(),list[i]);vm_deallocate(mach_task_self(),(vm_address_t)list,n*sizeof(*list));return n;}
int main(int argc,char **argv) {
    CHECK(argc==2);selector=argv[1];setbuf(stdout,NULL);
    sigset_t maskBefore,maskAfter;stack_t stackBefore,stackAfter;CHECK(!pthread_sigmask(SIG_SETMASK,NULL,&maskBefore));CHECK(!sigaltstack(NULL,&stackBefore));
    CHECK(!rpgmr_signal_broker_install());maskDifference("after-install",&maskBefore);for(int i=0;i<4;++i)CHECK(!sigaction(reservedSignals[i],NULL,&installed[i]));
    rpgmr_session_signal_actions_reset();rpgmr_session_signal_dispatch_reset();
    int fds=fdCount(),keys=keyCount();unsigned threads=threadCount();token=rpgmr_signal_broker_begin();CHECK(token);maskDifference("after-begin",&maskBefore);
    pthread_t thread;CHECK(!pthread_create(&thread,NULL,worker,NULL));maskDifference("after-create",&maskBefore);CHECK(!pthread_join(thread,NULL));maskDifference("after-join",&maskBefore);
    CHECK(!rpgmr_signal_broker_finish(token));maskDifference("after-finish",&maskBefore);CHECK(rpgmr_signal_broker_lease_count(token)==0);slotsUnchanged();
    int expectedError=!strncmp(selector,"unsupported-",12)?ENOTSUP:(!strcmp(selector,"invalid-signal")?EINVAL:0);
    CHECK(rpgmr_session_signal_dispatch_error()==expectedError);
    CHECK(!pthread_sigmask(SIG_SETMASK,NULL,&maskAfter)&&maskEqual(&maskBefore,&maskAfter));CHECK(!sigaltstack(NULL,&stackAfter));
    CHECK(stackBefore.ss_sp==stackAfter.ss_sp&&stackBefore.ss_size==stackAfter.ss_size&&stackBefore.ss_flags==stackAfter.ss_flags);
    unsigned afterThreads=threadCount();for(int i=0;i<100&&afterThreads!=threads;++i){usleep(10000);afterThreads=threadCount();}
    CHECK(fdCount()==fds&&keyCount()==keys&&afterThreads==threads);
    printf("DISPATCH_CASE %s PASS kernel_slots=preserved worker_mask_altstack=preserved fds=%d tlsAvailable=%d threads=%u stickyError=%d\n",selector,fds,keys,afterThreads,expectedError);
    return 0;
}
