/* Host-resident callbacks: no callback points into an unloaded MRI image. */
static pthread_key_t controlKey;
static pthread_mutex_t controlLock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t controlCond = PTHREAD_COND_INITIALIZER;
static int entered, released, completed, cleanupStarted, returnedBlocked, controlFailure;
static unsigned (*pendingCount)(void);
static int (*realCleanup)(int);
static uintptr_t (*rubyString)(const char *);
static pthread_t controller;
static double monotonicSeconds(void) { struct timespec t;clock_gettime(CLOCK_MONOTONIC,&t);return t.tv_sec+t.tv_nsec/1e9; }
static double cleanupStartTime, cleanupReturnTime, releaseTime;
static unsigned ownThreadCount(void) {
    thread_act_array_t list=NULL;mach_msg_type_number_t count=0;
    if(task_threads(mach_task_self(),&list,&count)!=KERN_SUCCESS)return UINT_MAX;
    for(unsigned i=0;i<count;++i)mach_port_deallocate(mach_task_self(),list[i]);
    vm_deallocate(mach_task_self(),(vm_address_t)list,count*sizeof(thread_act_t));return count;
}
static int conditionUntil(int *condition,double seconds) {
    double end=monotonicSeconds()+seconds;
    while(!*condition) {
        struct timespec delay={0,10000000};
        if(monotonicSeconds()>end)return 0;
        pthread_cond_timedwait_relative_np(&controlCond,&controlLock,&delay);
    }
    return 1;
}
static void hostDestructor(void *value) {
    (void)value;pthread_mutex_lock(&controlLock);entered=1;pthread_cond_broadcast(&controlCond);
    if(!conditionUntil(&released,5)) { controlFailure=1;released=1; }
    completed=1;pthread_cond_broadcast(&controlCond);pthread_mutex_unlock(&controlLock);
}
static uintptr_t armTLS(uintptr_t self) {
    (void)self;REQUIRE(!pthread_setspecific(controlKey,(void *)1));return rubyString("armed");
}
static void *releaseController(void *unused) {
    (void)unused;pthread_mutex_lock(&controlLock);
    if(!conditionUntil(&cleanupStarted,3))controlFailure=1;
    pthread_mutex_unlock(&controlLock);usleep(250000);
    pthread_mutex_lock(&controlLock);releaseTime=monotonicSeconds();released=1;
    pthread_cond_broadcast(&controlCond);pthread_mutex_unlock(&controlLock);return NULL;
}
static int measuredCleanup(int status) {
    pthread_mutex_lock(&controlLock);cleanupStartTime=monotonicSeconds();cleanupStarted=1;
    pthread_cond_broadcast(&controlCond);pthread_mutex_unlock(&controlLock);
    int result=realCleanup(status);
    pthread_mutex_lock(&controlLock);cleanupReturnTime=monotonicSeconds();returnedBlocked=!released;
    /* The negative is observed BEFORE this safety barrier. Never let the old
     * lifecycle dispose its zone/image while the host TLS callback is retained. */
    if(!conditionUntil(&completed,5))controlFailure=1;
    pthread_mutex_unlock(&controlLock);REQUIRE(!pthread_join(controller,NULL));
    double deadline=monotonicSeconds()+1;
    while(ownThreadCount()>baselineResource.threads && monotonicSeconds()<deadline)usleep(10000);
    unsigned remaining=ownThreadCount();
    report_printf("TLS_CLEANUP returnedWhileBlocked=%d elapsedMS=%.3f releaseMS=%.3f destructorComplete=%d hostThreadsClean=%d\n",returnedBlocked,
      (cleanupReturnTime-cleanupStartTime)*1000,(releaseTime-cleanupStartTime)*1000,completed,remaining==baselineResource.threads);
    /* Exit without zone destruction or dlclose if a native epilogue persists. */
    REQUIRE(!controlFailure && completed && remaining==baselineResource.threads);
    return result;
}
static void prepareWorkerAPI(void *image,API *api) {
    void (*defineGlobal)(const char *,uintptr_t(*)(uintptr_t),int)=dlsym(image,"rb_define_global_function");
    rubyString=dlsym(image,"rb_str_new_cstr");pendingCount=dlsym(image,"rpgmr_native_workers_pending_count");
    REQUIRE(defineGlobal&&rubyString);defineGlobal("_rpgmr_arm_host_tls",armTLS,0);
    realCleanup=api->cleanup;api->cleanup=measuredCleanup;
    pthread_mutex_lock(&controlLock);entered=released=completed=cleanupStarted=returnedBlocked=controlFailure=0;
    pthread_mutex_unlock(&controlLock);
}
static void startControl(void) {
    pthread_mutex_lock(&controlLock);REQUIRE(conditionUntil(&entered,3));pthread_mutex_unlock(&controlLock);
    report_printf("TLS_PRE_CLEANUP destructorEntered=1 pendingAPI=%d pending=%u\n",pendingCount!=NULL,pendingCount?pendingCount():0);
    REQUIRE(!pthread_create(&controller,NULL,releaseController,NULL));
}
