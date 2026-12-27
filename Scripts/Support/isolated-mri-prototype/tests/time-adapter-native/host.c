#include <time.h>
#include <stdlib.h>
#include <stdio.h>
#include <errno.h>
#include <string.h>
#include <locale.h>
#include <langinfo.h>
#include <xlocale.h>
#include <pthread.h>
#include <dlfcn.h>
#include <unistd.h>

static int checks;
#define CHECK(x) do { ++checks; if (!(x)) { dprintf(2,"TIME_ADAPTER_FAIL line=%d errno=%d checks=%d\n",__LINE__,errno,checks); return 1; } } while (0)
static int (*envInitialize)(const char *const *,size_t);
static void (*envDestroy)(void);
static int (*initialize)(const char *,const char *), (*destroy)(void), (*ready)(void);
static unsigned (*abi)(void);
static size_t (*bufferCount)(void);
static struct tm *(*guestLocal)(const time_t *), *(*guestUTC)(const time_t *);
static struct tm *(*guestLocalR)(const time_t *,struct tm *), *(*guestUTCR)(const time_t *,struct tm *);
static time_t (*guestMktime)(struct tm *), (*guestTimegm)(struct tm *);
static void (*guestTZSet)(void);
static size_t (*guestFormat)(char *,size_t,const char *,const struct tm *);
static char *(*guestCodeset)(void), *(*guestTZ)(void);
static int (*guestSetTZ)(const char *);
static char hostTZ[256], hostLocale[256], hostCodeset[128], hostSignature[256], hostUTCSignature[256];
static locale_t hostThreadLocale;
static const time_t summer = 1721044800;

static int hostUnchanged(void) {
    struct tm local,utc; char signature[256],utcSignature[256];
    const char *tz=getenv("TZ"), *locale=setlocale(LC_ALL,NULL), *codeset=nl_langinfo(CODESET);
    return tz && locale && codeset && !strcmp(tz,hostTZ) && !strcmp(locale,hostLocale) &&
        !strcmp(codeset,hostCodeset) && uselocale((locale_t)0)==hostThreadLocale &&
        localtime_r(&summer,&local) && gmtime_r(&summer,&utc) &&
        strftime(signature,sizeof(signature),"%Y-%m-%d|%H:%M|%z|%Z|%s",&local) &&
        strftime(utcSignature,sizeof(utcSignature),"%Y-%m-%d|%H:%M|%z|%Z|%s",&utc) &&
        !strcmp(signature,hostSignature) && !strcmp(utcSignature,hostUTCSignature);
}

typedef struct Shared {pthread_mutex_t lock;pthread_cond_t changed;int waiting,leave;} Shared;
typedef struct Worker {
    Shared *shared; time_t epoch; int expectedLocalHour; struct tm *pointer;
    struct tm saved; int failureLine; int foreignDestroyResult,foreignDestroyErrno;
} Worker;
#define WCHECK(x) do { if (!(x) && !worker->failureLine) worker->failureLine=__LINE__; } while (0)
static void *calendarWorker(void *context) {
    Worker *worker=context; time_t epoch=worker->epoch;
    struct tm *local=guestLocal(&epoch); WCHECK(local && local->tm_hour==worker->expectedLocalHour);
    worker->pointer=local;
    struct tm *utc=guestUTC(&epoch); WCHECK(utc && utc==local && utc->tm_hour==(epoch==0?0:12));
    local=guestLocal(&epoch); WCHECK(local && local==worker->pointer && local->tm_hour==worker->expectedLocalHour);
    if(local)worker->saved=*local;
    errno=0; worker->foreignDestroyResult=destroy();worker->foreignDestroyErrno=errno;
    WCHECK(worker->foreignDestroyResult==-1 && worker->foreignDestroyErrno==EPERM);
    WCHECK(hostUnchanged());
    pthread_mutex_lock(&worker->shared->lock);
    ++worker->shared->waiting;pthread_cond_broadcast(&worker->shared->changed);
    while(!worker->shared->leave)pthread_cond_wait(&worker->shared->changed,&worker->shared->lock);
    pthread_mutex_unlock(&worker->shared->lock);
    WCHECK(local && local->tm_hour==worker->saved.tm_hour && local->tm_mday==worker->saved.tm_mday);
    return NULL; /* Real TIME/ENV TLS destructors run before pthread_join returns. */
}

int main(int argc,char **argv) {
    CHECK(argc==2);
    CHECK(!setenv("TZ","EST5EDT,M3.2.0/2,M11.1.0/2",1));tzset();
    const char *locale=setlocale(LC_ALL,"es_ES.UTF-8");CHECK(locale);
    CHECK(strlen(locale)<sizeof(hostLocale));strcpy(hostLocale,locale);
    strcpy(hostTZ,getenv("TZ"));strcpy(hostCodeset,nl_langinfo(CODESET));hostThreadLocale=uselocale((locale_t)0);
    struct tm hostLocal,hostUTC;CHECK(localtime_r(&summer,&hostLocal)&&gmtime_r(&summer,&hostUTC));
    CHECK(strftime(hostSignature,sizeof(hostSignature),"%Y-%m-%d|%H:%M|%z|%Z|%s",&hostLocal));
    CHECK(strftime(hostUTCSignature,sizeof(hostUTCSignature),"%Y-%m-%d|%H:%M|%z|%Z|%s",&hostUTC));
    CHECK(hostLocal.tm_hour==8 && hostLocal.tm_gmtoff==-14400 && hostUnchanged());
    locale_t cLocale=newlocale(LC_ALL_MASK,"C",NULL);CHECK(cLocale);
    char cCodeset[128];strcpy(cCodeset,nl_langinfo_l(CODESET,cLocale));freelocale(cLocale);
    CHECK(strcmp(cCodeset,hostCodeset)!=0); /* Private/host charmap actually differ. */
    void *image=dlopen(argv[1],RTLD_NOW|RTLD_LOCAL);CHECK(image);
#define SYMBOL(variable,name) do { *(void **)(&variable)=dlsym(image,name); CHECK(variable); } while(0)
    SYMBOL(envInitialize,"rpgmr_session_environment_initialize");SYMBOL(envDestroy,"rpgmr_session_environment_destroy");
    SYMBOL(initialize,"rpgmr_session_time_initialize");SYMBOL(destroy,"rpgmr_session_time_destroy");
    SYMBOL(ready,"rpgmr_session_time_ready");SYMBOL(abi,"rpgmr_session_time_abi");SYMBOL(bufferCount,"rpgmr_session_time_buffer_count");
    SYMBOL(guestLocal,"fixture_localtime");SYMBOL(guestUTC,"fixture_gmtime");
    SYMBOL(guestLocalR,"fixture_localtime_r");SYMBOL(guestUTCR,"fixture_gmtime_r");
    SYMBOL(guestMktime,"fixture_mktime");SYMBOL(guestTimegm,"fixture_timegm");
    SYMBOL(guestTZSet,"fixture_tzset");SYMBOL(guestFormat,"fixture_strftime");
    SYMBOL(guestCodeset,"fixture_codeset");SYMBOL(guestTZ,"fixture_get_tz");SYMBOL(guestSetTZ,"fixture_set_tz");
#undef SYMBOL
    CHECK(abi()==1 && ready()==0 && bufferCount()==0);
    errno=0;CHECK(initialize("GMT-2","C")==-1 && errno==EINVAL && ready()==0);
    time_t zero=0;struct tm value;
    errno=0;CHECK(!guestLocal(&zero) && errno==ENXIO && bufferCount()==0);
    errno=0;CHECK(!guestUTCR(&zero,&value) && errno==ENXIO);
    errno=0;CHECK(destroy()==-1 && errno==ENXIO && hostUnchanged());
    const char *snapshot[]={"PRIVATE_SENTINEL=guest"};CHECK(envInitialize(snapshot,1)==0);
    errno=0;CHECK(initialize(NULL,"C")==-1 && errno==EINVAL && ready()==0 && bufferCount()==0);
    errno=0;CHECK(initialize("GMT-2","RPGMR-no-such-locale")==-1 && errno!=0 && ready()==0 && bufferCount()==0);
    CHECK(hostUnchanged());
    CHECK(initialize("GMT-2","C")==0 && ready()==1 && bufferCount()==0);
    errno=0;CHECK(!guestTZ() && errno==0);
    CHECK(!strcmp(guestCodeset(),cCodeset) && hostUnchanged());
    CHECK(guestLocalR(&zero,&value)==&value && value.tm_hour==2 && value.tm_gmtoff==7200 && !strcmp(value.tm_zone,"GMT"));
    struct tm defaultLocal=value;CHECK(guestMktime(&defaultLocal)==0);
    CHECK(guestUTCR(&zero,&value)==&value && value.tm_hour==0 && value.tm_gmtoff==0);
    CHECK(guestTimegm(&value)==0);
    char format[128];CHECK(guestLocalR(&zero,&value)==&value);
    CHECK(guestFormat(format,sizeof(format),"%z|%Z",&value) && !strcmp(format,"+0200|GMT"));
    CHECK(bufferCount()==0 && hostUnchanged()); /* Reentrant calls allocate no calendar TLS. */
    struct tm *ownerBuffer=guestLocal(&zero);CHECK(ownerBuffer && ownerBuffer->tm_hour==2 && bufferCount()==1);
    CHECK(guestUTC(&zero)==ownerBuffer && ownerBuffer->tm_hour==0 && bufferCount()==1);
    CHECK(guestSetTZ("GMT-3")==0);guestTZSet();
    CHECK(guestLocal(&zero)==ownerBuffer && ownerBuffer->tm_hour==3 && ownerBuffer->tm_gmtoff==10800);
    struct tm previousZone=*ownerBuffer;
    CHECK(guestSetTZ("UTC0")==0);guestTZSet();
    CHECK(guestLocal(&zero)==ownerBuffer && ownerBuffer->tm_hour==0 && ownerBuffer->tm_gmtoff==0);
    CHECK(!strcmp(previousZone.tm_zone,"GMT") && !strcmp(guestCodeset(),cCodeset) && hostUnchanged());
    CHECK(guestSetTZ("EST5EDT,M3.2.0/2,M11.1.0/2")==0);
    CHECK(guestLocalR(&summer,&value)==&value && value.tm_hour==8 && value.tm_gmtoff==-14400 && value.tm_isdst==1 && !strcmp(value.tm_zone,"EDT"));
    CHECK(guestSetTZ(NULL)==0);guestTZSet();
    CHECK(guestLocalR(&zero,&value)==&value && value.tm_hour==2 && value.tm_gmtoff==7200 && hostUnchanged());
    CHECK(guestSetTZ("GMT-3")==0 && guestLocal(&zero)==ownerBuffer && ownerBuffer->tm_hour==3);
    Shared shared={.lock=PTHREAD_MUTEX_INITIALIZER,.changed=PTHREAD_COND_INITIALIZER};
    Worker workers[2]={{.shared=&shared,.epoch=0,.expectedLocalHour=3},
                       {.shared=&shared,.epoch=1705320000,.expectedLocalHour=15}};
    pthread_t threads[2];CHECK(!pthread_create(&threads[0],NULL,calendarWorker,&workers[0]));
    CHECK(!pthread_create(&threads[1],NULL,calendarWorker,&workers[1]));
    pthread_mutex_lock(&shared.lock);
    while(shared.waiting!=2)pthread_cond_wait(&shared.changed,&shared.lock);
    pthread_mutex_unlock(&shared.lock);
    CHECK(!workers[0].failureLine && !workers[1].failureLine);
    CHECK(workers[0].pointer && workers[1].pointer && workers[0].pointer!=workers[1].pointer && workers[0].pointer!=ownerBuffer && workers[1].pointer!=ownerBuffer);
    CHECK(ownerBuffer->tm_hour==3 && bufferCount()==3 && hostUnchanged());
    errno=0;CHECK(destroy()==-1 && errno==EBUSY && ready()==1 && bufferCount()==3);
    CHECK(guestLocalR(&zero,&value)==&value && value.tm_hour==3 && hostUnchanged());
    pthread_mutex_lock(&shared.lock);shared.leave=1;pthread_cond_broadcast(&shared.changed);pthread_mutex_unlock(&shared.lock);
    CHECK(!pthread_join(threads[0],NULL) && !pthread_join(threads[1],NULL));
    CHECK(!workers[0].failureLine && !workers[1].failureLine && bufferCount()==1);
    CHECK(!pthread_mutex_destroy(&shared.lock) && !pthread_cond_destroy(&shared.changed));
    CHECK(destroy()==0 && ready()==0 && bufferCount()==0 && hostUnchanged());
    errno=0;CHECK(initialize("GMT-2","C")==-1 && errno==EALREADY);
    errno=0;CHECK(!guestLocalR(&zero,&value) && errno==ENXIO);
    errno=0;CHECK(!strcmp(guestCodeset(),"") && errno==ENXIO);
    errno=0;CHECK(destroy()==-1 && errno==ENXIO);
    envDestroy();CHECK(hostUnchanged());
    errno=0;CHECK(initialize("GMT-2","C")==-1 && errno==EALREADY);
    CHECK(dlclose(image)==0 && hostUnchanged());
    void *remaining=dlopen(argv[1],RTLD_NOW|RTLD_NOLOAD);
    CHECK(!remaining);
    dprintf(1,"TIME_ADAPTER_RESULT PASS checks=%d failedInitRetry=1 missingTZdefault=1 hostTZLocalePreserved=1 tlsWorkers=2 ownerEPERM=1 liveBufferEBUSY=1 joinsBeforeDispose=1 noReinit=1\n",checks);
    return 0;
}
