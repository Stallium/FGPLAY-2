/* Real broker compiled only into permanent executable; real domain in MRI. */
#include "session-signal-broker.h"
#include "session-signal-domain.h"
static struct sigaction kernelSlots[NSIG];
static int kernelValid[NSIG],kernelCount;
static void captureKernelSlots(void) {
    for(int sig=1;sig<NSIG;++sig) {
        kernelValid[sig]=!sigaction(sig,NULL,&kernelSlots[sig]);
        if(kernelValid[sig])++kernelCount;
    }
    REQUIRE(kernelCount>=20);
    report_printf("KERNEL_SLOT_BASELINE slots=%d afterPermanentBrokerInstall=1\n",kernelCount);
}
static int sameAction(const struct sigaction *a,const struct sigaction *b) {
    if(a->sa_flags!=b->sa_flags)return 0;
    if(a->sa_flags&SA_SIGINFO) {if(a->sa_sigaction!=b->sa_sigaction)return 0;}
    else if(a->sa_handler!=b->sa_handler)return 0;
    for(int sig=1;sig<NSIG;++sig)if(sigismember(&a->sa_mask,sig)!=sigismember(&b->sa_mask,sig))return 0;
    return 1;
}
static int kernelSlotsGate(const char *stage) {
    int clean=1;unsigned changed=0;
    for(int sig=1;sig<NSIG;++sig)if(kernelValid[sig]) {
        struct sigaction now;
        if(sigaction(sig,NULL,&now)||!sameAction(&now,&kernelSlots[sig])) {
            report_printf("KERNEL_SLOT_DIFFERENCE stage=%s signal=%d\n",stage,sig);++changed;clean=0;
        }
    }
    int validate=rpgmr_signal_broker_validate();
    report_printf("KERNEL_SLOT_GATE stage=%s clean=%d changed=%u slots=%d brokerValid=%d restoreGlobalCalls=0\n",stage,clean&&!validate,changed,kernelCount,!validate);
    return clean&&!validate;
}
typedef struct DomainAPI {int(*initialize)(const RPGMRSignalHostV1 *);int(*enter)(void);int(*leave)(void);int(*finish)(void);} DomainAPI;
static DomainAPI domain;
static uint64_t domainToken;
static int beginDomain(void *image,int cycle) {
    domain.initialize=dlsym(image,"rpgmr_session_signals_initialize");domain.enter=dlsym(image,"rpgmr_session_signals_enter");
    domain.leave=dlsym(image,"rpgmr_session_signals_leave");domain.finish=dlsym(image,"rpgmr_session_signals_finish");
    REQUIRE(domain.initialize&&domain.enter&&domain.leave&&domain.finish);
    domainToken=rpgmr_signal_broker_begin();REQUIRE(domainToken);
    RPGMRSignalHostV1 callbacks={.abi=1,.size=sizeof(callbacks),.token=domainToken,
      .bind=rpgmr_signal_broker_bind,.unbind=rpgmr_signal_broker_unbind,.wake=rpgmr_signal_broker_wake,
      .current=rpgmr_signal_broker_current,.leases=rpgmr_signal_broker_lease_count,.create=pthread_create};
    int initialized=domain.initialize(&callbacks);REQUIRE(!initialized);
    int entered=domain.enter();REQUIRE(!entered);
    report_printf("DOMAIN_BEGIN cycle=%d token=%llu initialize=0 enter=0 beforeRubyInit=1 ownerCurrent=%d leases=%u\n",cycle,(unsigned long long)domainToken,rpgmr_signal_broker_current(domainToken),rpgmr_signal_broker_lease_count(domainToken));
    return rpgmr_signal_broker_current(domainToken)&&rpgmr_signal_broker_lease_count(domainToken)==1&&kernelSlotsGate("domain-entered");
}
static unsigned nativeThreadCount(void) {
    thread_act_array_t list=NULL;mach_msg_type_number_t count=0;
    if(task_threads(mach_task_self(),&list,&count)!=KERN_SUCCESS)return UINT_MAX;
    for(unsigned i=0;i<count;++i)mach_port_deallocate(mach_task_self(),list[i]);
    vm_deallocate(mach_task_self(),(vm_address_t)list,count*sizeof(thread_act_t));return count;
}
static int restoreOwnerContextOnly(const HostScope *scope) {
    stack_t stack=scope->alternateStack;
    if((stack.ss_flags&SS_DISABLE)&&stack.ss_size<MINSIGSTKSZ)stack.ss_size=MINSIGSTKSZ;
    if(sigaltstack(&stack,NULL)||pthread_sigmask(SIG_SETMASK,&scope->signalMask,NULL))return 0;
    report_printf("OWNER_CONTEXT_RESTORED afterDomainLeave=1 restoreGlobalCalls=0 restoreMainMaskCalls=0 restorePeerMaskCalls=0\n");
    return signalContextGate(scope,"after-domain-owner-restore");
}
static int domainCleanup(API *api,const HostScope *scope,int cycle) {
    /* The core's accepted disarm barrier must run AFTER timer/worker joins
     * and BEFORE VM free. This host block covers the LATER disposal window;
     * it is not compensation for missing in-core disarm. */
    int result=api->cleanup(0);
    sigset_t reserved;sigemptyset(&reserved);
    sigaddset(&reserved,SIGVTALRM);sigaddset(&reserved,SIGBUS);sigaddset(&reserved,SIGSEGV);
    sigaddset(&reserved,SIGILL);sigaddset(&reserved,SIGFPE);sigaddset(&reserved,SIGPIPE);sigaddset(&reserved,SIGSYS);
    REQUIRE(!pthread_sigmask(SIG_BLOCK,&reserved,NULL));
    double deadline=0;struct timespec t;clock_gettime(CLOCK_MONOTONIC,&t);deadline=t.tv_sec+t.tv_nsec/1e9+1;
    while(nativeThreadCount()>baselineResource.threads) {
        clock_gettime(CLOCK_MONOTONIC,&t);if(t.tv_sec+t.tv_nsec/1e9>deadline)break;usleep(10000);
    }
    unsigned threads=nativeThreadCount(),leases=rpgmr_signal_broker_lease_count(domainToken);
    report_printf("DOMAIN_QUIESCENCE cycle=%d nativeThreadsClean=%d ownerOnlyLease=%d leases=%u cleanup=%d\n",cycle,threads==baselineResource.threads,leases==1,leases,result);
    /* Unknown live native thread: disposable exit, NEVER zone/free/unload. */
    REQUIRE(threads==baselineResource.threads&&leases==1&&rpgmr_signal_broker_current(domainToken));
    REQUIRE(kernelSlotsGate("after-Ruby-cleanup"));
    REQUIRE(api->dispose_tls);api->dispose_tls();
    report_printf("DOMAIN_DISPOSE cycle=%d afterCleanupAndJoins=1 beforeLeave=1\n",cycle);
    REQUIRE(kernelSlotsGate("after-zone-dispose-domain-bound"));
    REQUIRE(!domain.leave());REQUIRE(!rpgmr_signal_broker_current(domainToken));
    REQUIRE(restoreOwnerContextOnly(scope));
    unsigned finalLeases=rpgmr_signal_broker_lease_count(domainToken);REQUIRE(!finalLeases);
    REQUIRE(!domain.finish());REQUIRE(!rpgmr_signal_broker_finish(domainToken));
    report_printf("DOMAIN_FINISH cycle=%d leave=0 finish=0 brokerFinish=0 leases=0 joinedWorkers=1 restoreGlobalCalls=0\n",cycle);
    REQUIRE(kernelSlotsGate("domain-finished"));
    return result;
}
